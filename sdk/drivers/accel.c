/**
 * @file accel.c
 * @brief ADXL345 / MPU-6050 accelerometer driver (see nrv_accel.h).
 */
#include "nrv_accel.h"

/* ADXL345 registers */
#define ADXL_DEVID       0x00
#define ADXL_BW_RATE     0x2C
#define ADXL_POWER_CTL   0x2D
#define ADXL_DATA_FORMAT 0x31
#define ADXL_DATAX0      0x32
#define ADXL_FIFO_CTL    0x38
#define ADXL_FIFO_STATUS 0x39
/* MPU-6050 registers */
#define MPU_SMPLRT_DIV   0x19
#define MPU_CONFIG       0x1A
#define MPU_ACCEL_CONFIG 0x1C
#define MPU_ACCEL_XOUT_H 0x3B
#define MPU_PWR_MGMT_1   0x6B
#define MPU_WHO_AM_I     0x75

static int range_code(int g)
{
    return g >= 16 ? 3 : g >= 8 ? 2 : g >= 4 ? 1 : 0;
}

int nrv_accel_init(nrv_accel_t *a, nrv_i2c_t *bus, nrv_accel_type_t type, uint8_t addr,
                   int rate, int range_g)
{
    a->bus = bus;
    a->type = type;
    a->addr = addr;
    uint8_t id = 0;
    int r;
    if (type == NRV_ACCEL_ADXL345) {
        if ((r = nrv_i2c_read_reg(bus, addr, ADXL_DEVID, &id, 1)) != 0) return r;
        if (id != 0xE5) return -10;
        if ((r = nrv_i2c_write_reg8(bus, addr, ADXL_POWER_CTL, 0x00)) != 0) return r;  /* standby */
        if ((r = nrv_i2c_write_reg8(bus, addr, ADXL_BW_RATE, (uint8_t)(rate & 0x0F))) != 0) return r;
        /* FULL_RES (3.9 mg/LSB at every range), right-justified, range */
        if ((r = nrv_i2c_write_reg8(bus, addr, ADXL_DATA_FORMAT, (uint8_t)(0x08 | range_code(range_g)))) != 0) return r;
        if ((r = nrv_i2c_write_reg8(bus, addr, ADXL_FIFO_CTL, 0x80 | 16)) != 0) return r;  /* stream, wm 16 */
        return nrv_i2c_write_reg8(bus, addr, ADXL_POWER_CTL, 0x08);                       /* measure */
    }
    if ((r = nrv_i2c_read_reg(bus, addr, MPU_WHO_AM_I, &id, 1)) != 0) return r;
    if (id != 0x68) return -10;
    if ((r = nrv_i2c_write_reg8(bus, addr, MPU_PWR_MGMT_1, 0x01)) != 0) return r;   /* wake, PLL x-gyro */
    if ((r = nrv_i2c_write_reg8(bus, addr, MPU_CONFIG, 0x01)) != 0) return r;       /* DLPF 184 Hz, 1 kHz */
    if ((r = nrv_i2c_write_reg8(bus, addr, MPU_SMPLRT_DIV, (uint8_t)rate)) != 0) return r;
    return nrv_i2c_write_reg8(bus, addr, MPU_ACCEL_CONFIG, (uint8_t)(range_code(range_g) << 3));
}

int nrv_accel_read(nrv_accel_t *a, int16_t xyz[3])
{
    uint8_t b[6];
    int r;
    if (a->type == NRV_ACCEL_ADXL345) {
        if ((r = nrv_i2c_read_reg(a->bus, a->addr, ADXL_DATAX0, b, 6)) != 0) return r;
        for (int i = 0; i < 3; i++) xyz[i] = (int16_t)(b[2 * i] | (b[2 * i + 1] << 8));   /* little endian */
    } else {
        if ((r = nrv_i2c_read_reg(a->bus, a->addr, MPU_ACCEL_XOUT_H, b, 6)) != 0) return r;
        for (int i = 0; i < 3; i++) xyz[i] = (int16_t)((b[2 * i] << 8) | b[2 * i + 1]);   /* big endian */
    }
    return 0;
}

int nrv_accel_read_x(nrv_accel_t *a, int16_t *x)
{
    uint8_t b[2];
    int r;
    if (a->type == NRV_ACCEL_ADXL345) {
        if ((r = nrv_i2c_read_reg(a->bus, a->addr, ADXL_DATAX0, b, 2)) != 0) return r;
        *x = (int16_t)(b[0] | (b[1] << 8));
    } else {
        if ((r = nrv_i2c_read_reg(a->bus, a->addr, MPU_ACCEL_XOUT_H, b, 2)) != 0) return r;
        *x = (int16_t)((b[0] << 8) | b[1]);
    }
    return 0;
}

int nrv_accel_fifo_entries(nrv_accel_t *a)
{
    if (a->type != NRV_ACCEL_ADXL345)
        return -1;
    uint8_t s = 0;
    if (nrv_i2c_read_reg(a->bus, a->addr, ADXL_FIFO_STATUS, &s, 1))
        return -1;
    return s & 0x3F;
}
