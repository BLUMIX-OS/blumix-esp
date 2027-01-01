#include <appcpu/engine/phases/snes_phase.h>
#include <appcpu/gpio/snes_gpio.h>

#define ESP_PRESENT_WORD 0xA55AU

void snes_phase_boot_update(struct snes_engine_context *engine,
			    const struct snes_engine_event *event)
{
	if (event->latch_rise && !event->clock)
	{
		engine->latch_armed = true;
	}

	if (!event->latch && engine->previous_latch && engine->latch_armed && !event->clock)
	{
		engine->latch_armed = false;
		engine->output_word = ESP_PRESENT_WORD;
		engine->phase_a_rises = 0U;
		snes_gpio_write_data_bit(engine->output_word, 0U);
	}

	if (event->clock_rise)
	{
		engine->phase_a_rises++;
		if (engine->phase_a_rises >= 16U)
		{
			/* The next SNES transaction is its first Phase B (PING). */
			engine->phase = SNES_PHASE_B;
			engine->captured_word = 0U;
			engine->phase_b_rises = 0U;
		}
	}
	else if (event->clock_fall && engine->phase_a_rises < 16U)
	{
		snes_gpio_write_data_bit(engine->output_word, engine->phase_a_rises);
	}
}
