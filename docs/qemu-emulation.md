# QEMU GPIO and UART emulation

The firmware in `src/` is shared by physical hardware and QEMU. No QEMU-specific
code is compiled into the ESP firmware. Three processes participate in the test:

1. **ESP firmware**: Sysbuild boots MCUboot, then the PRO_CPU application in
   `src/procpu/` loads the APP_CPU image from its AMP partition. PRO_CPU owns
   UART and initializes fixed shared DRAM IPC; APP_CPU owns the SNES timing
   loop in `src/appcpu/engine/`, split into per-phase handlers, with direct GPIO
   access isolated under `src/appcpu/gpio/`. PRO_CPU bootstrap, UART transport,
   and ROM-output stubs are separate modules under `src/procpu/`.
2. **SNES emulator** (`emulation/snes.py`): drives CLOCK and LATCH and reads
   DATA through QEMU GDB/QMP, one GPIO operation per Enter step.
3. **Blumix PC client** (`emulation/blumix.py`): exchanges 16-bit words with the
   ESP over the UART TCP socket.

## GPIO pins

| Signal | GPIO | Direction from ESP |
| --- | ---: | --- |
| CLOCK | 18 | Input |
| DATA | 19 | Output |
| LATCH | 23 | Input |

The two images keep the GPIO assignments unchanged. PRO_CPU drives DATA low
before publishing the IPC initialization marker. APP_CPU waits for that marker,
then configures the SNES pins and takes ownership. The timing loop reads and
writes the ESP32 GPIO registers directly to keep the edge path deterministic.

Both images include the same IPC header and linker fragment. Each image links
its own copy of the IPC routines into IRAM; the queue arrays and their counters
share fixed DRAM addresses. The full memory map and queue sizes are documented
in `docs/ipc-memory-map.md`.

`snes.py` also changes one input pin per write. A write to `GPIO_IN` changes
only CLOCK (`1 << 18`) or only LATCH (`1 << 23`), never both.

The QEMU patch maps the GPIO OUT, ENABLE, IN, W1TS, and W1TC registers and
models external input injection through debugger writes to `GPIO_IN`
(`0x3FF4403C`). It also maps the ESP32 IO_MUX registers at their non-linear
offsets. Relative to the IO_MUX base `0x3FF49000`, GPIO18 is at `0x70`, GPIO19
at `0x74`, and GPIO23 at `0x8C`.

## Transport channels

All sockets listen on `127.0.0.1`:

| Channel | QEMU option | Port | Used by |
| --- | --- | ---: | --- |
| UART0 serial | `-chardev socket,id=uart0,host=127.0.0.1,port=5555,server=on,wait=off` plus `-serial chardev:uart0` | 5555 | `blumix.py` |
| GDB remote | `-gdb tcp:127.0.0.1:5557` | 5557 | `snes.py` (GDB child process) |
| QMP | `-qmp tcp:127.0.0.1:5558,server=on,wait=off` | 5558 | `snes.py` only |

- QEMU accepts only one active QMP client. `snes.py` is the only QMP client.
  The launcher and `blumix.py` never connect to QMP; the launcher only checks
  that the QMP port is listening before starting `snes.py`.
- UART is a separate local TCP socket. It is never routed through QMP.
- QEMU starts with `-S` (paused). The launcher does not resume the guest.
  `snes.py` attaches GDB, sends the first QMP `cont`, and waits 60 seconds
  for firmware boot before the first GPIO operation. The generous window
  accommodates MCUboot validation on heavily loaded or slower machines.

## UART serial protocol

UART carries only four-byte binary frames: `STX (0x02)`, the 16-bit word in
little-endian order, then `ETX (0x03)`. The receiver reads the two payload bytes
by position, so either control value is also valid inside a word. No text is
sent on UART by the firmware; MCUboot and both application images disable
consoles and early ESP HAL logging. The ESP32 mask ROM emits its own fixed
startup diagnostics before MCUboot runs. `blumix.py` prints its own messages to
stdout (and, for `make run`, `log.txt`).

| Name | Value | Direction |
| --- | ---: | --- |
| PING | `0xAAAA` | SNES -> ESP -> PC |
| PONG | `0xBBBB` | PC -> ESP -> SNES |
| WAIT | `0x0000` | ESP -> SNES when the ESP-to-SNES ring is empty |

ESP receive path (PC -> ESP):

- Firmware polls UART0 with `uart_poll_in`, synchronizes to STX, collects the
  low and high payload bytes, and accepts the word only when ETX follows.
- The word is pushed into the fixed 4096-entry ESP-to-SNES ring in shared
  internal DRAM. If the ring is full, the new word is dropped.
- In Phase A, the firmware pops one word from that ring and sends it unchanged
  to the SNES.

ESP transmit path (ESP -> PC):

- When Phase B captures 16 bits from the SNES, the firmware sends the word to
  UART as STX, low byte, high byte, and ETX unless the word is `0x0000`.
- A captured `0x0000` is not sent on UART. The firmware sends captured words
  blindly and does not parse PING or PONG.

The reverse direction uses its own fixed 4096-entry ring. Both rings have
monotonic 32-bit head and tail counters; producer and consumer never allocate
memory or wait for each other. Each queue holds 4096 16-bit words (8192 bytes
of payload). The exact addresses and linker-reserved padding are listed in
`docs/ipc-memory-map.md`.

## SNES frame model and Enter flow

Each frame consists of vblank Phase A (ESP -> SNES), then Phase B (SNES -> ESP).
The user presses Enter before every GPIO operation and before every DATA read.
Each Enter step performs exactly one GDB/QMP operation; there is no automatic
GPIO timer loop.

### Phase A (vblank, ESP -> SNES)

1. Set LATCH = 1 while CLOCK = 0 (one Enter step).
2. Set LATCH = 0 while CLOCK = 0 (one Enter step). The ESP detects the latch
   pulse, pops one ring word (or uses `0x0000` when empty), and puts bit 15 on
   DATA.
3. Repeat 16 times, one bit per clock:
   - Set CLOCK = 1 (one Enter step), then sample DATA (one Enter step).
   - Set CLOCK = 0 (one Enter step). On the falling edge the ESP places the
     next bit on DATA; after the 16th rising edge it enters Phase B.

The SNES collects the sampled bits into one 16-bit word, most significant bit
first.

### Phase B (after vblank, SNES -> ESP)

For each bit from bit 15 down to bit 0:

1. Set LATCH = bit value (one Enter step; only LATCH is written).
2. Set CLOCK = 1 (one Enter step). The ESP captures LATCH on this rising edge.
3. Set CLOCK = 0 (one Enter step).

After 16 bits, if LATCH is still 1, `snes.py` sets LATCH = 0 (one more Enter
step). This lets the ESP leave `PHASE_B_DONE` and prevents the trailing LATCH
edge from being mistaken for the start of the next Phase A.

The firmware state machine is `IDLE` -> `PHASE_A` -> `PHASE_B` ->
(`PHASE_B_DONE`) -> `IDLE`, and its main loop polls UART every iteration and
sleeps 1 ms.

### SNES PING/PONG behavior

- The SNES starts with one pending request: PING. When it receives PONG
  (`0xBBBB`) in Phase A, it prints `(PONG RECEBIDO)` and queues another PING for
  the next Phase B.
- When Phase A returns `0x0000`, the SNES prints `(WAIT)` and keeps waiting.
- In Phase B, a pending PING is sent and `(PING)` is printed. Otherwise the SNES
  sends `0x0000` and prints `(WAIT ENVIADO)`.
- While waiting for PONG, the SNES does not resend PING. If the PC client is
  absent, the ESP returns `0x0000` every frame, and the SNES waits indefinitely
  without resending PING.

### Blumix client behavior

On start, `blumix.py` prints:

```sh
Blumix turned On, waiting for messages.
```

It retries the UART TCP connection on `127.0.0.1:5555` until QEMU is available,
then reads fixed four-byte frames forever. On PING (`0xAAAA`) it prints
`(PING RECEIVED)`, sends a framed PONG (`0xBBBB`), and prints `(PONG SENT)`.
Other words are ignored. Ctrl+C or a closed UART socket exits cleanly.

## Build and launch

Run the emulator:

```sh
make run
```

`make run` automatically checks and performs missing prerequisite steps
(`setup`, `build`, `qemu-tool`, and `qemu-image`) as Make dependencies before
launching. It starts QEMU paused, waits for the GDB and QMP ports, starts
`blumix.py` in the background writing to `log.txt`, and then runs `snes.py` in
the foreground.
`make build` uses Sysbuild and MCUboot for both cores. `make qemu-image` merges
MCUboot at `0x1000`, PRO_CPU at `0x20000`, and APP_CPU at `0x2c0000` into the
full 4 MB flash image.
Control the flow with Enter in that terminal. Watch Blumix output in another
terminal:

```sh
tail -f log.txt
```

The launcher prints the path of `log.txt` at startup and truncates it at the
start of each run.

### Make targets

| Target | Behavior |
| --- | --- |
| `make run` | All-in-one: QEMU, `blumix.py` logging to `log.txt`, then `snes.py` in the foreground. |
| `make run-esp` | Build image if needed and start QEMU only (paused) in the foreground; Ctrl+C stops QEMU. |
| `make run-snes` | Wait for an already running QEMU's GDB/QMP ports, then run `snes.py` in the foreground; Ctrl+C stops GDB and `snes.py`, leaving QEMU running. |
| `make run-blumix` | Run `blumix.py` in the foreground, retrying UART port 5555; output goes to the terminal and `log.txt`; Ctrl+C exits. |

Separate-terminal use is also supported:

1. Terminal 1: `make run-esp`
2. Terminal 2: `make run-snes` and control the flow with Enter.
3. Terminal 3: `make run-blumix` (prints to the terminal and writes `log.txt`).

`blumix.py` may start before or after `snes.py`; it retries the UART port.

### Shutdown behavior

- In `snes.py`, Ctrl+C or EOF on stdin terminates the GDB child process first,
  then closes the QMP connection and exits. If the GDB child exits unexpectedly
  or its output closes, `snes.py` detects it, closes QMP without waiting for
  more QMP commands, and exits.
- In combined mode, Ctrl+C stops `snes.py` (which stops its GDB child and QMP
  connection), then stops `blumix.py` and QEMU.
- In `--esp` mode, Ctrl+C stops QEMU. In `--snes` mode, Ctrl+C leaves QEMU
  running.

### GDB/QMP stepping details

`snes.py` starts the Xtensa GDB as a child process with `--interpreter=mi2`,
attaches with `-target-select remote 127.0.0.1:5557`, connects to QMP, runs
`qmp_capabilities`, sends one initial `cont`, and waits 60 seconds. It uses a
custom GDB MI client rather than `pygdbmi`.

Each GPIO write or DATA read performs:

1. QMP `stop`.
2. GDB MI read or write of 4 bytes at `GPIO_IN` (`0x3FF4403C`).
3. QMP `cont`.
4. Sleep `0.02` seconds so the firmware polling loop can observe the change.

## QEMU build

The QEMU checkout is pinned to Espressif revision
`7411393a2f61e6f0b05af00276d30780769e0839`, matching the 9.2.2 build. Its
source, build output, and installed executable are kept under the ignored
`.tools/qemu/` directory. To build only QEMU, run `make qemu-tool`. Set
`BLUMIX_QEMU_BUILD_DIR` to relocate that directory.

The QEMU build needs the usual QEMU build tools, `pkg-config`, libgcrypt
development files, and libslirp 4.7 or newer. Package names include:

| Distribution | Packages |
| --- | --- |
| Debian or Ubuntu | `libgcrypt20-dev libslirp-dev` |
| Fedora or openSUSE | `libgcrypt-devel libslirp-devel` |
| Arch Linux | `libgcrypt libslirp` |

Set `QEMU_XTENSA=/path/to/qemu-system-xtensa` to override the local binary. An
override must include the patch in `qemu/esp32-gpio.patch`. If the ESP32 Zephyr
GDB executable is not on `PATH` and cannot be found in the SDK recorded by the
firmware build, set `GDB_XTENSA` to its path.

QEMU does not provide SNES video timing. `snes.py` supplies the frame cadence,
so this exchange is intended for repeatable functional stepping and does not
model cycle-accurate SNES timing.
