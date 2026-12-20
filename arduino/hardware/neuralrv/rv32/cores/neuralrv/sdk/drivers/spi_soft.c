/**
 * @file spi_soft.c
 * @brief Bit-banged SPI master (see nrv_spi_soft.h).
 */
#include "nrv_config.h"
#include "nrv_spi_soft.h"
#include "nrv_timer.h"
#include "neuralrv_regs.h"

#define OUT_B(p) (*(volatile uint8_t *)(NRV_GPIO_BASE + 0x4u + ((p) >> 3)))
#define DIR_B(p) (*(volatile uint8_t *)(NRV_GPIO_BASE + 0x0u + ((p) >> 3)))

static inline void pin_set(int p, int v)
{
    uint8_t m = (uint8_t)(1u << (p & 7));
    OUT_B(p) = v ? (uint8_t)(OUT_B(p) | m) : (uint8_t)(OUT_B(p) & ~m);
}
static inline int pin_get(int p) { return (int)((NRV_GPIO_IN >> p) & 1u); }

static inline void hdelay(const nrv_spi_t *s)
{
    if (s->half_cycles)
        nrv_delay_cycles(s->half_cycles);
}

void nrv_spi_init(nrv_spi_t *s, int sck, int mosi, int miso, int cs, int mode, uint32_t hz)
{
    s->sck = (uint8_t)sck; s->mosi = (uint8_t)mosi; s->miso = (uint8_t)miso; s->cs = (uint8_t)cs;
    s->mode = (uint8_t)(mode ? 3 : 0);
    uint32_t half = hz ? (uint32_t)(NRV_CLK_HZ / (2u * hz)) : 0u;
    s->half_cycles = half > 30u ? half - 30u : 0u;
    pin_set(cs, 1);
    pin_set(sck, s->mode == 3);
    pin_set(mosi, 0);
    DIR_B(sck)  = (uint8_t)(DIR_B(sck)  | (1u << (sck & 7)));
    DIR_B(mosi) = (uint8_t)(DIR_B(mosi) | (1u << (mosi & 7)));
    DIR_B(cs)   = (uint8_t)(DIR_B(cs)   | (1u << (cs & 7)));
    DIR_B(miso) = (uint8_t)(DIR_B(miso) & ~(1u << (miso & 7)));
}

void nrv_spi_transfer(nrv_spi_t *s, const uint8_t *tx, uint8_t *rx, size_t n)
{
    int m3 = s->mode == 3;              /* both modes sample on the rising SCK edge */
    pin_set(s->cs, 0);
    for (size_t i = 0; i < n; i++) {
        uint8_t o = tx ? tx[i] : 0xFF, v = 0;
        for (int b = 7; b >= 0; b--) {
            if (m3) pin_set(s->sck, 0);      /* mode 3: falling edge = shift */
            pin_set(s->mosi, (o >> b) & 1);
            hdelay(s);
            pin_set(s->sck, 1);              /* rising edge: both sides sample */
            v = (uint8_t)((v << 1) | pin_get(s->miso));
            hdelay(s);
            if (!m3) pin_set(s->sck, 0);     /* mode 0: falling edge = shift */
        }
        if (rx) rx[i] = v;
    }
    pin_set(s->cs, 1);
}
