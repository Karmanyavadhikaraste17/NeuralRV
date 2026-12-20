/* backend_sw.c -- portable reference for the CONTRACTS.md section 6 hooks (the same loop as the
 * weak default in sw/nrv_nn). Compiled at -O2. */
#include "nrv_backend.h"

void nrv_sw_matvec_s8(const int8_t *W, const int8_t *x, int32_t *acc, int rows, int cols)
{
    for (int r = 0; r < rows; r++) {
        const int8_t *w = W + (long)r * cols;
        int32_t s = 0;
        for (int c = 0; c < cols; c++)
            s += (int32_t)w[c] * x[c];
        acc[r] = s;
    }
}

static void sw_plane(const uint8_t *P, const int8_t *x, int32_t *acc, int rows, int cols)
{
    for (int p = 0; p < (rows + 1) / 2; p++) {
        const uint8_t *b = P + (long)p * cols;
        int32_t s0 = 0, s1 = 0;
        for (int c = 0; c < cols; c++) {
            int32_t xv = x[c];
            s0 += xv * (int32_t)((int8_t)(uint8_t)(b[c] << 4) >> 4);
            s1 += xv * (int32_t)((int8_t)b[c] >> 4);
        }
        acc[2 * p] = s0;
        if (2 * p + 1 < rows)
            acc[2 * p + 1] = s1;
    }
}

void nrv_sw_matvec_bp(const uint8_t *Whi, const uint8_t *Wlo, const int8_t *x,
                      int32_t *acc_hi, int32_t *acc_lo, int rows, int cols, int do_lo)
{
    sw_plane(Whi, x, acc_hi, rows, cols);
    if (do_lo)
        sw_plane(Wlo, x, acc_lo, rows, cols);
}

#if !defined(NRV_BACKEND_CFU) && !defined(NRV_BACKEND_VMM_BUS) && !defined(NRV_BACKEND_HYBRID) \
    && defined(NRV_BACKEND_SW_STRONG)
void nrv_backend_matvec_s8(const int8_t *W, const int8_t *x, int32_t *acc, int rows, int cols)
{
    nrv_sw_matvec_s8(W, x, acc, rows, cols);
}
void nrv_backend_matvec_bp(const uint8_t *Whi, const uint8_t *Wlo, const int8_t *x,
                           int32_t *acc_hi, int32_t *acc_lo, int rows, int cols, int do_lo)
{
    nrv_sw_matvec_bp(Whi, Wlo, x, acc_hi, acc_lo, rows, cols, do_lo);
}
#endif
