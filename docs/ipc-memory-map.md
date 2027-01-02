# IPC memory map

This page records the fixed memory contract used by the PRO_CPU and APP_CPU
firmware images for their two single-producer, single-consumer queues.

## Queue capacity

Each queue contains 4096 values. A value is a `uint16_t`, so each data array
occupies 4096 × 2 = 8192 bytes (8 KiB). Both arrays together hold 8192 values
and use 16384 bytes (16 KiB) for payload data.

Each queue also has a 32-bit head and a 32-bit tail counter, adding 8 bytes.
Its complete section in DRAM is therefore 8200 bytes (`0x2008`). The shared
initialization marker takes another 4 bytes.

The capacity is declared as `1 << IPC_QUEUE_LOG2` in `include/ipc/ipc.h`.
`src/ipc/dram.S` reserves 8192 bytes for each data array. In `src/ipc/iram.S`,
the producer checks whether the number of pending values has reached 4096, so
all 4096 array slots are usable.

## Shared DRAM addresses

The linker fragment places the shared window at `0x3FFE5240` and ends it at
`0x3FFE9800`. The end address is exclusive. Both firmware images include the
same fragment, so the shared symbols resolve to the same addresses in both
images.

| Contents | Start address | End address (exclusive) | Size |
| --- | ---: | ---: | ---: |
| Initialization marker | `0x3FFE5240` | `0x3FFE5244` | 4 B |
| Initial padding | `0x3FFE5244` | `0x3FFE5250` | 12 B |
| ESP to SNES head and tail | `0x3FFE5250` | `0x3FFE5258` | 8 B |
| ESP to SNES values | `0x3FFE5258` | `0x3FFE7258` | 8192 B |
| Gap before second queue | `0x3FFE7258` | `0x3FFE7520` | 712 B |
| SNES to ESP head and tail | `0x3FFE7520` | `0x3FFE7528` | 8 B |
| SNES to ESP values | `0x3FFE7528` | `0x3FFE9528` | 8192 B |
| Final padding | `0x3FFE9528` | `0x3FFE9800` | 728 B |

The two data arrays are the same size. The reserved queue spans are not exactly
equal: the first queue begins 16 bytes after the window base, while the second
begins at offset `0x22E0`. `__ipc_half_size = 0x22E0` in the linker fragment is
the maximum checked size for each queue section; it is not the size of either
data array.

PRO_CPU initializes the marker, counters, and array contents during startup,
then publishes the initialization marker. PRO_CPU pushes words into the
ESP-to-SNES queue and pops words from the reverse queue. APP_CPU does the
opposite.

## IRAM routines

`include/ipc/ipc.h` names the assembly section `.iram1.ipc`. Both firmware
images compile their own copy of the IPC routines from `src/ipc/iram.S`; these
routines are private to each image. The queue arrays and counters described
above are the shared part and live in DRAM.

The custom IPC linker fragment fixes the DRAM addresses but does not assign an
absolute IRAM address. The final IRAM address is determined by each image's
Zephyr link. To record exact IRAM addresses, consult the link map generated for
each image separately.
