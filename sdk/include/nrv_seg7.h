/**
 * @file nrv_seg7.h
 * @brief 8-digit seven-segment display driver (DE2-115 HEX7..HEX0).
 *
 * Digit 0 is the right-most display (HEX0).
 */
#ifndef NRV_SEG7_H
#define NRV_SEG7_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/** Segment bits for raw mode: bit0 = a ... bit6 = g (1 = lit). */
enum {
    NRV_SEG_A = 1 << 0, NRV_SEG_B = 1 << 1, NRV_SEG_C = 1 << 2, NRV_SEG_D = 1 << 3,
    NRV_SEG_E = 1 << 4, NRV_SEG_F = 1 << 5, NRV_SEG_G = 1 << 6
};

/** Show a 32-bit value as 8 hexadecimal digits. */
void nrv_seg7_hex(uint32_t value);
/** Show a signed decimal number (right aligned, leading zeros blanked, '-' for negatives). */
void nrv_seg7_dec(int32_t value);
/** Enable/disable individual digits (bit n = HEXn). */
void nrv_seg7_enable(uint8_t mask);
/** Write raw segment patterns for all 8 digits (segs[0] = HEX0). Switches to raw mode. */
void nrv_seg7_raw(const uint8_t segs[8]);
/** Blank the display. */
void nrv_seg7_clear(void);

#ifdef __cplusplus
}
#endif
#endif /* NRV_SEG7_H */
