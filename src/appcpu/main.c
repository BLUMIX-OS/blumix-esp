#include <appcpu/engine/snes_engine.h>
#include <appcpu/gpio/snes_gpio.h>
#include <ipc/ipc.h>

int main(void)
{
	while (ipc_init_magic != IPC_INIT_MAGIC)
	{
		__asm__ volatile("memw" ::: "memory");
	}
	__asm__ volatile("memw" ::: "memory");

	if (snes_gpio_init() != 0)
	{
		return 1;
	}

	snes_engine_init();
	snes_engine_run();
	return 0;
}
