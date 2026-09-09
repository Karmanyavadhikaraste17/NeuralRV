/* ===================================================================
 * uart.c — UART Driver Implementation (Harvard-safe)
 *
 * No string literals — all output is character-by-character.
 * Uses hardware status register polling instead of blind delay loops.
 * =================================================================== */
#include "uart.h"

void uart_putc(char c) {
    /* Spin until TX FIFO is not full */
    while (UART_STATUS & UART_STATUS_TX_FULL)
        ;
    UART_TX_DATA = (uint32_t)(uint8_t)c;
}

void uart_puts(const char *s) {
    while (*s)
        uart_putc(*s++);
}

void uart_put_hex32(uint32_t val) {
    uart_putc('0');
    uart_putc('x');
    for (int i = 28; i >= 0; i -= 4) {
        uint8_t nib = (val >> i) & 0xF;
        uart_putc(nib < 10 ? '0' + nib : 'A' + nib - 10);
    }
}

void uart_put_dec(int32_t val) {
    char buf[12];
    int  pos = 0;
    int  neg = 0;

    if (val < 0) {
        neg = 1;
        val = -val;
    }
    if (val == 0) {
        uart_putc('0');
        return;
    }
    while (val > 0) {
        buf[pos++] = '0' + (val % 10);
        val /= 10;
    }
    if (neg) uart_putc('-');
    while (pos > 0)
        uart_putc(buf[--pos]);
}

void uart_newline(void) {
    uart_putc('\r');
    uart_putc('\n');
}

int uart_rx_ready(void) {
    return (UART_STATUS & UART_STATUS_RX_VALID) ? 1 : 0;
}

char uart_getc(void) {
    while (!uart_rx_ready())
        ;
    return (char)(UART_RX_DATA & 0xFF);
}
