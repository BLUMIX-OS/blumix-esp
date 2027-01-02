/*
 * Shared DRAM contract for both the PRO_CPU and APP_CPU images.  Both images
 * include this same fragment so every IPC symbol resolves to an identical
 * address.  The IRAM routines themselves stay in each image's own segment
 * via IPC_IRAM_SECTION in include/ipc/ipc.h.
 *
 * ESP32 DRAM not claimed by either image, ROM, or Bluetooth shared memory.
 */

.ipc_shared 0x3ffe5240 (NOLOAD) :
{
    __ipc_shared_start = .;
    KEEP(*(.ipc_shared.init))
    . = __ipc_shared_start + 0x10;
    __esp_to_snes_area_start = .;
    KEEP(*(.ipc_shared.q0))
    __esp_to_snes_area_end = .;
    . = __ipc_shared_start + 0x22e0;
    __snes_to_esp_area_start = .;
    KEEP(*(.ipc_shared.q1))
    __snes_to_esp_area_end = .;
    . = __ipc_shared_start + 0x45c0;
    __ipc_shared_end = .;
}

__ipc_queue_capacity = 4096;
__ipc_queue_mask = 4095;
__ipc_half_size = 0x22e0;
ASSERT(__ipc_shared_start == 0x3ffe5240, "unexpected IPC DRAM base")
ASSERT(__ipc_shared_end <= 0x3ffe9800, "IPC overlaps APP_CPU image memory")
ASSERT((4096 & (4096 - 1)) == 0,
       "IPC queue capacity must be a power of two")
ASSERT((__esp_to_snes_area_end - __esp_to_snes_area_start) <= __ipc_half_size,
       "esp_to_snes exceeds its half of shared DRAM")
ASSERT((__snes_to_esp_area_end - __snes_to_esp_area_start) <= __ipc_half_size,
       "snes_to_esp exceeds its half of shared DRAM")
