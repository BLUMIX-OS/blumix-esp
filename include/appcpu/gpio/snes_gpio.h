#ifndef BLUMIX_SNES_GPIO_H
#define BLUMIX_SNES_GPIO_H

#include <stdint.h>

#include <ipc/ipc.h>

int snes_gpio_init(void);

static inline __attribute__((always_inline)) uint32_t snes_gpio_sample(void)
{
	return *(volatile uint32_t *)0x3FF4403CU;
}

static inline __attribute__((always_inline)) void snes_gpio_write_data_bit(uint16_t word,
									   unsigned int index)
{
	uint32_t data_bit = 1U << SNES_DATA_PIN;

	if (((word >> (15U - index)) & 1U) != 0U)
	{
		*(volatile uint32_t *)0x3FF44008U = data_bit;
	}
	else
	{
		*(volatile uint32_t *)0x3FF4400CU = data_bit;
	}
}

#endif
