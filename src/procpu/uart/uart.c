#include <stdint.h>

#include <zephyr/device.h>
#include <zephyr/drivers/uart.h>

#include <ipc/ipc.h>
#include <procpu/uart/uart.h>

static const struct device *const uart = DEVICE_DT_GET(DT_CHOSEN(zephyr_console));

enum uart_rx_state
{
	UART_RX_WAIT_STX,
	UART_RX_LOW_BYTE,
	UART_RX_HIGH_BYTE,
	UART_RX_WAIT_ETX,
};

static enum uart_rx_state rx_state;
static uint8_t rx_low;
static uint16_t rx_word;

int procpu_uart_init(void)
{
	return device_is_ready(uart) ? 0 : -1;
}

static void uart_send_word(uint16_t word)
{
	/* UART framing is STX, little-endian word, ETX. */
	uart_poll_out(uart, PROCPU_UART_STX);
	uart_poll_out(uart, (unsigned char)word);
	uart_poll_out(uart, (unsigned char)(word >> 8));
	uart_poll_out(uart, PROCPU_UART_ETX);
}

static void uart_poll_rx(void)
{
	unsigned char byte;

	while (uart_poll_in(uart, &byte) == 0)
	{
		switch (rx_state)
		{
		case UART_RX_WAIT_STX:
			if (byte == PROCPU_UART_STX)
			{
				rx_state = UART_RX_LOW_BYTE;
			}
			break;
		case UART_RX_LOW_BYTE:
			rx_low = byte;
			rx_state = UART_RX_HIGH_BYTE;
			break;
		case UART_RX_HIGH_BYTE:
			rx_word = (uint16_t)(((uint16_t)byte << 8) | rx_low);
			rx_state = UART_RX_WAIT_ETX;
			break;
		case UART_RX_WAIT_ETX:
			if (byte == PROCPU_UART_ETX)
			{
				(void)esp_to_snes_push(rx_word);
				rx_state = UART_RX_WAIT_STX;
			}
			else if (byte == PROCPU_UART_STX)
			{
				/* Resynchronize if the prior frame ended early. */
				rx_state = UART_RX_LOW_BYTE;
			}
			else
			{
				rx_state = UART_RX_WAIT_STX;
			}
			break;
		}
	}
}

void procpu_uart_poll(void)
{
	uint16_t word;

	uart_poll_rx();
	while ((word = snes_to_esp_pop()) != 0U)
	{
		uart_send_word(word);
	}
}
