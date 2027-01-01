#include <appcpu/engine/phases/snes_phase.h>
#include <appcpu/gpio/snes_gpio.h>

void snes_phase_a_update(struct snes_engine_context *engine, const struct snes_engine_event *event)
{
	if (event->clock_rise)
	{
		engine->phase_a_rises++;
		if (engine->phase_a_rises >= 16U)
		{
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
