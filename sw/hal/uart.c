/**
 * ============================================================================
 * @file uart.c
 * @brief Universal Asynchronous Receiver-Transmitter (UART) Driver Implementation
 *
 * @details
 * This driver module implements the serial communications interface for the
 * NeuralRV SoC architecture. The UART controller is attached to the AXI4 bus
 * interconnect as a memory-mapped peripheral slave at base address 0x8000_1000.
 *
 * Architectural Characteristics:
 *   - Bus Protocol: Connected to CPU pipeline memory stage via AXI4 interconnect.
 *   - Clock & Frequency: Calibrated for a 50 MHz SoC system clock frequency,
 *     achieving a standard 115200 baud rate with an internal baud rate divider.
 *   - Register Map: Direct access to UART_TX_DATA, UART_RX_DATA, UART_STATUS,
 *     and UART_BAUD_DIV control registers.
 *   - Flow Control: Status register polling verifies FIFO thresholds to prevent
 *     buffer overruns and pipeline stalls.
 *   - Harvard Architecture Safety: Pure character-by-character streaming prevents
 *     unaligned data loads or rodata memory conflicts during bare-metal execution.
 * ============================================================================
 */

#include "uart.h"

/**
 * @brief Transmit a single character over UART (blocking).
 *
 * Implements a hardware polling loop that checks the UART_STATUS register.
 * If the transmit FIFO is full (UART_STATUS_TX_FULL), the CPU spins until
 * a slot becomes available, then writes the byte into the UART_TX_DATA register.
 *
 * @param c Character byte to transmit.
 */
void uart_putc(char c) {
    /* Poll status register until TX FIFO is no longer full */
    while ((UART_STATUS & UART_STATUS_TX_FULL) != 0) {
        /* Busy wait loop */
    }
    UART_TX_DATA = (uint32_t)(uint8_t)c;
}

/**
 * @brief Transmit a null-terminated ASCII string over UART.
 *
 * Iteratively transmits each character through the hardware FIFO interface.
 *
 * @param s Pointer to null-terminated string buffer.
 */
void uart_puts(const char *s) {
    while (*s != '\0') {
        uart_putc(*s++);
    }
}

/**
 * @brief Print a 32-bit unsigned integer formatted as an 8-character hex string.
 *
 * Emits the "0x" prefix followed by 8 uppercase hexadecimal ASCII characters,
 * processing 4-bit nibbles from most-significant to least-significant.
 *
 * @param val 32-bit machine register or data word to display.
 */
void uart_put_hex32(uint32_t val) {
    uart_putc('0');
    uart_putc('x');
    for (int i = 28; i >= 0; i -= 4) {
        uint8_t nib = (uint8_t)((val >> i) & 0x0F);
        uart_putc(nib < 10 ? (char)('0' + nib) : (char)('A' + (nib - 10)));
    }
}

/**
 * @brief Print a signed 32-bit integer formatted as a base-10 decimal ASCII string.
 *
 * Extracts digits using modulo and integer division, buffers them in reverse order
 * on the CPU execution stack, and prints the result with an optional negative sign.
 *
 * @param val Signed 32-bit integer to format and transmit.
 */
void uart_put_dec(int32_t val) {
    char buf[12];
    int pos = 0;
    int neg = 0;

    if (val < 0) {
        neg = 1;
        val = -val;
    }
    if (val == 0) {
        uart_putc('0');
        return;
    }
    while (val > 0) {
        buf[pos++] = (char)('0' + (val % 10));
        val /= 10;
    }
    if (neg) {
        uart_putc('-');
    }
    while (pos > 0) {
        uart_putc(buf[--pos]);
    }
}

/**
 * @brief Transmit a carriage return followed by line feed (CRLF: "\r\n").
 */
void uart_newline(void) {
    uart_putc('\r');
    uart_putc('\n');
}

/**
 * @brief Query UART receiver status register for pending incoming data.
 *
 * Reads the UART_STATUS register to determine if the receive FIFO contains
 * at least one valid byte (UART_STATUS_RX_VALID).
 *
 * @return 1 if valid character is available in RX FIFO, 0 if FIFO is empty.
 */
int uart_rx_ready(void) {
    return (UART_STATUS & UART_STATUS_RX_VALID) ? 1 : 0;
}

/**
 * @brief Read a single character from the UART receive FIFO (blocking).
 *
 * Spins until the UART controller signals that valid data has arrived in the
 * receive FIFO, then reads and returns the lower 8 bits of UART_RX_DATA register.
 *
 * @return 8-bit character read from the serial port.
 */
char uart_getc(void) {
    while (!uart_rx_ready()) {
        /* Busy wait until RX FIFO has data */
    }
    return (char)(UART_RX_DATA & 0xFF);
}

