/* timer.c (TARGET=litex) -- time base = VexRiscv mcycle (64-bit cycle counter, the same
 * "mtime counts CPU cycles" semantics as the own SoC); periodic / compare interrupts use the
 * LiteX timer0 (down-counter with reload) as NRV_IRQ_TIMER. */
#include <stdint.h>
#include "nrv_config.h"
#include "neuralrv_regs.h"
#include "nrv_timer.h"
#include "nrv_irq.h"

static nrv_timer_cb_t    s_cb;
static volatile uint32_t s_ticks;

uint64_t nrv_timer_now(void)
{
    uint32_t hi, lo, hi2;
    do {
        __asm__ volatile("csrr %0, mcycleh" : "=r"(hi));
        __asm__ volatile("csrr %0, mcycle"  : "=r"(lo));
        __asm__ volatile("csrr %0, mcycleh" : "=r"(hi2));
    } while (hi != hi2);
    return ((uint64_t)hi << 32) | lo;
}
uint32_t nrv_timer_now32(void) { uint32_t v; __asm__ volatile("csrr %0, mcycle" : "=r"(v)); return v; }

uint64_t nrv_us_to_ticks(uint64_t us) { return (us * (uint64_t)NRV_CLK_HZ) / 1000000ull; }
uint32_t nrv_millis(void) { return (uint32_t)(nrv_timer_now() / (NRV_CLK_HZ / 1000u)); }
uint32_t nrv_micros(void) { return (uint32_t)((nrv_timer_now() * 1000000ull) / NRV_CLK_HZ); }

void nrv_delay_cycles(uint32_t cycles)
{
    uint32_t start = nrv_timer_now32();
    while ((uint32_t)(nrv_timer_now32() - start) < cycles) { }
}
void nrv_delay_us(uint32_t us)
{
    uint64_t end = nrv_timer_now() + nrv_us_to_ticks(us);
    while (nrv_timer_now() < end) { }
}
/* one deadline for the whole delay (no per-ms 64-bit division: exact even at the 1 MHz sim clock) */
void nrv_delay_ms(uint32_t ms)
{
    uint64_t end = nrv_timer_now() + (uint64_t)ms * (NRV_CLK_HZ / 1000u);
    while (nrv_timer_now() < end) { }
}

static void timer0_arm(uint32_t load, uint32_t reload)
{
    timer0_en_write(0);
    timer0_load_write(load);
    timer0_reload_write(reload);
    timer0_ev_pending_write(1);
    timer0_ev_enable_write(1);
    timer0_en_write(1);
}

/* one-shot compare: NRV_IRQ_TIMER fires at 'when' (UINT64_MAX = off) */
void nrv_timer_set_compare(uint64_t when)
{
    if (when == UINT64_MAX) { timer0_en_write(0); timer0_ev_enable_write(0); return; }
    uint64_t now = nrv_timer_now();
    uint64_t d = when > now ? when - now : 1;
    timer0_arm(d > 0xFFFFFFFFull ? 0xFFFFFFFFu : (uint32_t)d, 0);
}

static void timer_isr(void)
{
    s_ticks++;
    if (s_cb) s_cb();
}

void nrv_timer_periodic(uint32_t period_us, nrv_timer_cb_t cb)
{
    nrv_irq_disable(NRV_IRQ_TIMER);
    if (cb == 0 || period_us == 0) {
        s_cb = 0;
        timer0_en_write(0);
        timer0_ev_enable_write(0);
        return;
    }
    s_cb = cb;
    uint32_t t = (uint32_t)nrv_us_to_ticks(period_us);
    if (t == 0) t = 1;
    nrv_irq_attach(NRV_IRQ_TIMER, timer_isr);
    timer0_arm(t, t);
    nrv_irq_enable(NRV_IRQ_TIMER);
    nrv_irq_global_enable();
}
uint32_t nrv_timer_ticks(void) { return s_ticks; }
