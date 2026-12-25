/**
 * @file uart.c
 * @brief UART driver implementation (see nrv_uart.h).
 */
#include "nrv_config.h"
#include "nrv_uart.h"
#include "nrv_irq.h"
#include "neuralrv_regs.h"

#define ST_TX_FULL  NRV_UART_STATUS_TX_FULL_Msk
#define ST_TX_BUSY  NRV_UART_STATUS_TX_BUSY_Msk
#define ST_RX_VALID NRV_UART_STATUS_RX_VALID_Msk

static volatile uint8_t  s_ring[NRV_UART_RX_RING];
static volatile uint16_t s_head, s_tail;   /* head: written by ISR, tail: by reader */
static volatile uint8_t  s_irq_mode;

void nrv_uart_init(uint32_t baud)
{
    if (baud == 0)
        baud = NRV_UART_BAUD;
    uint32_t div = (uint32_t)((NRV_CLK_HZ + baud / 2u) / baud);
    if (div < 2u)
        div = 2u;
    if (div > 0xFFFFu)
        div = 0xFFFFu;
    NRV_UART_BAUDDIV = div;
}

uint32_t nrv_uart_get_baud(void)
{
    uint32_t div = NRV_UART_BAUDDIV & 0xFFFFu;
    return div ? (uint32_t)(NRV_CLK_HZ / div) : 0u;
}

void nrv_uart_putc(char c)
{
    while (NRV_UART_STATUS & ST_TX_FULL) {
    }
    NRV_UART_TXDATA = (uint8_t)c;
}

void nrv_uart_write(const void *buf, size_t len)
{
    const uint8_t *p = (const uint8_t *)buf;
    while (len--)
        nrv_uart_putc((char)*p++);
}

void nrv_uart_puts(const char *s)
{
    while (*s)
        nrv_uart_putc(*s++);
}

static void uart_rx_isr(void)
{
    while (NRV_UART_STATUS & ST_RX_VALID) {
        uint8_t b = (uint8_t)NRV_UART_RXDATA;
        uint16_t next = (uint16_t)((s_head + 1u) % NRV_UART_RX_RING);
        if (next != s_tail) {          /* drop byte if ring is full */
            s_ring[s_head] = b;
            s_head = next;
        }
    }
    /* one handler serves UART, NPU and DMA: a source nobody clears would interrupt for ever */
    uint32_t others = nrv_irq_ext_pending() & nrv_irq_ext_enabled() & ~NRV_IRQ_SRC_UART;
    if (others)
        nrv_irq_ext_enable(nrv_irq_ext_enabled() & ~others);
}

int nrv_uart_available(void)
{
    if (s_irq_mode)
        return (int)((s_head + NRV_UART_RX_RING - s_tail) % NRV_UART_RX_RING);
    return (NRV_UART_STATUS & ST_RX_VALID) ? 1 : 0;
}

int nrv_uart_read(void)
{
    if (s_irq_mode) {
        if (s_head == s_tail)
            return -1;
        uint8_t b = s_ring[s_tail];
        s_tail = (uint16_t)((s_tail + 1u) % NRV_UART_RX_RING);
        return b;
    }
    if (!(NRV_UART_STATUS & ST_RX_VALID))
        return -1;
    return (int)(NRV_UART_RXDATA & 0xFFu);
}

int nrv_uart_getc(void)
{
    int c;
    while ((c = nrv_uart_read()) < 0) {
    }
    return c;
}

void nrv_uart_flush(void)
{
    while (NRV_UART_STATUS & ST_TX_BUSY) {
    }
}

void nrv_uart_rx_irq_enable(void)
{
    s_head = s_tail = 0;
    s_irq_mode = 1;
    nrv_irq_attach(NRV_IRQ_EXTERNAL, uart_rx_isr);
    nrv_irq_enable(NRV_IRQ_EXTERNAL);
    nrv_irq_allow();
}

void nrv_uart_rx_irq_disable(void)
{
    nrv_irq_disable(NRV_IRQ_EXTERNAL);
    s_irq_mode = 0;
}

uint32_t nrv_uart_errors(void)
{
    return NRV_UART_STATUS & (NRV_UART_STATUS_OVERRUN_Msk | NRV_UART_STATUS_FRAME_ERR_Msk);
}

void nrv_uart_clear_errors(void)
{
    NRV_UART_STATUS = NRV_UART_STATUS_OVERRUN_Msk | NRV_UART_STATUS_FRAME_ERR_Msk;
}
