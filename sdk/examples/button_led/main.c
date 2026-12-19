/**
 * button_led - mirror a digital input onto an LED (Arduino "Button" sketch).
 *
 * Input: NRV_SENSOR_PIN (GPIO IN[8] = sensor_in on the DE2-115 top). LEDG0 follows
 * the input, LEDG1 toggles on every rising edge (software-debounced).
 * Simulation: make APP=examples/button_led sim  (plus +gpio_in=100 to drive pin 8)
 */
#include <stdio.h>
#include <neuralrv.h>

#define DEBOUNCE_MS 20

int main(void)
{
    nrv_gpio_mode(NRV_LED0, NRV_GPIO_OUTPUT);
    nrv_gpio_mode(NRV_LED1, NRV_GPIO_OUTPUT);
    nrv_gpio_mode(NRV_SENSOR_PIN, NRV_GPIO_INPUT);
    printf("button_led: watching GPIO%d\n", NRV_SENSOR_PIN);

    int stable = nrv_gpio_read(NRV_SENSOR_PIN);
    uint32_t presses = 0;
    uint32_t changed_at = nrv_millis();
    nrv_gpio_write(NRV_LED0, stable);
    for (;;) {
        int now = nrv_gpio_read(NRV_SENSOR_PIN);
        if (now != stable && (nrv_millis() - changed_at) >= DEBOUNCE_MS) {
            stable = now;
            changed_at = nrv_millis();
            nrv_gpio_write(NRV_LED0, stable);
            if (stable) {
                presses++;
                nrv_gpio_toggle(NRV_LED1);
                printf("press #%lu\n", (unsigned long)presses);
            }
        }
    }
}
