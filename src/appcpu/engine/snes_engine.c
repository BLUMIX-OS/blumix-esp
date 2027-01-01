#include <stdbool.h>
#include <stdint.h>

#include <appcpu/engine/snes_engine.h>
#include <appcpu/engine/phases/snes_phase.h>
#include <appcpu/gpio/snes_gpio.h>

#define CLOCK_BIT (1U << SNES_CLOCK_PIN)
#define LATCH_BIT (1U << SNES_LATCH_PIN)

static struct snes_engine_context engine;

void snes_engine_init(void)
{
	uint32_t inputs = snes_gpio_sample();

	engine.phase = SNES_PHASE_IDLE;
	engine.previous_clock = (inputs & CLOCK_BIT) != 0U;
	engine.previous_latch = (inputs & LATCH_BIT) != 0U;
	engine.latch_armed = false;
	engine.snes_identified = false;
	engine.phase = SNES_PHASE_BOOT;
	engine.output_word = 0U;
	engine.phase_a_rises = 0U;
	engine.captured_word = 0U;
	engine.phase_b_rises = 0U;
}

void snes_engine_run(void)
{
	while (true)
	{
		uint32_t inputs = snes_gpio_sample();
		struct snes_engine_event event = {
			.clock = (inputs & CLOCK_BIT) != 0U,
			.latch = (inputs & LATCH_BIT) != 0U,
		};

		event.clock_rise = event.clock && !engine.previous_clock;
		event.clock_fall = !event.clock && engine.previous_clock;
		event.latch_rise = event.latch && !engine.previous_latch;

		switch (engine.phase)
		{
		case SNES_PHASE_BOOT:
			snes_phase_boot_update(&engine, &event);
			break;
		case SNES_PHASE_IDLE:
			snes_phase_idle_update(&engine, &event);
			break;
		case SNES_PHASE_A:
			snes_phase_a_update(&engine, &event);
			break;
		case SNES_PHASE_B:
			snes_phase_b_update(&engine, &event);
			break;
		case SNES_PHASE_B_DONE:
			snes_phase_b_done_update(&engine, &event);
			break;
		}

		engine.previous_clock = event.clock;
		engine.previous_latch = event.latch;
	}
}
