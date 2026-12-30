#ifndef BLUMIX_SNES_ENGINE_H
#define BLUMIX_SNES_ENGINE_H

#define SNES_IRAM_CODE __attribute__((section(".iram1.snes_engine"), noinline))

void snes_engine_init(void) SNES_IRAM_CODE;
void snes_engine_run(void) SNES_IRAM_CODE;

#endif
