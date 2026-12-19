/**
 * timer_interrupt - periodic mtime interrupt drives an LED and a tick counter
 * while main() keeps doing (checked) work, demonstrating nrv_timer_periodic().
 *
 * The main loop computes a running checksum two ways; a mismatch would reveal
 * the RTL "instruction re-executed after interrupt" bug documented in the README.
 * Simulation: make APP=examples/timer_interrupt APP_CFLAGS=-DPERIOD_US=500 sim
 */
#include <stdio.h>
#include <neuralrv.h>

#ifndef PERIOD_US
#define PERIOD_US 100000u      /* 10 Hz */
#endif
#ifndef REPORT_EVERY
#define REPORT_EVERY 10u
#endif

static volatile uint32_t g_ticks;

static void on_tick(void)
{
    g_ticks++;
    nrv_gpio_toggle(NRV_LED0);
}

int main(void)
{
    nrv_gpio_mode(NRV_LED0, NRV_GPIO_OUTPUT);
    printf("timer_interrupt: period %lu us\n", (unsigned long)PERIOD_US);
    nrv_timer_periodic(PERIOD_US, on_tick);

    uint32_t last = 0, errors = 0;
    static volatile uint32_t buf[16];
    uint32_t a = 0, b = 0;
    for (uint32_t i = 1;; i++) {
        /* loads, stores and multiplies: an interrupt that replays or skips an
         * instruction makes the two sums diverge */
        buf[i & 15u] = i * i;
        a += buf[i & 15u];
        b += i * i;
        if (a != b) {
            errors++;
            a = b;
        }
        uint32_t t = g_ticks;
        if (t != last && t % REPORT_EVERY == 0) {
            last = t;
            printf("tick %lu  millis=%lu  irqs=%lu  check=%s\n", (unsigned long)t,
                   (unsigned long)nrv_millis(), (unsigned long)nrv_irq_count,
                   errors ? "MISMATCH" : "ok");
            if (t >= 3u * REPORT_EVERY) {
                nrv_timer_periodic(0, 0);
                printf("done: %lu ticks, %lu check errors\n", (unsigned long)t, (unsigned long)errors);
                return errors ? 1 : 0;
            }
        }
    }
}
