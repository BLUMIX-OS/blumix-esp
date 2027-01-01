#include <zephyr/device.h>
#include <zephyr/drivers/gpio.h>

#include <appcpu/gpio/snes_gpio.h>
#include <ipc/ipc.h>

static const struct device *const gpio = DEVICE_DT_GET(DT_NODELABEL(gpio0));

int snes_gpio_init(void)
{
	if (!device_is_ready(gpio))
	{
		return -1;
	}

	(void)gpio_pin_configure(gpio, SNES_DATA_PIN, GPIO_OUTPUT_INACTIVE);
	(void)gpio_pin_configure(gpio, SNES_CLOCK_PIN, GPIO_INPUT);
	(void)gpio_pin_configure(gpio, SNES_LATCH_PIN, GPIO_INPUT);
	return 0;
}
