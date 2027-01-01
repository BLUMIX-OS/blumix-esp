#include <appcpu/engine/phases/snes_phase.h>
#include <ipc/ipc.h>

void snes_phase_b_update(struct snes_engine_context *engine, const struct snes_engine_event *event)
{
	if (!event->clock_rise)
	{
		return;
	}

	engine->captured_word = (uint16_t)((engine->captured_word << 1) | (event->latch ? 1U : 0U));
	engine->phase_b_rises++;
	if (engine->phase_b_rises >= 16U)
	{
		engine->snes_identified = true;
		if (engine->captured_word != 0U)
		{
			(void)snes_to_esp_push(engine->captured_word);
		}
		engine->phase = event->latch ? SNES_PHASE_B_DONE : SNES_PHASE_IDLE;
	}
}
