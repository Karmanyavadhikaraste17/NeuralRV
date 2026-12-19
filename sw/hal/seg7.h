/**
 * ============================================================================
 * @file seg7.h
 * @brief 8-Digit 7-Segment Display Peripheral Driver
 *
 * @details
 * This header provides the hardware abstraction layer for the on-chip 8-digit
 * multiplexed 7-segment display peripheral controller (base address 0x8000_4000).
 *
 * Display Operational Modes:
 *   - Hexadecimal Mode (SEG7_MODE_HEX = 0):
 *     The hardware automatically decodes each 4-bit nibble from SEG7_DISP_LO and
 *     SEG7_DISP_HI into the corresponding standard 0-F 7-segment LED segment pattern.
 *   - Raw Mode (SEG7_MODE_RAW = 1):
 *     Bypasses the internal decoder, permitting software to directly drive
 *     individual segments (A, B, C, D, E, F, G, DP) via SEG7_RAW_LO and SEG7_RAW_HI.
 *   - Digit Enable Control (SEG7_EN):
 *     An 8-bit bitmask enabling or disabling individual display digits (1 = illuminated,
 *     0 = power-saving blank).
 * ============================================================================
 */

#ifndef SEG7_H
#define SEG7_H

#include <stdint.h>

/**
 * @name 7-Segment Hardware Register Addresses
 * @{
 */
#define SEG7_BASE       0x80004000UL                                ///< 7-Segment Display MMIO Base Address
#define SEG7_DISP_LO    (*(volatile uint32_t *)(SEG7_BASE + 0x00))  ///< Hexadecimal Digits 3..0 (4 bits per digit)
#define SEG7_DISP_HI    (*(volatile uint32_t *)(SEG7_BASE + 0x04))  ///< Hexadecimal Digits 7..4 (4 bits per digit)
#define SEG7_RAW_LO     (*(volatile uint32_t *)(SEG7_BASE + 0x08))  ///< Raw Segment Masks Digits 3..0 (8 bits per digit)
#define SEG7_RAW_HI     (*(volatile uint32_t *)(SEG7_BASE + 0x0C))  ///< Raw Segment Masks Digits 7..4 (8 bits per digit)
#define SEG7_MODE       (*(volatile uint32_t *)(SEG7_BASE + 0x10))  ///< Operating Mode: 0 = Hex Decoder, 1 = Raw Bitmask
#define SEG7_EN         (*(volatile uint32_t *)(SEG7_BASE + 0x14))  ///< 8-bit Digit Enable Mask (Bit 0 = Digit 0)

#define SEG7_MODE_HEX   0                                           ///< Mode 0: Hardware Hexadecimal Decoder
#define SEG7_MODE_RAW   1                                           ///< Mode 1: Direct Raw Segment Control
/** @} */

/**
 * @brief Output a 64-bit value as an 8-digit hexadecimal number on the displays.
 *
 * Configures the display to Hexadecimal decoding mode and writes the upper
 * and lower 32-bit values to the display registers.
 *
 * @param hi 32-bit value containing nibbles for Digits 7..4.
 * @param lo 32-bit value containing nibbles for Digits 3..0.
 */
static inline void seg7_write_hex(uint32_t hi, uint32_t lo) {
    SEG7_MODE = SEG7_MODE_HEX;
    SEG7_DISP_LO = lo;
    SEG7_DISP_HI = hi;
}

/**
 * @brief Output arbitrary raw segment patterns directly to all 8 display digits.
 *
 * Configures the display to Raw mode, permitting custom characters, status symbols,
 * or dashes to be shown.
 *
 * @param hi 32-bit bitmask defining segment states for Digits 7..4 (8 bits per digit).
 * @param lo 32-bit bitmask defining segment states for Digits 3..0 (8 bits per digit).
 */
static inline void seg7_write_raw(uint32_t hi, uint32_t lo) {
    SEG7_MODE = SEG7_MODE_RAW;
    SEG7_RAW_LO = lo;
    SEG7_RAW_HI = hi;
}

/**
 * @brief Configure the active digit illumination enable mask.
 *
 * Allows selective blanking of unused digits to improve visual readability
 * and reduce FPGA power consumption.
 *
 * @param mask 8-bit bitmask where bit 0 controls Digit 0, bit 7 controls Digit 7.
 */
static inline void seg7_set_enable(uint8_t mask) {
    SEG7_EN = (uint32_t)mask;
}

#endif /* SEG7_H */

