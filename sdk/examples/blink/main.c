/**
 * blink - toggle the four green LEDs (LEDG0..3) as a binary counter.
 *
 * Build for hardware:  make APP=examples/blink
 * Fast simulation:     make APP=examples/blink APP_CFLAGS=-DBLINK_MS=1 sim
 */
#include <stdio.h>
#include <neuralrv.h>

#ifndef BLINK_MS
#define BLINK_MS 250
#endif

int main(void)
{
    for (int pin = NRV_LED0; pin <= NRV_LED3; pin++)
        nrv_gpio_mode((unsigned)pin, NRV_GPIO_OUTPUT);

    printf("blink: LEDG[3:0] counts every %d ms\n", BLINK_MS);
    nrv_gpio_toggle(NRV_LED0);                       /* pin API */
    nrv_delay_ms(BLINK_MS);
    for (uint32_t n = 0;; n++) {
        nrv_gpio_port_write(n & 0xFu);               /* port API */
        nrv_delay_ms(BLINK_MS);
    }
}
