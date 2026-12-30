# Dual-core AMP firmware refactor TODO

## Current boot blocker and required fix

The QEMU launch and GDB/QMP stepping path now works well enough to run the
diagnostic breakpoints below. Do not attribute the current startup failure to
the former GDB/QMP synchronization problem.

### Observed diagnostic state

- QEMU's PROCPU reaches MCUboot `main` at `0x400A10EC`.
- MCUboot enters `boot_go` at `0x400A4CD4`.
- In a run with a breakpoint on `esp_rom_spiflash_read` at `0x40078900`,
  execution repeatedly stopped there while continuing through `boot_go`.
- In a separate run, after stopping in `boot_go`, continuing for up to 12
  seconds did not reach the breakpoints at `bootutil_img_validate`
  (`0x400A3C10`) or the PROCPU handoff `do_boot` (`0x400A1134`). This does
  not yet distinguish a flash-read loop from very slow QEMU execution or a
  breakpoint/debug limitation; inspect the call site and return values next.
- The APP CPU remains halted at its reset vector `0x40000400`.
- The linker map places `ipc_init_magic` at `0x3FFE5240`; GDB read it as
  `0x00000000`. The PROCPU breakpoint at `procpu_bootstrap_init` was not hit.
- Therefore the current evidence points to MCUboot not reaching the app handoff
  and PROCPU bootstrap. The zero IPC marker is not caused by APP CPU being
  halted: the bootstrap that should publish it has not been observed running.

### Required investigation and fix

- [ ] Identify why `boot_go` does not reach image validation/handoff. Capture
      the caller of every repeated `esp_rom_spiflash_read`, its arguments,
      return value, and the active flash area/offset. Decide whether the loop is
      expected validation work or a real stall.
- [ ] Verify the 4 MB image contents at MCUboot, PROCPU slot, and APPCPU slot
      offsets against the generated partition table and signed image headers.
- [ ] Continue tracing through `bootutil_img_validate`, the return from
      `boot_go`, and `do_boot`; identify the exact first failed or non-returning
      operation and fix that cause.
- [ ] Confirm MCUboot reaches the PROCPU image entry, then confirm
      `procpu_bootstrap_init` executes and writes `IPC_INIT_MAGIC` at
      `0x3FFE5240` before attempting to start the APP CPU.
- [ ] Treat IPC publication and APP CPU startup as separate invariants: the
      IPC marker must be initialized even if APP CPU startup fails; then verify
      APP CPU leaves `0x40000400` and reaches `src/appcpu/main.c`.
- [ ] Re-run `make run` with the implemented BOOT/Phase B/PING/PONG/WAIT flow
      and verify `log.txt` contains `(PING RECEIVED)` and `(PONG SENT)`.

### Current implementation context

- Zephyr official AMP is enabled by the tracked local overlay
  `boards/procpu_amp.overlay`, which sets `zephyr,ipc` and enables `ipm0`.
  Without it, the PROCPU build disables
  `CONFIG_SOC_FAMILY_ESPRESSIF_ENABLE_APPCPU` and fails to link
  `esp_appcpu_image_start`; this is a necessary AMP configuration input, not
  evidence that the overlay causes the current boot stall.
- MCUboot is the boot image at `0x1000`; the signed PROCPU image is merged at
  `0x20000`; the signed APPCPU image is merged at `0x2C0000`.
- The PROCPU bootstrap clears shared IPC, publishes the magic, then calls the
  Zephyr AMP loader `esp_appcpu_image_start(0x20)`. That call must remain after
  IPC initialization and after required flash/SoC initialization.
- The APP CPU's `phase_boot.c` announces ESP presence during Phase A and hands
  into the first Phase B; the emulator then sends PING, checks PONG, and enters
  its Phase A WAIT loop.

## Decisions and constraints

- Use official Zephyr AMP with Sysbuild + MCUboot. MCUboot is mandatory for both
  hardware and QEMU builds; remove the single-core build path and SMP.
- Keep separate Zephyr applications: `src/procpu/` (core 0, UART/Blumix/GPIO
  setup) and `src/appcpu/` (core 1, SNES timing engine), with their own `main.c`
  and `prj.conf`.
- No dynamic allocation and no queue growth/shrink. Both IPC queues are static,
  preallocated `uint16_t` circular arrays in shared internal DRAM.
- Allocate the queues in a safe DRAM region outside both Zephyr images, ROM
  reservations, and bootloader/stack areas. Split the available space exactly
  in half, using the largest power-of-two capacity that fits in each half.
- Queue metadata is limited to four shared `uint32_t` variables:
  `head` and `tail` for each queue. `length = tail - head`; index with a mask.
- Queue semantics:
  - `esp_to_snes` (queue 0): PRO_CPU pushes, APP_CPU pops.
  - `snes_to_esp` (queue 1): APP_CPU pushes, PRO_CPU pops.
  - Push returns `0` on success and `1` when full; a full push is ignored.
  - Pop returns the removed 16-bit value, or `0x0000` when empty.
  - Health check returns an `int` with the number of free slots.
- Implement queue logic in `src/ipc/iram.S` as fast, deterministic IRAM code
  with `memw` barriers and no `S32C1I`. Static arrays and `head`/`tail` live in
  `src/ipc/dram.S` in shared DRAM.
- Expose separate C APIs per queue in `src/ipc/ipc.h` (no `queue_id` argument).
  Each public wrapper calls an internal generic assembly routine.
- Make the IRAM functions callable from both PRO_CPU and APP_CPU using linker
  placement and declarations that agree between both images.
- Share GPIO pins unchanged: CLOCK=18 input, DATA=19 output, LATCH=23 input.
- Preserve the entire UART/Blumix/SNES protocol and timing behavior:
  - 16-bit words in four-byte binary frames: STX `0x02`, little-endian
    payload, ETX `0x03`; no text on UART.
  - PING `0xAAAA`, PONG `0xBBBB`, WAIT `0x0000`.
  - Phase A consumes `esp_to_snes`, using `0x0000` when empty.
  - Phase B pushes only non-zero captured words to `snes_to_esp`.
  - Keep Phase A/B and next-frame LATCH handling unchanged.
- Preserve emulation behavior and ports. Keep `emulation/snes.py`,
  `emulation/blumix.py`, `scripts/run_qemu.py`, and `qemu/` unchanged unless a
  build/boot blocker makes a change unavoidable.
- Startup sequence:
  - PRO_CPU configures SNES DATA low before clearing/initializing shared state.
  - PRO_CPU zeroes and initializes the shared IPC region, executes `memw`, then
    writes `init_magic`. PRO_CPU stops touching SNES GPIO after releasing APP_CPU.
  - APP_CPU spins until `init_magic` matches; only then accesses queues and takes
    ownership of SNES GPIO.
- `make format-check` must pass. Commit locally in English without pushing and
  without `Co-authored-by`.

## Tasks

- [ ] 1. Split and configure the AMP build
  - [ ] Add root `sysbuild.cmake` with `ExternalZephyrProject_Add` for
        `appcpu_fw` using board `doit_esp32_devkit_v1/esp32/appcpu`, plus build
        and flash dependencies.
  - [ ] Add root `sysbuild.conf` with `SB_CONFIG_BOOTLOADER_MCUBOOT=y`.
  - [ ] Update root `CMakeLists.txt` for the PRO_CPU app, shared IPC sources,
        linker fragments, and formatting coverage for all project C/H files.
  - [ ] Add `src/appcpu/CMakeLists.txt` and `src/appcpu/prj.conf` with minimal
        APP_CPU configuration (no UART/console/logging/printk, no SMP).
  - [ ] Update root `prj.conf` for official Zephyr AMP/APPCPU loading, GPIO,
        binary UART driver (no console output), MCUboot, and no SMP heap/pool
        growth.
  - [ ] Remove the old single-core build path and obsolete SMP settings.
  - [ ] Make `make build`, `make build-real`, `make qemu-image`, and `make run`
        use the dual-core Sysbuild/MCUboot output.

- [ ] 2. Implement shared IPC memory and IRAM assembly
  - [ ] Add `src/ipc/ipc.h` with queue defaults, shared metadata layout, and
        separate `extern` APIs for each queue:
        push, pop, and free-space health check for `esp_to_snes` and
        `snes_to_esp`.
  - [ ] Add `src/ipc/dram.S` defining both static `uint16_t` ring arrays and
        their `head`/`tail` variables in shared internal DRAM, with linker
        symbols for base/end/capacity.
  - [ ] Add `src/ipc/iram.S` with public wrapper functions and internal generic
        push/pop/free routines, using `memw`, monotonic `head`/`tail`, mask
        indexing, full-drop, empty-return-zero, and integer free count.
  - [ ] Add `src/ipc/linker_ipc.ld` (and any project-local Zephyr fragments) to
        place DRAM/IRAM safely and generically, ensuring no overlap with kernel,
        bootloader, ROM, or APP_CPU image memory and reserving the shared IRAM
        code for both CPUs.
  - [ ] Verify actual symbol addresses, section placement, capacities, and
        absence of memory overlaps in the linker map.
  - [ ] Remove old `src/snes_ipc.c` / `src/snes_ipc.h` pool-growth implementation.

- [ ] 3. Refactor PRO_CPU application
  - [ ] Update `src/procpu/main.c` to initialize GPIO safely (DATA low first),
        zero the shared IPC region, initialize queues, fence, and publish
        `init_magic`.
  - [ ] Ensure PRO_CPU never drives/touches SNES GPIO after APP_CPU owns it.
  - [ ] Preserve UART binary protocol, four-byte STX/little-endian/ETX framing,
        PING/PONG/WAIT
        behavior, and polling loop.
  - [ ] Use the new static IPC API and remove pool service work.
  - [ ] Keep UART completely silent apart from binary words (including
        boot/ROM/MCUboot output suppression).
  - [ ] Ensure APP_CPU image is loaded/started by official Zephyr AMP support.

- [ ] 4. Refactor APP_CPU application
  - [ ] Update `src/appcpu/main.c` to spin on `init_magic`, then take ownership
        of SNES GPIO and run the SNES engine.
  - [ ] Preserve Phase A/B state machine, next-frame LATCH handling, and
        non-zero-only Phase B push.
  - [ ] Keep hot SNES path and literals in IRAM; use only fast IPC calls and
        never block on UART, logging, heap, or kernel synchronization.
  - [ ] Ensure GPIO DATA stays low from PRO_CPU initialization until APP_CPU
        takes over.

- [ ] 5. QEMU/flash integration
  - [ ] Generate a complete 4 MB QEMU flash image containing MCUboot and both
        application images at the board's MCUboot/AMP partition offsets.
  - [ ] Confirm the unchanged QEMU launch and stepping flow boots within the
        existing 1.5 s window and uses the same UART/GDB/QMP ports and GPIOs.
  - [ ] Confirm QEMU has no text output on UART and both cores execute the
        intended paths.

- [ ] 6. Validation
  - [ ] `make build` succeeds (QEMU target, dual-core Sysbuild + MCUboot).
  - [ ] `make qemu-image` produces a bootable image with the full partition
        layout.
  - [ ] `make format-check` passes for all project C/H files.
  - [ ] Linker map checks: IRAM functions executable at agreed addresses,
        queue arrays/metadata in safe shared DRAM, no overlaps, power-of-two
        capacities, maximum safe half split.
  - [ ] QEMU end-to-end test: PING `0xAAAA` -> PONG `0xBBBB` -> SNES, WAIT
        `0x0000` when empty, only non-zero Phase B words sent, binary UART
        framing with no text, queue full drop and empty-pop defaults.
  - [ ] Confirm both queues can be empty safely and CPU1 never blocks.
  - [ ] Update `README` and `docs/qemu-emulation.md` for AMP, shared IPC, and
        MCUboot boot behavior.
  - [ ] Commit locally in English without pushing or `Co-authored-by`.
