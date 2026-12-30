#ifndef BLUMIX_ROM_QUIET_H
#define BLUMIX_ROM_QUIET_H

#include <stdint.h>

int __wrap_ets_printf(const char *format, ...);
int __wrap_esp_rom_printf(const char *format, ...);
int __wrap_esp_rom_output_tx_one_char(uint8_t character);

#endif
