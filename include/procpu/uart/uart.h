#ifndef BLUMIX_PROCPU_UART_H
#define BLUMIX_PROCPU_UART_H

#define PROCPU_UART_STX 0x02U
#define PROCPU_UART_ETX 0x03U

int procpu_uart_init(void);
void procpu_uart_poll(void);

#endif
