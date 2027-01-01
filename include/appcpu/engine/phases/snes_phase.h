#ifndef BLUMIX_SNES_PHASE_H
#define BLUMIX_SNES_PHASE_H

#include <stdbool.h>
#include <stdint.h>

#include <appcpu/engine/snes_engine.h>

enum snes_engine_phase
{
	SNES_PHASE_BOOT,
	SNES_PHASE_IDLE,
	SNES_PHASE_A,
	SNES_PHASE_B,
	SNES_PHASE_B_DONE,
};

struct snes_engine_context
{
	enum snes_engine_phase phase;
	bool previous_clock;
	bool previous_latch;
	bool latch_armed;
	bool snes_identified;
	uint16_t output_word;
	unsigned int phase_a_rises;
	uint16_t captured_word;
	unsigned int phase_b_rises;
};

struct snes_engine_event
{
	bool clock;
	bool latch;
	bool clock_rise;
	bool clock_fall;
	bool latch_rise;
};

void snes_phase_idle_update(struct snes_engine_context *engine,
			    const struct snes_engine_event *event) SNES_IRAM_CODE;
void snes_phase_boot_update(struct snes_engine_context *engine,
			    const struct snes_engine_event *event) SNES_IRAM_CODE;
void snes_phase_a_update(struct snes_engine_context *engine,
			 const struct snes_engine_event *event) SNES_IRAM_CODE;
void snes_phase_b_update(struct snes_engine_context *engine,
			 const struct snes_engine_event *event) SNES_IRAM_CODE;
void snes_phase_b_done_update(struct snes_engine_context *engine,
			      const struct snes_engine_event *event) SNES_IRAM_CODE;

#endif
