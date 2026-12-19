/**
 * @file seg7.c
 * @brief Seven-segment driver implementation (see nrv_seg7.h).
 */
#include "nrv_seg7.h"
#include "neuralrv_regs.h"

static const uint8_t k_digit_segs[10] = {
    0x3F, 0x06, 0x5B, 0x4F, 0x66, 0x6D, 0x7D, 0x07, 0x7F, 0x6F
};

void nrv_seg7_hex(uint32_t value)
{
    NRV_SEG7_MODE = 0u;
    NRV_SEG7_DISP_LO = value & 0xFFFFu;
    NRV_SEG7_DISP_HI = value >> 16;
    NRV_SEG7_EN = 0xFFu;
}

void nrv_seg7_dec(int32_t value)
{
    uint8_t segs[8] = {0};
    uint32_t mag = (value < 0) ? (uint32_t)(-(int64_t)value) : (uint32_t)value;
    int i = 0;
    do {
        segs[i++] = k_digit_segs[mag % 10u];
        mag /= 10u;
    } while (mag && i < 8);
    if (value < 0 && i < 8)
        segs[i] = NRV_SEG_G;               /* minus sign */
    nrv_seg7_raw(segs);
}

void nrv_seg7_enable(uint8_t mask)
{
    NRV_SEG7_EN = mask;
}

void nrv_seg7_raw(const uint8_t segs[8])
{
    uint32_t lo = 0, hi = 0;
    for (int i = 0; i < 4; i++) {
        lo |= (uint32_t)(segs[i] & 0x7Fu) << (8 * i);
        hi |= (uint32_t)(segs[i + 4] & 0x7Fu) << (8 * i);
    }
    NRV_SEG7_RAW_LO = lo;
    NRV_SEG7_RAW_HI = hi;
    NRV_SEG7_MODE = 1u;
    NRV_SEG7_EN = 0xFFu;
}

void nrv_seg7_clear(void)
{
    NRV_SEG7_EN = 0u;
}
