/**
 * ============================================================================
 * @file timer.h
 * @brief RISC-V Real-Time Timer Hardware Abstraction Layer
 *
 * @details
 * This driver module provides software routines for reading the 64-bit real-time
 * cycle counter (`mtime`), busy-waiting for cycle-calibrated intervals, and
 * configuring the machine timer compare threshold (`mtimecmp`) for interrupt generation.
 *
 * Architectural Characteristics:
 *   - Operating Frequency: Increments once per clock cycle at 50 MHz (20 ns per tick).
 *   - Atomic Double-Read Pattern: Since the RV32I datapath is 32 bits wide, reading
 *     a 64-bit counter requires two consecutive bus reads. A race condition occurs
 *     if the lower 32 bits roll over (0xFFFF_FFFF -> 0x0000_0000) between the reads.
 *     The driver executes a loop checking `hi == hi2` to guarantee atomicity.
 *   - Glitch-Free MTIMECMP Programming: To prevent spurious timer interrupts during
 *     threshold updates, the upper word is temporarily set to 0xFFFF_FFFF, the lower
 *     word is updated, and then the true upper word is committed.
 * ============================================================================
 */

#ifndef TIMER_H
#define TIMER_H

#include "soc.h"

/**
 * @brief System Clock Frequency and Timing Constants
 */
#ifdef NRV_CLK_HZ
#define TIMER_CLOCK_HZ          ((unsigned long long)NRV_CLK_HZ)    ///< from the SDK build (-DNRV_CLK_HZ)
#else
#define TIMER_CLOCK_HZ          25000000ULL                         ///< fpga_top_pipeline CLK_HZ default (ALTPLL)
#endif
#define TIMER_CYCLES_PER_US     (TIMER_CLOCK_HZ / 1000000ULL)       ///< cycles per microsecond
#define TIMER_CYCLES_PER_MS     (TIMER_CLOCK_HZ / 1000ULL)          ///< cycles per millisecond

/**
 * @brief Atomically read the 64-bit real-time counter (MTIME).
 *
 * Employs the standard RISC-V double-read algorithm:
 *   1. Read TIMER_MTIME_HI.
 *   2. Read TIMER_MTIME_LO.
 *   3. Re-read TIMER_MTIME_HI.
 *   4. If high words do not match, a rollover occurred; repeat the sequence.
 *
 * @return Current 64-bit cycle count since reset.
 */
static inline uint64_t timer_get_mtime(void) {
    uint32_t hi, lo, hi2;
    do {
        hi  = TIMER_MTIME_HI;
        lo  = TIMER_MTIME_LO;
        hi2 = TIMER_MTIME_HI;
    } while (hi != hi2);   /* Retry if rollover occurred between reads */
    return (((uint64_t)hi) << 32) | lo;
}

/**
 * @brief Busy-wait delay loop for a specified number of clock cycles.
 *
 * Samples `timer_get_mtime()` until the elapsed count reaches target duration.
 *
 * @param cycles Number of clock cycles to delay (1 cycle = 20 ns at 50 MHz).
 */
static inline void timer_delay_cycles(uint32_t cycles) {
    uint64_t target = timer_get_mtime() + cycles;
    while (timer_get_mtime() < target) {
        /* Spin wait until hardware counter surpasses target */
    }
}

/**
 * @brief Busy-wait delay loop for a specified number of microseconds.
 *
 * @param us Duration in microseconds (us).
 */
static inline void timer_delay_us(uint32_t us) {
    timer_delay_cycles(us * (uint32_t)TIMER_CYCLES_PER_US);
}

/**
 * @brief Busy-wait delay loop for a specified number of milliseconds.
 *
 * @param ms Duration in milliseconds (ms).
 */
static inline void timer_delay_ms(uint32_t ms) {
    timer_delay_cycles(ms * (uint32_t)TIMER_CYCLES_PER_MS);
}

/**
 * @brief Configure the 64-bit timer compare register (MTIMECMP).
 *
 * A timer interrupt (mtip in mip CSR) is asserted whenever MTIME >= MTIMECMP.
 * To avoid transient interrupt assertion while updating the two 32-bit halves,
 * this function temporarily writes 0xFFFF_FFFF to the upper half first.
 *
 * @param when Absolute 64-bit cycle timestamp at which the interrupt should trigger.
 */
static inline void timer_set_compare(uint64_t when) {
    TIMER_MTIMECMP_HI = 0xFFFFFFFFUL;   /* Prevent spurious IRQ during lower word update */
    TIMER_MTIMECMP_LO = (uint32_t)when;
    TIMER_MTIMECMP_HI = (uint32_t)(when >> 32);
}

#endif /* TIMER_H */

