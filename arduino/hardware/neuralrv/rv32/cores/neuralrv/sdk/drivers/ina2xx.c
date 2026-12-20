/**
 * @file ina2xx.c
 * @brief INA226 / INA219 driver (see nrv_ina2xx.h).
 */
#include "nrv_ina2xx.h"

#define REG_CONFIG   0x00
#define REG_SHUNT    0x01
#define REG_BUS      0x02
#define REG_POWER    0x03
#define REG_CURRENT  0x04
#define REG_CAL      0x05
#define REG_MASK     0x06   /* INA226 */
#define REG_MANUF    0xFE   /* INA226: 0x5449 "TI" */
#define REG_DIE      0xFF   /* INA226: 0x2260 */

int nrv_ina_init(nrv_ina_t *d, nrv_i2c_t *bus, uint8_t addr, nrv_ina_type_t type,
                 uint32_t shunt_mohm, uint32_t max_current_ma)
{
    d->bus = bus;
    d->addr = addr;
    d->type = type;
    d->shunt_mohm = shunt_mohm ? shunt_mohm : 1;
    uint32_t lsb = (max_current_ma * 1000u + 32767u) / 32768u;   /* uA, rounded up */
    d->i_lsb_ua = lsb ? lsb : 1;

    int r;
    uint16_t v;
    if (type == NRV_INA226) {
        if ((r = nrv_i2c_read_reg16be(bus, addr, REG_MANUF, &v)) != 0) return r;
        if (v != 0x5449) return -10;
        if ((r = nrv_i2c_write_reg16be(bus, addr, REG_CONFIG, 0x8000)) != 0) return r;  /* reset */
        /* AVG=1, 1.1 ms conversions, continuous shunt+bus (= reset value 0x4127) */
        if ((r = nrv_i2c_write_reg16be(bus, addr, REG_CONFIG, 0x4127)) != 0) return r;
        uint32_t cal = 5120000u / (d->i_lsb_ua * d->shunt_mohm);
        if (cal > 0x7FFF) cal = 0x7FFF;
        return nrv_i2c_write_reg16be(bus, addr, REG_CAL, (uint16_t)cal);
    }
    /* INA219: reset, 32 V range, +-320 mV PGA, 12-bit, continuous */
    if ((r = nrv_i2c_write_reg16be(bus, addr, REG_CONFIG, 0x8000)) != 0) return r;
    if ((r = nrv_i2c_write_reg16be(bus, addr, REG_CONFIG, 0x399F)) != 0) return r;
    uint32_t cal = 40960000u / (d->i_lsb_ua * d->shunt_mohm);
    if (cal > 0xFFFE) cal = 0xFFFE;
    return nrv_i2c_write_reg16be(bus, addr, REG_CAL, (uint16_t)(cal & 0xFFFE));
}

int nrv_ina226_config(nrv_ina_t *d, int avg, int vbus_ct, int vsh_ct, int mode)
{
    uint16_t cfg = (uint16_t)(0x4000u | ((avg & 7) << 9) | ((vbus_ct & 7) << 6) |
                              ((vsh_ct & 7) << 3) | (mode & 7));
    return nrv_i2c_write_reg16be(d->bus, d->addr, REG_CONFIG, cfg);
}

int nrv_ina226_ready(nrv_ina_t *d)
{
    uint16_t m = 0;
    if (nrv_i2c_read_reg16be(d->bus, d->addr, REG_MASK, &m))
        return 0;
    return (m >> 3) & 1;   /* CVRF */
}

int nrv_ina_read_fast(nrv_ina_t *d, nrv_ina_sample_t *s)
{
    uint16_t sh, bus;
    int r;
    if ((r = nrv_i2c_read_reg16be(d->bus, d->addr, REG_SHUNT, &sh)) != 0) return r;
    if ((r = nrv_i2c_read_reg16be(d->bus, d->addr, REG_BUS, &bus)) != 0) return r;
    if (d->type == NRV_INA226) {
        s->shunt_uv = ((int32_t)(int16_t)sh * 5) / 2;        /* 2.5 uV/LSB */
        s->bus_mv   = (int32_t)(((uint32_t)bus * 5u) / 4u);   /* 1.25 mV/LSB */
    } else {
        s->shunt_uv = (int32_t)(int16_t)sh * 10;              /* 10 uV/LSB */
        s->bus_mv   = (int32_t)((bus >> 3) * 4u);             /* 4 mV/LSB */
    }
    s->current_ua = (int32_t)(((int64_t)s->shunt_uv * 1000) / (int32_t)d->shunt_mohm);
    int64_t p = ((int64_t)s->current_ua * s->bus_mv) / 1000;
    s->power_uw = p > 0 ? (uint32_t)p : 0u;
    s->current_reg_ua = 0;
    s->power_reg_uw = 0;
    return 0;
}

int nrv_ina_read(nrv_ina_t *d, nrv_ina_sample_t *s)
{
    uint16_t pw, cur;
    int r;
    if ((r = nrv_ina_read_fast(d, s)) != 0) return r;
    if ((r = nrv_i2c_read_reg16be(d->bus, d->addr, REG_POWER, &pw)) != 0) return r;
    if ((r = nrv_i2c_read_reg16be(d->bus, d->addr, REG_CURRENT, &cur)) != 0) return r;
    s->power_reg_uw = (uint32_t)pw * (d->type == NRV_INA226 ? 25u : 20u) * d->i_lsb_ua;
    s->current_reg_ua = (int32_t)(int16_t)cur * (int32_t)d->i_lsb_ua;
    return 0;
}
