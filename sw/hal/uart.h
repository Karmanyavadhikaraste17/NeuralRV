/* ===================================================================
 * uart.h — UART Driver API (Bare-Metal, No OS)
 * =================================================================== */
#ifndef UART_H
#define UART_H

#include "soc.h"

/* Block until TX FIFO has space, then send one byte */
void uart_putc(char c);

/* Send a null-terminated string */
void uart_puts(const char *s);

/* Print a 32-bit value as 8 hex digits */
void uart_put_hex32(uint32_t val);

/* Print a decimal number (signed) */
void uart_put_dec(int32_t val);

/* Print newline (CR+LF) */
void uart_newline(void);

/* Non-blocking: returns 1 if a received byte is available */
int uart_rx_ready(void);

/* Blocking: wait for and return one received byte */
char uart_getc(void);

#endif /* UART_H */
