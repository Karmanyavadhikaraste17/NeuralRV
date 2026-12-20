/* uart.c (TARGET=litex) -- nrv_uart_* on the LiteX UART CSRs (baud fixed in gateware). */
#include <stdint.h>
#include "nrv_config.h"
#include "neuralrv_regs.h"
#include "nrv_uart.h"
#include "nrv_irq.h"

#define UART_EV_TX 0x1
#define UART_EV_RX 0x2

int __nrv_uart_rx_irq_on;
static volatile uint8_t  ring[NRV_UART_RX_RING];
static volatile uint32_t r_head, r_tail;

void nrv_uart_init(uint32_t baud) { (void)baud; uart_ev_pending_write(UART_EV_TX | UART_EV_RX); }
uint32_t nrv_uart_get_baud(void) { return NRV_UART_BAUD; }

void nrv_uart_putc(char c)
{
    while (uart_txfull_read()) { }
    uart_rxtx_write((uint8_t)c);
}
void nrv_uart_write(const void *buf, size_t len)
{
    const char *p = (const char *)buf;
    while (len--) nrv_uart_putc(*p++);
}
void nrv_uart_puts(const char *s) { while (*s) nrv_uart_putc(*s++); }

static int hw_avail(void) { return !uart_rxempty_read(); }
static int hw_read(void)
{
    int c = (int)(uart_rxtx_read() & 0xFF);
    uart_ev_pending_write(UART_EV_RX);
    return c;
}

void __nrv_uart_rx_isr(void)
{
    while (hw_avail()) {
        int c = hw_read();
        uint32_t n = (r_head + 1) % NRV_UART_RX_RING;
        if (n != r_tail) { ring[r_head] = (uint8_t)c; r_head = n; }
    }
}

int nrv_uart_available(void)
{
    if (__nrv_uart_rx_irq_on) return (int)((r_head + NRV_UART_RX_RING - r_tail) % NRV_UART_RX_RING);
    return hw_avail();
}
int nrv_uart_read(void)
{
    if (__nrv_uart_rx_irq_on) {
        if (r_head == r_tail) return -1;
        int c = ring[r_tail];
        r_tail = (r_tail + 1) % NRV_UART_RX_RING;
        return c;
    }
    return hw_avail() ? hw_read() : -1;
}
int nrv_uart_getc(void)
{
    int c;
    while ((c = nrv_uart_read()) < 0) { }
    return c;
}
void nrv_uart_flush(void)
{
#ifdef CSR_UART_TXEMPTY_ADDR
    while (!uart_txempty_read()) { }
#endif
}
void nrv_uart_rx_irq_enable(void)
{
    __nrv_uart_rx_irq_on = 1;
    uart_ev_pending_write(UART_EV_RX);
    uart_ev_enable_write(UART_EV_RX);
    nrv_irq_ext_enable(nrv_irq_ext_enabled() | NRV_IRQ_SRC_UART);
    nrv_irq_enable(NRV_IRQ_EXTERNAL);
    nrv_irq_global_enable();
}
void nrv_uart_rx_irq_disable(void)
{
    uart_ev_enable_write(0);
    __nrv_uart_rx_irq_on = 0;
}
uint32_t nrv_uart_errors(void) { return 0; }
void nrv_uart_clear_errors(void) { }
