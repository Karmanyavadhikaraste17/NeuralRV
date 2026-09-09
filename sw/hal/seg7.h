#ifndef SEG7_H
#define SEG7_H

#include <stdint.h>

#define SEG7_BASE      0x80004000
#define SEG7_DISP_LO   (*(volatile uint32_t*)(SEG7_BASE + 0x00))
#define SEG7_DISP_HI   (*(volatile uint32_t*)(SEG7_BASE + 0x04))
#define SEG7_RAW_LO    (*(volatile uint32_t*)(SEG7_BASE + 0x08))
#define SEG7_RAW_HI    (*(volatile uint32_t*)(SEG7_BASE + 0x0C))
#define SEG7_MODE      (*(volatile uint32_t*)(SEG7_BASE + 0x10))
#define SEG7_EN        (*(volatile uint32_t*)(SEG7_BASE + 0x14))

#define SEG7_MODE_HEX  0
#define SEG7_MODE_RAW  1

/* Helper to write hex values directly */
static inline void seg7_write_hex(uint32_t hi, uint32_t lo) {
    SEG7_MODE = SEG7_MODE_HEX;
    SEG7_DISP_LO = lo;
    SEG7_DISP_HI = hi;
}

/* Helper to write raw 7-segment segments */
static inline void seg7_write_raw(uint32_t hi, uint32_t lo) {
    SEG7_MODE = SEG7_MODE_RAW;
    SEG7_RAW_LO = lo;
    SEG7_RAW_HI = hi;
}

/* Enable/disable specific digits (bitmask 0-255) */
static inline void seg7_set_enable(uint8_t mask) {
    SEG7_EN = mask;
}

#endif
