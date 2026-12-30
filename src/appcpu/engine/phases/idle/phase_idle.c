#include <appcpu/engine/phases/snes_phase.h>
#include <appcpu/gpio/snes_gpio.h>
#include <ipc/ipc.h>

void snes_phase_idle_update(struct snes_engine_context *engine,
			    const struct snes_engine_event *event)
{
	if (event->latch_rise && !event->clock)
	{
		engine->latch_armed = true;
	}
	if (!event->latch && engine->previous_latch && engine->latch_armed && !event->clock)
	{
		engine->latch_armed = false;
		engine->output_word = esp_to_snes_pop();
		snes_gpio_write_data_bit(engine->output_word, 0U);
		engine->phase_a_rises = 0U;
		engine->phase = SNES_PHASE_A;
	}
	else if (!event->latch && engine->previous_latch)
	{
		engine->latch_armed = false;
	}
}
