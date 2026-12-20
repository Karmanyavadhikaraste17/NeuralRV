/**
 * @file nrv_spi_soft.h
 * @brief Bit-banged SPI master (mode 0, MSB first) on four GPIO pins.
 *
 * Optional companion of nrv_i2c.h, e.g. for an ADXL345 wired in 4-wire SPI mode
 * (CPOL=1/CPHA=1 there: use mode 3) or an SD card. Pins are push-pull outputs
 * (SCK, MOSI, CS) and one input (MISO). Throughput is MMIO-bound (~1 Mbit/s at 25 MHz).
 * Verified in simulation only with a MOSI->MISO loopback (sdk/examples/sensors_selftest).
 */
#ifndef NRV_SPI_SOFT_H
#define NRV_SPI_SOFT_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    uint8_t sck, mosi, miso, cs;
    uint8_t mode;              /**< 0 or 3 (CPOL = CPHA) */
    uint32_t half_cycles;      /**< extra delay per half clock, CPU cycles */
} nrv_spi_t;

/** Configure the pins (CS high, SCK idle level) - hz = target SCK rate (0 = as fast as possible). */
void nrv_spi_init(nrv_spi_t *s, int sck, int mosi, int miso, int cs, int mode, uint32_t hz);
/** Full-duplex transfer of n bytes (tx or rx may be NULL); CS is asserted around it. */
void nrv_spi_transfer(nrv_spi_t *s, const uint8_t *tx, uint8_t *rx, size_t n);

#ifdef __cplusplus
}
#endif
#endif /* NRV_SPI_SOFT_H */
