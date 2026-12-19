/**
 * @file nrv_dht11.h
 * @brief DHT11 temperature / humidity sensor driver (single-wire, open-drain emulation).
 *
 * The data line is driven low by setting the pin to OUTPUT with OUT=0 and released
 * by switching it back to INPUT (external 4.7k-10k pull-up required).
 *
 * @note The current DE2-115 top (rtl/fpga_top_pipeline.v) only wires GPIO IN[8]
 * from `sensor_in`; it has no bidirectional pin, so the start pulse never reaches
 * the sensor and nrv_dht11_read() returns ::NRV_DHT11_ERR_NO_RESPONSE. Route a
 * GPIO through an inout pad with gpio_oe to use a real sensor.
 */
#ifndef NRV_DHT11_H
#define NRV_DHT11_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/** Result codes. */
typedef enum {
    NRV_DHT11_OK = 0,
    NRV_DHT11_ERR_NO_RESPONSE = -1,  /**< sensor did not pull the line low */
    NRV_DHT11_ERR_TIMEOUT = -2,      /**< bit timing out of spec */
    NRV_DHT11_ERR_CHECKSUM = -3      /**< checksum mismatch */
} nrv_dht11_status_t;

/** One measurement. */
typedef struct {
    uint8_t humidity;       /**< %RH integer part */
    uint8_t humidity_dec;   /**< %RH decimal part (0 on DHT11) */
    int8_t  temperature;    /**< degrees C integer part */
    uint8_t temperature_dec;/**< decimal part */
} nrv_dht11_reading_t;

/** Configure @p pin as the sensor data line (released / input). */
void nrv_dht11_init(unsigned pin);
/** Perform one ~25 ms transaction. Sensor needs >= 1 s between reads. */
nrv_dht11_status_t nrv_dht11_read(nrv_dht11_reading_t *out);

#ifdef __cplusplus
}
#endif
#endif /* NRV_DHT11_H */
