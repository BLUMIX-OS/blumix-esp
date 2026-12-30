#include <procpu/rom/rom_quiet.h>

__attribute__((section(".iram1.rom_quiet"))) int __wrap_ets_printf(const char *format, ...)
{
	(void)format;
	return 0;
}

__attribute__((section(".iram1.rom_quiet"))) int __wrap_esp_rom_printf(const char *format, ...)
{
	(void)format;
	return 0;
}

__attribute__((section(".iram1.rom_quiet"))) int
__wrap_esp_rom_output_tx_one_char(uint8_t character)
{
	(void)character;
	return 0;
}
