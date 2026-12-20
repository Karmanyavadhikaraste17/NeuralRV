/* seg7.c (TARGET=litex) -- nrv_seg7_* on the nrv_seg7 CSRs (raw segments, 1 = lit). */
#include <stdint.h>
#include "neuralrv_regs.h"
#include "nrv_seg7.h"

static const uint8_t k_hex[16] = {
    0x3F, 0x06, 0x5B, 0x4F, 0x66, 0x6D, 0x7D, 0x07, 0x7F, 0x6F, 0x77, 0x7C, 0x39, 0x5E, 0x79, 0x71 };
static uint8_t s_segs[8];
static uint8_t s_en = 0xFF;

static void flush(void)
{
    uint32_t lo = 0, hi = 0;
    for (int d = 0; d < 4; d++) {
        if (s_en & (1u << d))       lo |= (uint32_t)s_segs[d] << (8 * d);
        if (s_en & (1u << (d + 4))) hi |= (uint32_t)s_segs[d + 4] << (8 * d);
    }
#ifdef CSR_NRV_SEG7_BASE
    nrv_seg7_lo_write(lo);
    nrv_seg7_hi_write(hi);
#endif
}

void nrv_seg7_raw(const uint8_t segs[8]) { for (int i = 0; i < 8; i++) s_segs[i] = segs[i] & 0x7F; flush(); }
void nrv_seg7_enable(uint8_t mask) { s_en = mask; flush(); }
void nrv_seg7_clear(void) { for (int i = 0; i < 8; i++) s_segs[i] = 0; flush(); }

void nrv_seg7_hex(uint32_t value)
{
    for (int i = 0; i < 8; i++) { s_segs[i] = k_hex[value & 0xF]; value >>= 4; }
    flush();
}

void nrv_seg7_dec(int32_t value)
{
    uint32_t v = value < 0 ? (uint32_t)(-(int64_t)value) : (uint32_t)value;
    int i = 0;
    for (; i < 8; i++) s_segs[i] = 0;
    i = 0;
    do { s_segs[i++] = k_hex[v % 10]; v /= 10; } while (v && i < 8);
    if (value < 0 && i < 8) s_segs[i] = 0x40;   /* minus sign */
    flush();
}
