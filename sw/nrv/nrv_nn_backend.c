/*
 * nrv_nn_backend.c - runs the matrix products of sw/nrv_nn (the networks compiled by nrvc) through
 * libnrv: strong versions of the hooks declared in nrv_nn.h (docs/CONTRACTS.md section 6). Weights in
 * `const` tables are recognised and stay loaded in the array from one call to the next.
 */
#include "nrv.h"
#include "nrv_nn.h"

void nrv_backend_matvec_s8(const int8_t *W, const int8_t *x, int32_t *acc, int rows, int cols)
{
    (void)nrv_matvec(acc, W, x, rows, cols);
}

void nrv_backend_matvec_bp(const uint8_t *Whi_packed, const uint8_t *Wlo_packed, const int8_t *x,
                           int32_t *acc_hi, int32_t *acc_lo, int rows, int cols, int do_lo)
{
    nrv_matmul_p4(Whi_packed, x, cols, 1, acc_hi, rows, cols);
    if (do_lo)
        nrv_matmul_p4(Wlo_packed, x, cols, 1, acc_lo, rows, cols);
}

/* several neighbouring output pixels at once: their windows overlap, and one call replaces many */
#define ACC_WORDS 256
const int32_t *nrv_backend_conv(const int8_t *x, const nrv_conv_geo_t *g, const void *W, int wbits, int *pixels)
{
    static int32_t acc[ACC_WORDS];
    const int O = g->out_c, C = g->in_c, K = g->k_h * g->k_w * C;
    int n = O <= ACC_WORDS ? ACC_WORDS / O : 0;
    if (n > *pixels) n = *pixels;
    if (n < 2)
        return 0;
    if (wbits == 8) {
        const nrv_nest_t q = { acc, W, x, NRV_Y32, NRV_I8, NRV_I8, 0, 5, {
            { O, 1, K, 0 }, { n, O, 0, g->s_w * C },
            { g->k_h, 0, g->k_w * C, g->d_h * g->in_w * C }, { g->k_w, 0, C, g->d_w * C }, { C, 0, 1, 1 } } };
        if (nrv__go(&q) != 1)                          /* not worth it: pixel by pixel in C */
            return 0;
    } else {
        if (g->k_h != 1 || g->k_w != 1)                /* packed weights: only contiguous windows */
            return 0;
        nrv_matmul_p4((const uint8_t *)W, x, g->s_w * C, n, acc, O, K);
    }
    *pixels = n;
    return acc;
}
