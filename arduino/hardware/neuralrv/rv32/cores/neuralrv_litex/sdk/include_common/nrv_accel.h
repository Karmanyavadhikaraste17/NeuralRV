/**
 * @file nrv_accel.h
 * @brief 3-axis accelerometers over (soft) I2C: ADXL345 and MPU-6050.
 *
 * ADXL345 (Analog Devices): address 0x53 (ALT/SDO low) or 0x1D, DEVID 0xE5,
 *   full resolution 3.9 mg/LSB, ODR up to 3200 Hz, 32-entry FIFO.
 * MPU-6050 (InvenSense): address 0x68 (AD0 low) or 0x69, WHO_AM_I 0x68,
 *   +-2 g -> 16384 LSB/g, big-endian data.
 * Samples are returned as raw signed counts (x, y, z).
 */
#ifndef NRV_ACCEL_H
#define NRV_ACCEL_H

#include <stdint.h>
#include "nrv_i2c.h"

#ifdef __cplusplus
extern "C" {
#endif

#define NRV_ADXL345_ADDR  0x53
#define NRV_MPU6050_ADDR  0x68

typedef enum { NRV_ACCEL_ADXL345 = 345, NRV_ACCEL_MPU6050 = 6050 } nrv_accel_type_t;

typedef struct {
    nrv_i2c_t       *bus;
    uint8_t          addr;
    nrv_accel_type_t type;
} nrv_accel_t;

/** ADXL345 output data rate codes (BW_RATE.RATE). */
#define NRV_ADXL_ODR_100HZ   0x0A
#define NRV_ADXL_ODR_400HZ   0x0C
#define NRV_ADXL_ODR_800HZ   0x0D
#define NRV_ADXL_ODR_1600HZ  0x0E
#define NRV_ADXL_ODR_3200HZ  0x0F

/** Probe the ID register and start measuring.
 *  ADXL345: rate = NRV_ADXL_ODR_*, range_g 2/4/8/16 (full resolution).
 *  MPU-6050: rate = sample-rate divider (1 kHz / (1 + rate) with DLPF on), range_g 2/4/8/16.
 *  Returns 0, a negative I2C error, or -10 (wrong ID). */
int nrv_accel_init(nrv_accel_t *a, nrv_i2c_t *bus, nrv_accel_type_t type, uint8_t addr,
                   int rate, int range_g);
/** Read one x/y/z sample (raw counts). */
int nrv_accel_read(nrv_accel_t *a, int16_t xyz[3]);
/** Read only the x axis (2 bytes on the bus: cheapest call for 1-D vibration). */
int nrv_accel_read_x(nrv_accel_t *a, int16_t *x);
/** ADXL345: number of samples waiting in the FIFO (FIFO_STATUS.ENTRIES); MPU: -1. */
int nrv_accel_fifo_entries(nrv_accel_t *a);

#ifdef __cplusplus
}
#endif
#endif /* NRV_ACCEL_H */
