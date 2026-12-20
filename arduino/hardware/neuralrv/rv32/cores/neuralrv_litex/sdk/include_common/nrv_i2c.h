/**
 * @file nrv_i2c.h
 * @brief Software (bit-banged) I2C master on two GPIO pins.
 *
 * Open-drain emulation: the OUT bit of both pins is kept at 0; a line is
 * pulled LOW by switching its DIR bit to output and RELEASED (high through the
 * pull-up resistor) by switching DIR back to input. Inputs are read through
 * GPIO.IN (2-flop synchroniser). Byte stores (`sb`) are used on the DIR byte
 * that holds the pins, so pins in other bytes (LEDs, alarm output) are never
 * touched. Clock stretching by the slave is honoured (with a timeout).
 *
 * Board wiring (DE2-115): define NRV_BOARD_I2C in the Quartus project to bring
 * GPIO 16 (SCL) / 17 (SDA) out as open-drain pins on the GPIO header
 * (rtl/fpga_top_pipeline.v, pin list in docs/ENERGY_METHOD.md). Use 2.2-4.7 kOhm
 * pull-ups to 3.3 V (most INA226/ADXL345 breakout boards already have them).
 * Simulation: sdk/sim/tb_sdk.v connects INA226 and ADXL345 models to these pins.
 */
#ifndef NRV_I2C_H
#define NRV_I2C_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#ifndef NRV_I2C_SCL_PIN
#define NRV_I2C_SCL_PIN 16   /**< default SCL GPIO */
#endif
#ifndef NRV_I2C_SDA_PIN
#define NRV_I2C_SDA_PIN 17   /**< default SDA GPIO */
#endif

/** Error codes (negative). */
#define NRV_I2C_OK        0
#define NRV_I2C_ENACK    -1   /**< address or data byte not acknowledged */
#define NRV_I2C_EBUS     -2   /**< SDA stuck low / arbitration problem */
#define NRV_I2C_ETIMEOUT -3   /**< clock stretching timeout */

/** One bus instance. */
typedef struct {
    uint8_t  scl, sda;        /**< GPIO numbers */
    uint32_t half_cycles;     /**< half SCL period in CPU cycles (delay part only) */
} nrv_i2c_t;

/** Initialise a bus (pins released, bus recovery: 9 clocks + STOP). hz = SCL
 *  frequency target (the GPIO MMIO overhead makes the real rate a bit lower). */
int nrv_i2c_init(nrv_i2c_t *bus, int scl_pin, int sda_pin, uint32_t hz);

/** Raw transactions. stop=0 leaves the bus claimed (for a repeated START). */
int nrv_i2c_write(nrv_i2c_t *bus, uint8_t addr7, const uint8_t *data, size_t n, int stop);
int nrv_i2c_read(nrv_i2c_t *bus, uint8_t addr7, uint8_t *data, size_t n);
/** 1 if a device acknowledges addr7. */
int nrv_i2c_probe(nrv_i2c_t *bus, uint8_t addr7);

/** Register helpers: pointer byte, then data (write) / repeated START + read. */
int nrv_i2c_write_reg(nrv_i2c_t *bus, uint8_t addr7, uint8_t reg, const uint8_t *data, size_t n);
int nrv_i2c_read_reg(nrv_i2c_t *bus, uint8_t addr7, uint8_t reg, uint8_t *data, size_t n);
int nrv_i2c_write_reg8(nrv_i2c_t *bus, uint8_t addr7, uint8_t reg, uint8_t v);
/** 16-bit big-endian registers (INA219/INA226). */
int nrv_i2c_write_reg16be(nrv_i2c_t *bus, uint8_t addr7, uint8_t reg, uint16_t v);
int nrv_i2c_read_reg16be(nrv_i2c_t *bus, uint8_t addr7, uint8_t reg, uint16_t *v);

#ifdef __cplusplus
}
#endif
#endif /* NRV_I2C_H */
