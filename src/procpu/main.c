#include <zephyr/kernel.h>

#include <procpu/uart/uart.h>

int main(void)
{
	if (procpu_uart_init() != 0)
	{
		return 1;
	}

	while (true)
	{
		procpu_uart_poll();
		k_sleep(K_MSEC(1));
	}

	return 0;
}
