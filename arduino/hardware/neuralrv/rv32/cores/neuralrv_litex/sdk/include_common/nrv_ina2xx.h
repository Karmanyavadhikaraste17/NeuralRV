/**
 * @file nrv_ina2xx.h
 * @brief TI INA226 / INA219 current-shunt and power monitors over (soft) I2C.
 *
 * Used to measure the energy per inference on the board (docs/ENERGY_METHOD.md,
 * level 2). The device sits in series with the supply of the board or of an
 * external target; sdk/examples/power_monitor streams samples to the host,
 * tools/energy/ina226_logger.py turns them into uJ per inference.
 *
 * Calibration (datasheets SBOS547 / SBOS448):
 *   INA226: CAL = 0.00512 / (I_lsb * R_shunt), shunt 2.5 uV/LSB, bus 1.25 mV/LSB,
 *           power LSB = 25 * I_lsb
 *   INA219: CAL = 0.04096 / (I_lsb * R_shunt), shunt 10 uV/LSB, bus 4 mV/LSB (bits 15:3),
 *           power LSB = 20 * I_lsb
 * The driver picks I_lsb = max_current / 2^15 (rounded up to a whole uA).
 */
#ifndef NRV_INA2XX_H
#define NRV_INA2XX_H

#include <stdint.h>
#include "nrv_i2c.h"

#ifdef __cplusplus
extern "C" {
#endif

#define NRV_INA_ADDR_DEFAULT 0x40   /**< A1 = A0 = GND */

typedef enum { NRV_INA226 = 226, NRV_INA219 = 219 } nrv_ina_type_t;

typedef struct {
    nrv_i2c_t     *bus;
    uint8_t        addr;
    nrv_ina_type_t type;
    uint32_t       shunt_mohm;     /**< shunt resistor in milliohm */
    uint32_t       i_lsb_ua;       /**< current LSB in uA */
} nrv_ina_t;

/** One measurement. */
typedef struct {
    int32_t  bus_mv;         /**< bus voltage, mV */
    int32_t  shunt_uv;       /**< shunt voltage, uV (signed) */
    int32_t  current_ua;     /**< shunt_uv * 1000 / R_shunt (same conversion as bus_mv) */
    uint32_t power_uw;       /**< current_ua * bus_mv / 1000 */
    int32_t  current_reg_ua; /**< CURRENT register (nrv_ina_read only; may belong to a newer conversion) */
    uint32_t power_reg_uw;   /**< POWER register (nrv_ina_read only) */
} nrv_ina_sample_t;

/** Probe + reset + calibrate. Returns 0, or a negative I2C error / -10 (wrong ID). */
int nrv_ina_init(nrv_ina_t *d, nrv_i2c_t *bus, uint8_t addr, nrv_ina_type_t type,
                 uint32_t shunt_mohm, uint32_t max_current_ma);

/** INA226 only: averaging (0..7 -> 1,4,16,64,128,256,512,1024 samples), conversion
 *  time codes (0..7 -> 140 us .. 8.244 ms) for bus / shunt, mode 7 = continuous. */
int nrv_ina226_config(nrv_ina_t *d, int avg, int vbus_ct, int vsh_ct, int mode);
/** INA226: 1 when a new conversion is ready (Mask/Enable.CVRF, cleared by the read). */
int nrv_ina226_ready(nrv_ina_t *d);

/** Read SHUNT then BUS (2 register reads) and derive current and power from them.
 *  This keeps all four values from (nearly always) the same conversion; it is the
 *  call to use for streaming. current_reg_ua / power_reg_uw are set to 0. */
int nrv_ina_read_fast(nrv_ina_t *d, nrv_ina_sample_t *s);
/** nrv_ina_read_fast() + the device's CURRENT and POWER registers (4 reads). */
int nrv_ina_read(nrv_ina_t *d, nrv_ina_sample_t *s);

#ifdef __cplusplus
}
#endif
#endif /* NRV_INA2XX_H */
