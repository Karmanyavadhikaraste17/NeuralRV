/**
 * @file timer.c
 * @brief mtime / mtimecmp driver (see nrv_timer.h).
 */
#include "nrv_config.h"
#include "nrv_timer.h"
#include "nrv_irq.h"
#include "neuralrv_regs.h"

static nrv_timer_cb_t    s_cb;
static uint64_t          s_period;
static uint64_t          s_next;
static volatile uint32_t s_ticks;

uint64_t nrv_timer_now(void)
{
    uint32_t hi, lo, hi2;
    do {
        hi  = NRV_TIMER_MTIME_HI;
        lo  = NRV_TIMER_MTIME_LO;
        hi2 = NRV_TIMER_MTIME_HI;
    } while (hi != hi2);
    return ((uint64_t)hi << 32) | lo;
}

uint32_t nrv_timer_now32(void)
{
    return NRV_TIMER_MTIME_LO;
}

void nrv_timer_set_compare(uint64_t when)
{
    NRV_TIMER_MTIMECMP_HI = 0xFFFFFFFFu;            /* no spurious match while updating */
    NRV_TIMER_MTIMECMP_LO = (uint32_t)when;
    NRV_TIMER_MTIMECMP_HI = (uint32_t)(when >> 32);
}

uint64_t nrv_us_to_ticks(uint64_t us)
{
    return (us * (uint64_t)NRV_CLK_HZ) / 1000000ull;
}

uint32_t nrv_millis(void)
{
    return (uint32_t)(nrv_timer_now() / (NRV_CLK_HZ / 1000u));
}

uint32_t nrv_micros(void)
{
#if (NRV_CLK_HZ % 1000000u) == 0
    return (uint32_t)(nrv_timer_now() / (NRV_CLK_HZ / 1000000u));
#else
    return (uint32_t)((nrv_timer_now() * 1000000ull) / NRV_CLK_HZ);
#endif
}

void nrv_delay_cycles(uint32_t cycles)
{
    uint32_t start = NRV_TIMER_MTIME_LO;
    while ((uint32_t)(NRV_TIMER_MTIME_LO - start) < cycles) {
    }
}

void nrv_delay_us(uint32_t us)
{
    uint64_t end = nrv_timer_now() + nrv_us_to_ticks(us);
    while (nrv_timer_now() < end) {
    }
}

void nrv_delay_ms(uint32_t ms)
{
    while (ms--)
        nrv_delay_us(1000u);
}

static void timer_isr(void)
{
    s_ticks++;
    s_next += s_period;
    uint64_t now = nrv_timer_now();
    if (s_next <= now)                      /* we fell behind: skip missed periods */
        s_next = now + s_period;
    nrv_timer_set_compare(s_next);          /* also de-asserts the level IRQ */
    if (s_cb)
        s_cb();
}

void nrv_timer_periodic(uint32_t period_us, nrv_timer_cb_t cb)
{
    nrv_irq_disable(NRV_IRQ_TIMER);
    if (cb == 0 || period_us == 0) {
        s_cb = 0;
        nrv_timer_set_compare(UINT64_MAX);
        return;
    }
    s_cb = cb;
    s_ticks = 0;
    s_period = nrv_us_to_ticks(period_us);
    if (s_period == 0)
        s_period = 1;
    s_next = nrv_timer_now() + s_period;
    nrv_timer_set_compare(s_next);
    nrv_irq_attach(NRV_IRQ_TIMER, timer_isr);
    nrv_irq_enable(NRV_IRQ_TIMER);
    nrv_irq_global_enable();
}

uint32_t nrv_timer_ticks(void)
{
    return s_ticks;
}
