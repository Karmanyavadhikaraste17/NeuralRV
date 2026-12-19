/**
 * @file nrv_timer.h
 * @brief 64-bit mtime based time keeping, delays and periodic interrupts.
 *
 * mtime increments once per system clock (NRV_CLK_HZ), see rtl/timer.v.
 */
#ifndef NRV_TIMER_H
#define NRV_TIMER_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/** Periodic timer callback (runs in interrupt context). */
typedef void (*nrv_timer_cb_t)(void);

/** Read the 64-bit mtime counter (tear-free hi/lo/hi sequence). */
uint64_t nrv_timer_now(void);
/** Low 32 bits of mtime (cheap, wraps every 2^32 / NRV_CLK_HZ s = 343 s @ 12.5 MHz). */
uint32_t nrv_timer_now32(void);
/** Program mtimecmp (glitch-free 64-bit update). */
void nrv_timer_set_compare(uint64_t when);
/** Milliseconds since reset. */
uint32_t nrv_millis(void);
/** Microseconds since reset (wraps after ~71 min like Arduino). */
uint32_t nrv_micros(void);
/** Busy-wait @p cycles system clocks. */
void nrv_delay_cycles(uint32_t cycles);
/** Busy-wait @p us microseconds. */
void nrv_delay_us(uint32_t us);
/** Busy-wait @p ms milliseconds. */
void nrv_delay_ms(uint32_t ms);
/** Convert microseconds to timer ticks. */
uint64_t nrv_us_to_ticks(uint64_t us);
/**
 * Call @p cb every @p period_us microseconds from the timer interrupt.
 * Enables MTIE and global interrupts. Pass cb = NULL to stop.
 */
void nrv_timer_periodic(uint32_t period_us, nrv_timer_cb_t cb);
/** Number of periodic ticks delivered since nrv_timer_periodic(). */
uint32_t nrv_timer_ticks(void);

#ifdef __cplusplus
}
#endif
#endif /* NRV_TIMER_H */
