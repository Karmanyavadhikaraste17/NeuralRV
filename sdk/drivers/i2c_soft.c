/**
 * @file i2c_soft.c
 * @brief Bit-banged open-drain I2C master (see nrv_i2c.h).
 */
#include "nrv_config.h"
#include "nrv_i2c.h"
#include "nrv_timer.h"
#include "neuralrv_regs.h"

#define GPIO_DIR_B(p) (*(volatile uint8_t *)(NRV_GPIO_BASE + 0x0u + ((p) >> 3)))
#define GPIO_OUT_B(p) (*(volatile uint8_t *)(NRV_GPIO_BASE + 0x4u + ((p) >> 3)))
#define GPIO_IN_W     (*(volatile uint32_t *)(NRV_GPIO_BASE + 0x8u))

#define STRETCH_LIMIT 20000u   /* loop iterations (~1 ms @ 25 MHz) */

static inline void line_low(int p)  { GPIO_DIR_B(p) = (uint8_t)(GPIO_DIR_B(p) | (1u << (p & 7))); }
static inline void line_rel(int p)  { GPIO_DIR_B(p) = (uint8_t)(GPIO_DIR_B(p) & ~(1u << (p & 7))); }
static inline int  line_get(int p)  { return (int)((GPIO_IN_W >> p) & 1u); }

static inline void hdelay(const nrv_i2c_t *b)
{
    if (b->half_cycles)
        nrv_delay_cycles(b->half_cycles);
}

/* Release SCL and wait until it is really high (clock stretching). */
static int scl_high(const nrv_i2c_t *b)
{
    line_rel(b->scl);
    for (uint32_t i = 0; !line_get(b->scl); i++)
        if (i > STRETCH_LIMIT)
            return NRV_I2C_ETIMEOUT;
    return 0;
}

static int start(const nrv_i2c_t *b)
{
    line_rel(b->sda);
    if (scl_high(b))
        return NRV_I2C_ETIMEOUT;
    hdelay(b);
    if (!line_get(b->sda))
        return NRV_I2C_EBUS;
    line_low(b->sda);          /* SDA falls while SCL high = START (also repeated START) */
    hdelay(b);
    line_low(b->scl);
    hdelay(b);
    return 0;
}

static void stop(const nrv_i2c_t *b)
{
    line_low(b->sda);
    hdelay(b);
    scl_high(b);
    hdelay(b);
    line_rel(b->sda);          /* SDA rises while SCL high = STOP */
    hdelay(b);
}

static int write_byte(const nrv_i2c_t *b, uint8_t v)
{
    for (int i = 7; i >= 0; i--) {
        if ((v >> i) & 1) line_rel(b->sda); else line_low(b->sda);
        hdelay(b);
        if (scl_high(b))
            return NRV_I2C_ETIMEOUT;
        hdelay(b);
        line_low(b->scl);
    }
    line_rel(b->sda);          /* ACK slot: slave pulls SDA low */
    hdelay(b);
    if (scl_high(b))
        return NRV_I2C_ETIMEOUT;
    hdelay(b);
    int nack = line_get(b->sda);
    line_low(b->scl);
    return nack ? NRV_I2C_ENACK : 0;
}

static int read_byte(const nrv_i2c_t *b, int ack, uint8_t *out)
{
    uint8_t v = 0;
    line_rel(b->sda);
    for (int i = 0; i < 8; i++) {
        hdelay(b);
        if (scl_high(b))
            return NRV_I2C_ETIMEOUT;
        hdelay(b);
        v = (uint8_t)((v << 1) | line_get(b->sda));
        line_low(b->scl);
    }
    if (ack) line_low(b->sda); else line_rel(b->sda);
    hdelay(b);
    if (scl_high(b))
        return NRV_I2C_ETIMEOUT;
    hdelay(b);
    line_low(b->scl);
    line_rel(b->sda);
    *out = v;
    return 0;
}

int nrv_i2c_init(nrv_i2c_t *b, int scl, int sda, uint32_t hz)
{
    b->scl = (uint8_t)scl;
    b->sda = (uint8_t)sda;
    /* Each half period already costs ~2 GPIO accesses (~30 cycles); subtract them. */
    uint32_t half = hz ? (uint32_t)(NRV_CLK_HZ / (2u * hz)) : 0u;
    b->half_cycles = half > 30u ? half - 30u : 0u;
    /* open-drain: OUT bits stay 0, lines released */
    GPIO_OUT_B(scl) = (uint8_t)(GPIO_OUT_B(scl) & ~(1u << (scl & 7)));
    GPIO_OUT_B(sda) = (uint8_t)(GPIO_OUT_B(sda) & ~(1u << (sda & 7)));
    line_rel(sda);
    line_rel(scl);
    hdelay(b);
    /* bus recovery: clock out a slave that is stuck mid-byte, then STOP */
    for (int i = 0; i < 9 && !line_get(sda); i++) {
        line_low(scl); hdelay(b);
        line_rel(scl); hdelay(b);
    }
    stop(b);
    return line_get(sda) && line_get(scl) ? NRV_I2C_OK : NRV_I2C_EBUS;
}

int nrv_i2c_write(nrv_i2c_t *b, uint8_t addr7, const uint8_t *d, size_t n, int do_stop)
{
    int r = start(b);
    if (r) { stop(b); return r; }
    r = write_byte(b, (uint8_t)(addr7 << 1));
    for (size_t i = 0; !r && i < n; i++)
        r = write_byte(b, d[i]);
    if (r || do_stop)
        stop(b);
    return r;
}

int nrv_i2c_read(nrv_i2c_t *b, uint8_t addr7, uint8_t *d, size_t n)
{
    int r = start(b);
    if (r) { stop(b); return r; }
    r = write_byte(b, (uint8_t)((addr7 << 1) | 1u));
    for (size_t i = 0; !r && i < n; i++)
        r = read_byte(b, i + 1 < n, &d[i]);   /* NACK the last byte */
    stop(b);
    return r;
}

int nrv_i2c_probe(nrv_i2c_t *b, uint8_t addr7)
{
    return nrv_i2c_write(b, addr7, 0, 0, 1) == 0;
}

int nrv_i2c_write_reg(nrv_i2c_t *b, uint8_t addr7, uint8_t reg, const uint8_t *d, size_t n)
{
    int r = start(b);
    if (r) { stop(b); return r; }
    r = write_byte(b, (uint8_t)(addr7 << 1));
    if (!r) r = write_byte(b, reg);
    for (size_t i = 0; !r && i < n; i++)
        r = write_byte(b, d[i]);
    stop(b);
    return r;
}

int nrv_i2c_read_reg(nrv_i2c_t *b, uint8_t addr7, uint8_t reg, uint8_t *d, size_t n)
{
    int r = nrv_i2c_write(b, addr7, &reg, 1, 0);   /* no STOP: repeated START follows */
    if (r)
        return r;
    return nrv_i2c_read(b, addr7, d, n);
}

int nrv_i2c_write_reg8(nrv_i2c_t *b, uint8_t addr7, uint8_t reg, uint8_t v)
{
    return nrv_i2c_write_reg(b, addr7, reg, &v, 1);
}

int nrv_i2c_write_reg16be(nrv_i2c_t *b, uint8_t addr7, uint8_t reg, uint16_t v)
{
    uint8_t d[2] = { (uint8_t)(v >> 8), (uint8_t)v };
    return nrv_i2c_write_reg(b, addr7, reg, d, 2);
}

int nrv_i2c_read_reg16be(nrv_i2c_t *b, uint8_t addr7, uint8_t reg, uint16_t *v)
{
    uint8_t d[2];
    int r = nrv_i2c_read_reg(b, addr7, reg, d, 2);
    if (!r)
        *v = (uint16_t)((d[0] << 8) | d[1]);
    return r;
}
