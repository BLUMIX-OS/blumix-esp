#include <stdint.h>

#include <zephyr/init.h>

#include <soc.h>
#include <ipc/ipc.h>
#include <procpu/bootstrap/bootstrap.h>

#define GPIO_OUT_W1TC_ADDR 0x3FF4400CU
#define GPIO_ENABLE_W1TS_ADDR 0x3FF44024U
#define DATA_BIT (1U << SNES_DATA_PIN)
#define PROC_BOOTSTRAP_INIT_PRIORITY 40

extern int esp_appcpu_image_start(unsigned int hdr_offset);

int procpu_bootstrap_init(void)
{
	volatile uint32_t *gpio_out_w1tc = (volatile uint32_t *)GPIO_OUT_W1TC_ADDR;
	volatile uint32_t *gpio_enable_w1ts = (volatile uint32_t *)GPIO_ENABLE_W1TS_ADDR;

	/* Drive DATA low before making the output active or starting APP_CPU. */
	*gpio_out_w1tc = DATA_BIT;
	*gpio_enable_w1ts = DATA_BIT;
	ipc_init_magic = 0U;
	esp_to_snes_head = 0U;
	esp_to_snes_tail = 0U;
	snes_to_esp_head = 0U;
	snes_to_esp_tail = 0U;
	for (unsigned int i = 0; i < IPC_QUEUE_CAPACITY; i++)
	{
		esp_to_snes_data[i] = 0U;
		snes_to_esp_data[i] = 0U;
	}
	__asm__ volatile("memw" ::: "memory");
	ipc_init_magic = IPC_INIT_MAGIC;
	__asm__ volatile("memw" ::: "memory");

	/* MCUboot starts PROCPU; load the companion AMP image after IPC is ready. */
	return esp_appcpu_image_start(0x20U);
}

SYS_INIT(procpu_bootstrap_init, POST_KERNEL, PROC_BOOTSTRAP_INIT_PRIORITY);
