/* i2c.c (TARGET=litex) -- generated from sdk/drivers/i2c_soft.c with the line access
 * replaced by the LiteX i2c0 CSRs. Same nrv_i2c_* API and protocol code. */
/**
 * @file i2c_soft.c
 * @brief Bit-banged open-drain I2C master (see nrv_i2c.h).
 */
#include "nrv_config.h"
#include "nrv_i2c.h"
#include "nrv_timer.h"
#include "neuralrv_regs.h"   /* LiteX generated csr.h (i2c0_w/_r) */

/* TARGET=litex: the lines are the LiteX bit-bang I2C master i2c0 (open-drain pads in
 * gateware). Pin NRV_I2C_SCL_PIN selects SCL, any other pin number SDA. */
#define STRETCH_LIMIT 20000u   /* loop iterations */
static uint32_t s_w = 0x5;   /* scl released (b0=1), oe=0 (b1), sda released (b2=1) */
static inline void wr(void) { i2c0_w_write(s_w); }
static inline void line_low(int p)
{ if (p == NRV_I2C_SCL_PIN) s_w &= ~1u; else { s_w |= 2u; s_w &= ~4u; } wr(); }
static inline void line_rel(int p)
{ if (p == NRV_I2C_SCL_PIN) s_w |= 1u; else { s_w &= ~2u; s_w |= 4u; } wr(); }
static inline int  line_get(int p)
{ uint32_t r = i2c0_r_read(); return (int)((p == NRV_I2C_SCL_PIN) ? ((r >> 1) & 1u) : (r & 1u)); }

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
