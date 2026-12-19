/**
 * uart_echo - line editor over the serial port: echoes characters, and on Enter
 * prints the line back in upper case with its length. Uses the IRQ-driven RX
 * ring buffer when built with APP_CFLAGS=-DUSE_RX_IRQ=1 (polling by default).
 *
 * Simulation: make APP=examples/uart_echo sim SIM_ARGS=+uart_in=hello\r
 */
#include <ctype.h>
#include <stdio.h>
#include <neuralrv.h>

#ifndef USE_RX_IRQ
#define USE_RX_IRQ 0
#endif

int main(void)
{
    char line[64];
    unsigned len = 0;
#if USE_RX_IRQ
    nrv_uart_rx_irq_enable();
#endif
    printf("uart_echo ready (%lu baud). Type a line:\n> ", (unsigned long)nrv_uart_get_baud());
    for (;;) {
        int c = nrv_uart_read();
        if (c < 0)
            continue;
        if (c == '\r' || c == '\n') {
            line[len] = '\0';
            for (unsigned i = 0; i < len; i++)
                line[i] = (char)toupper((unsigned char)line[i]);
            printf("\nyou typed %u chars: %s\n> ", len, line);
            len = 0;
        } else if ((c == 8 || c == 127) && len > 0) {
            len--;
            nrv_uart_puts("\b \b");
        } else if (len < sizeof(line) - 1 && c >= 32) {
            line[len++] = (char)c;
            nrv_uart_putc((char)c);
        }
    }
}
