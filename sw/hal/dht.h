/**
 * ============================================================================
 * @file dht.h
 * @brief DHT11 Single-Wire Temperature & Humidity Sensor Driver API
 *
 * @details
 * This driver module provides bare-metal software routines for interfacing
 * with a DHT11 digital humidity and temperature sensor connected to an SoC
 * GPIO pin using a precision single-wire bit-banging protocol.
 *
 * Single-Wire Protocol Overview:
 *   - The bus line is normally pulled High by an external pull-up resistor (4.7k - 10k).
 *   - Master MCU initiates communication by pulling the bus Low for >= 18 ms (Start Signal).
 *   - DHT11 responds with an 80 us Low pulse followed by an 80 us High pulse.
 *   - DHT11 then transmits 40 data bits (5 bytes):
 *       Byte 0: Relative Humidity Integer component (0-100%)
 *       Byte 1: Relative Humidity Decimal component (always 0 on DHT11)
 *       Byte 2: Temperature Integer component in degrees Celsius (0-50 C)
 *       Byte 3: Temperature Decimal component (always 0 on DHT11)
 *       Byte 4: 8-bit Checksum (sum of Bytes 0..3)
 *   - Bit pulse width encoding:
 *       Bit '0': 50 us Low + 26-28 us High
 *       Bit '1': 50 us Low + ~70 us High
 * ============================================================================
 */

#ifndef DHT_H
#define DHT_H

#include <stdint.h>
#include <stdbool.h>

/**
 * @brief Initialize the GPIO pin attached to the DHT11 sensor.
 *
 * Configures the GPIO pin as an open-collector/open-drain input line so the
 * external resistor pulls it high to idle state.
 */
void dht_init(void);

/**
 * @brief Perform a full 40-bit packet transaction with the DHT11 sensor.
 *
 * Transmits the host wakeup start pulse, captures response acknowledgment,
 * samples the 40 pulse-width modulated data bits with microsecond-calibrated
 * timeout checks, and validates the 8-bit checksum byte.
 *
 * @param[out] humidity_int Pointer to store relative humidity integer (percent).
 * @param[out] humidity_dec Pointer to store relative humidity decimal fraction.
 * @param[out] temp_int     Pointer to store temperature integer (Celsius).
 * @param[out] temp_dec     Pointer to store temperature decimal fraction.
 *
 * @return True if read succeeded and checksum verified; false on timeout or checksum mismatch.
 */
bool dht_read(uint8_t *humidity_int, uint8_t *humidity_dec, uint8_t *temp_int, uint8_t *temp_dec);

#endif /* DHT_H */

