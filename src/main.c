#include <stdbool.h>
#include <zephyr/device.h>
#include <zephyr/drivers/gpio.h>
#include <zephyr/drivers/uart.h>
#include <zephyr/kernel.h>

#define CLOCK_PIN 18
#define DATA_PIN 19
#define LATCH_PIN 23

#define FIFO_SIZE 8

enum snes_state
{
	STATE_IDLE,
	STATE_PHASE_A,
	STATE_PHASE_B,
	STATE_PHASE_B_DONE,
};

static const struct device *const gpio = DEVICE_DT_GET(DT_NODELABEL(gpio0));
static const struct device *const uart = DEVICE_DT_GET(DT_CHOSEN(zephyr_console));

static uint16_t fifo[FIFO_SIZE];
static unsigned int fifo_head;
static unsigned int fifo_tail;
static unsigned int fifo_count;

static unsigned char rx_high;
static bool rx_have_high;

static void fifo_push(uint16_t word)
{
	if (fifo_count == FIFO_SIZE)
	{
		return;
	}
	fifo[fifo_tail] = word;
	fifo_tail = (fifo_tail + 1U) % FIFO_SIZE;
	fifo_count++;
}

static bool fifo_pop(uint16_t *word)
{
	if (fifo_count == 0U)
	{
		return false;
	}
	*word = fifo[fifo_head];
	fifo_head = (fifo_head + 1U) % FIFO_SIZE;
	fifo_count--;
	return true;
}

static void uart_send_word(uint16_t word)
{
	uart_poll_out(uart, (unsigned char)((word >> 8) & 0xFFU));
	uart_poll_out(uart, (unsigned char)(word & 0xFFU));
}

static void uart_poll_rx(void)
{
	unsigned char byte;

	while (uart_poll_in(uart, &byte) == 0)
	{
		if (!rx_have_high)
		{
			rx_high = byte;
			rx_have_high = true;
		}
		else
		{
			uint16_t word = (uint16_t)(((uint16_t)rx_high << 8) | byte);

			rx_have_high = false;
			fifo_push(word);
		}
	}
}

static void set_data_bit(uint16_t word, unsigned int index)
{
	int bit = (word >> (15U - index)) & 1U;

	gpio_pin_set_raw(gpio, DATA_PIN, bit);
}

int main(void)
{
	enum snes_state state = STATE_IDLE;
	int previous_clock = 0;
	int previous_latch = 0;
	bool latch_armed = false;
	uint16_t output_word = 0;
	unsigned int phase_a_rises = 0;
	uint16_t captured = 0;
	unsigned int phase_b_rises = 0;

	if (!device_is_ready(gpio) || !device_is_ready(uart))
	{
		return 1;
	}

	gpio_pin_configure(gpio, CLOCK_PIN, GPIO_INPUT);
	gpio_pin_configure(gpio, LATCH_PIN, GPIO_INPUT);
	gpio_pin_configure(gpio, DATA_PIN, GPIO_OUTPUT_INACTIVE);

	while (true)
	{
		int clock;
		int latch;
		bool clock_rise;
		bool clock_fall;
		bool latch_fall;

		uart_poll_rx();
		clock = gpio_pin_get_raw(gpio, CLOCK_PIN);
		latch = gpio_pin_get_raw(gpio, LATCH_PIN);
		if (clock < 0 || latch < 0)
		{
			k_sleep(K_MSEC(1));
			continue;
		}

		clock_rise = clock && !previous_clock;
		clock_fall = !clock && previous_clock;
		latch_fall = !latch && previous_latch;

		if (state == STATE_IDLE)
		{
			if (latch && !previous_latch && !clock)
			{
				latch_armed = true;
			}
			if (latch_fall && latch_armed && !clock)
			{
				latch_armed = false;
				if (!fifo_pop(&output_word))
				{
					output_word = 0;
				}
				set_data_bit(output_word, 0);
				phase_a_rises = 0;
				state = STATE_PHASE_A;
			}
			else if (latch_fall)
			{
				latch_armed = false;
			}
		}
		else if (state == STATE_PHASE_A)
		{
			if (clock_rise)
			{
				phase_a_rises++;
				if (phase_a_rises >= 16U)
				{
					state = STATE_PHASE_B;
					captured = 0;
					phase_b_rises = 0;
				}
			}
			else if (clock_fall)
			{
				if (phase_a_rises < 16U)
				{
					set_data_bit(output_word, phase_a_rises);
				}
			}
		}
		else if (state == STATE_PHASE_B)
		{
			if (clock_rise)
			{
				captured = (uint16_t)((captured << 1) | (latch ? 1U : 0U));
				phase_b_rises++;
				if (phase_b_rises >= 16U)
				{
					if (captured != 0U)
					{
						uart_send_word(captured);
					}
					state = latch ? STATE_PHASE_B_DONE : STATE_IDLE;
				}
			}
		}
		else if (state == STATE_PHASE_B_DONE)
		{
			if (!latch)
			{
				state = STATE_IDLE;
			}
		}

		previous_clock = clock;
		previous_latch = latch;
		k_sleep(K_MSEC(1));
	}
	return 0;
}
