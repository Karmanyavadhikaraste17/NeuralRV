/* ===================================================================
 * timer.h — RISC-V Timer Driver API
 * =================================================================== */
#ifndef TIMER_H
#define TIMER_H

#include "soc.h"

/* Read 64-bit mtime counter (atomic double-read pattern) */
static inline uint64_t timer_get_mtime(void) {
    uint32_t hi, lo, hi2;
    do {
        hi  = TIMER_MTIME_HI;
        lo  = TIMER_MTIME_LO;
        hi2 = TIMER_MTIME_HI;
    } while (hi != hi2);   /* Retry if rollover occurred between reads */
    return ((uint64_t)hi << 32) | lo;
}

/* Busy-wait for approximately `cycles` clock ticks */
static inline void timer_delay_cycles(uint32_t cycles) {
    uint64_t target = timer_get_mtime() + cycles;
    while (timer_get_mtime() < target)
        ;
}

/* Set timer compare value (for interrupt generation) */
static inline void timer_set_compare(uint64_t when) {
    TIMER_MTIMECMP_HI = 0xFFFFFFFF;   /* Prevent spurious IRQ during update */
    TIMER_MTIMECMP_LO = (uint32_t)when;
    TIMER_MTIMECMP_HI = (uint32_t)(when >> 32);
}

#endif /* TIMER_H */
