/**
 * ============================================================================
 * @file uart.h
 * @brief Universal Asynchronous Receiver-Transmitter (UART) Driver API
 *
 * @details
 * This module provides the bare-metal hardware abstraction layer (HAL) interface
 * for the on-chip AXI4 memory-mapped UART peripheral controller.
 *
 * Communication Architecture & Protocol:
 *   - Standard 8N1 serial protocol: 8 data bits, no parity bit, 1 stop bit.
 *   - Configured for 115200 baud operation driven by the 50 MHz SoC system clock.
 *   - Independent 16-deep hardware FIFO buffers for transmit and receive channels.
 *   - Hardware status register polling guarantees zero lost bytes without requiring
 *     an underlying operating system kernel or dynamic memory heap.
 *   - Harvard-safe character streaming routines prevent data/instruction bus stalls.
 * ============================================================================
 */

#ifndef UART_H
#define UART_H

#include "soc.h"

/**
 * @brief Transmit a single character over the UART interface (blocking).
 *
 * Polls the UART_STATUS register until the transmit FIFO indicates available space,
 * then writes the character to the UART_TX_DATA register.
 *
 * @param c Character byte to transmit.
 */
void uart_putc(char c);

/**
 * @brief Transmit a null-terminated string over the UART interface.
 *
 * Sequentially outputs each character in the string buffer using uart_putc().
 *
 * @param s Pointer to constant null-terminated string buffer.
 */
void uart_puts(const char *s);

/**
 * @brief Format and transmit a 32-bit unsigned integer as an 8-digit hexadecimal string.
 *
 * Prepend with "0x" and outputs 8 uppercase ASCII hexadecimal characters.
 *
 * @param val 32-bit unsigned integer value to print.
 */
void uart_put_hex32(uint32_t val);

/**
 * @brief Format and transmit a signed 32-bit integer as a decimal ASCII string.
 *
 * Handles negative signs, zero, and positive values by converting digits into
 * an internal reverse buffer without allocating heap memory.
 *
 * @param val Signed 32-bit integer value to print.
 */
void uart_put_dec(int32_t val);

/**
 * @brief Output a standard carriage return and newline sequence (CRLF: "\r\n").
 */
void uart_newline(void);

/**
 * @brief Check if received data is available in the UART receive FIFO (non-blocking).
 *
 * Queries the UART_STATUS register RX_VALID flag.
 *
 * @return 1 if at least one unread byte is present in the FIFO, 0 otherwise.
 */
int uart_rx_ready(void);

/**
 * @brief Read a single character from the UART receive FIFO (blocking).
 *
 * Spins until uart_rx_ready() returns true, then reads and returns the byte
 * from UART_RX_DATA register.
 *
 * @return Received character byte.
 */
char uart_getc(void);

#endif /* UART_H */

