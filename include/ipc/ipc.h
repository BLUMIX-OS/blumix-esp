#ifndef BLUMIX_IPC_H
#define BLUMIX_IPC_H

#define SNES_CLOCK_PIN 18
#define SNES_DATA_PIN 19
#define SNES_LATCH_PIN 23

/*
 * Both images include this same header and link the IPC routines through the
 * same IRAM section name.  Only the queues and metadata are shared: they live
 * in the fixed DRAM window declared by src/ipc/linker_ipc.ld, while each
 * image links its own copy of the routines into its IRAM segment.
 */
#define IPC_IRAM_SECTION ".iram1.ipc"

/* The fixed DRAM window is split into two equal halves by linker_ipc.ld. */
#define IPC_QUEUE_LOG2 12
#define IPC_QUEUE_CAPACITY (1U << IPC_QUEUE_LOG2)
#define IPC_QUEUE_MASK (IPC_QUEUE_CAPACITY - 1U)
#define IPC_INIT_MAGIC 0x49504331U

#ifndef __ASSEMBLER__
#include <stdint.h>

extern volatile uint32_t ipc_init_magic;
extern volatile uint32_t esp_to_snes_head;
extern volatile uint32_t esp_to_snes_tail;
extern volatile uint16_t esp_to_snes_data[IPC_QUEUE_CAPACITY];
extern volatile uint32_t snes_to_esp_head;
extern volatile uint32_t snes_to_esp_tail;
extern volatile uint16_t snes_to_esp_data[IPC_QUEUE_CAPACITY];

int esp_to_snes_push(uint16_t value);
uint16_t esp_to_snes_pop(void);
int esp_to_snes_free(void);

int snes_to_esp_push(uint16_t value);
uint16_t snes_to_esp_pop(void);
int snes_to_esp_free(void);
#endif

#endif
