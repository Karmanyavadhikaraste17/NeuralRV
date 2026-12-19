/**
 * seg7_counter - decimal up-counter on HEX7..HEX0, hex view on key press of the
 * sensor pin, and the LEDs show the low 4 bits.
 * Simulation: make APP=examples/seg7_counter APP_CFLAGS=-DSTEP_MS=1 sim
 */
#include <stdio.h>
#include <neuralrv.h>

#ifndef STEP_MS
#define STEP_MS 100
#endif

int main(void)
{
    nrv_gpio_port_dir(0xFu);
    printf("seg7_counter: counting every %d ms\n", STEP_MS);
    nrv_seg7_hex(0xC0FFEE00u);          /* hex mode self-test pattern */
    nrv_delay_ms(STEP_MS);
    for (int32_t n = -3;; n++) {
        if (nrv_gpio_read(NRV_SENSOR_PIN))
            nrv_seg7_hex((uint32_t)n);
        else
            nrv_seg7_dec(n);
        nrv_gpio_port_write((uint32_t)n & 0xFu);
        if (n == 12)
            printf("count reached %ld\n", (long)n);
        nrv_delay_ms(STEP_MS);
    }
}
