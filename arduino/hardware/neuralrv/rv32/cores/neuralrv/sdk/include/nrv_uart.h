/**
 * @file nrv_uart.h
 * @brief UART driver (8N1, 8-byte hardware FIFOs, optional IRQ-driven RX ring buffer).
 */
#ifndef NRV_UART_H
#define NRV_UART_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/** Program the baud divisor for @p baud (rounded) using NRV_CLK_HZ. Called by crt0. */
void nrv_uart_init(uint32_t baud);
/** Return the baud rate actually produced by the current divisor. */
uint32_t nrv_uart_get_baud(void);
/** Blocking write of one raw byte (waits while the TX FIFO is full). */
void nrv_uart_putc(char c);
/** Blocking write of @p len bytes. */
void nrv_uart_write(const void *buf, size_t len);
/** Write a NUL-terminated string (no newline translation). */
void nrv_uart_puts(const char *s);
/** Number of received bytes that can be read without blocking (0 or more). */
int nrv_uart_available(void);
/** Non-blocking read: returns 0..255, or -1 if nothing has been received. */
int nrv_uart_read(void);
/** Blocking read of one byte. */
int nrv_uart_getc(void);
/** Wait until every queued byte has left the TX shift register. */
void nrv_uart_flush(void);
/**
 * Switch RX to interrupt mode: received bytes are moved from the 8-byte
 * hardware FIFO into a NRV_UART_RX_RING software ring buffer by the external
 * IRQ handler (prevents overruns while the main loop is busy).
 * Also enables global interrupts.
 */
void nrv_uart_rx_irq_enable(void);
/** Return to polled RX mode. */
void nrv_uart_rx_irq_disable(void);
/** Sticky error flags (UART STATUS bits 7:6: overrun, framing). */
uint32_t nrv_uart_errors(void);
/** Clear the sticky error flags (write-1-to-clear, RTL Dec 2026). */
void nrv_uart_clear_errors(void);

#ifdef __cplusplus
}
#endif
#endif /* NRV_UART_H */
