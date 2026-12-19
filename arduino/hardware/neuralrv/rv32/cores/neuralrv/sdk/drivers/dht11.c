/**
 * @file dht11.c
 * @brief DHT11 driver (see nrv_dht11.h). Bit timing measured with mtime.
 */
#include "nrv_dht11.h"
#include "nrv_gpio.h"
#include "nrv_timer.h"
#include "nrv_irq.h"

static unsigned s_pin = 8;

void nrv_dht11_init(unsigned pin)
{
    s_pin = pin;
    nrv_gpio_write(pin, 0);            /* when driven, always drive low */
    nrv_gpio_mode(pin, NRV_GPIO_INPUT);
}

static int wait_level(int level, uint32_t max_us, uint32_t *elapsed_ticks)
{
    uint32_t limit = (uint32_t)nrv_us_to_ticks(max_us);
    uint32_t t0 = nrv_timer_now32();
    while (nrv_gpio_read(s_pin) != level) {
        if ((uint32_t)(nrv_timer_now32() - t0) > limit)
            return 0;
    }
    if (elapsed_ticks)
        *elapsed_ticks = nrv_timer_now32() - t0;
    return 1;
}

nrv_dht11_status_t nrv_dht11_read(nrv_dht11_reading_t *out)
{
    uint8_t d[5] = {0, 0, 0, 0, 0};
    const uint32_t thr = (uint32_t)nrv_us_to_ticks(40);

    nrv_gpio_mode(s_pin, NRV_GPIO_OUTPUT);          /* start: >= 18 ms low */
    nrv_delay_ms(20);
    nrv_gpio_mode(s_pin, NRV_GPIO_INPUT);           /* release, pull-up -> high */

    uint32_t irq = nrv_irq_save();                  /* bit timing is tight */
    nrv_dht11_status_t st = NRV_DHT11_OK;
    if (!wait_level(0, 100, 0) || !wait_level(1, 100, 0) || !wait_level(0, 100, 0)) {
        st = NRV_DHT11_ERR_NO_RESPONSE;
    } else {
        for (int i = 0; i < 40 && st == NRV_DHT11_OK; i++) {
            uint32_t high;
            if (!wait_level(1, 80, 0) || !wait_level(0, 100, &high))
                st = NRV_DHT11_ERR_TIMEOUT;
            else if (high > thr)
                d[i >> 3] |= (uint8_t)(0x80u >> (i & 7));
        }
    }
    nrv_irq_restore(irq);
    if (st != NRV_DHT11_OK)
        return st;
    if ((uint8_t)(d[0] + d[1] + d[2] + d[3]) != d[4])
        return NRV_DHT11_ERR_CHECKSUM;
    if (out) {
        out->humidity = d[0];
        out->humidity_dec = d[1];
        out->temperature = (int8_t)d[2];
        out->temperature_dec = d[3];
    }
    return NRV_DHT11_OK;
}
