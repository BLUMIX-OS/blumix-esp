#include <appcpu/engine/phases/snes_phase.h>

void snes_phase_b_done_update(struct snes_engine_context *engine,
			      const struct snes_engine_event *event)
{
	if (!event->latch)
	{
		engine->phase = SNES_PHASE_IDLE;
	}
}
