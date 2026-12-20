/*
 * backend_cfu.c -- TIGHT coupling: the student's npu_v2 CFU (rtl/npu_v2/nrv_vmm_cfu.v,
 * 'module Cfu' in nrv_cfu_top.v) driven by VexRiscv custom-0 instructions.
 *
 * Implements CONTRACTS.md section 6 (strong definitions with -DNRV_BACKEND_CFU):
 *   nrv_backend_matvec_s8 -> MAC4 (4 INT8 MACs per instruction, weights streamed from D$)
 *                            or MAC4_BUF (weights resident in the CFU's 1 KB WBUF)
 *   nrv_backend_matvec_bp -> MAC4_W4 on the packed bit planes (2 output rows / instruction)
 * The hooks are raw (no zero point), so the CFU x_zp is set to 0 once in nrv_cfu_init().
 */
#include <stdint.h>
#include "nrv_backend.h"
#include "nrv_vmm_regs.h"

#define CFU_MAXC     2048
#define CFU_WBUF_WORDS 256

static uint32_t xpad[CFU_MAXC / 4];
static int      cfu_ready;

/* WBUF residency tag */
static const void *wb_ptr;
static int wb_rows, wb_cols;

void nrv_cfu_invalidate(void) { wb_ptr = 0; wb_rows = wb_cols = 0; }
int  nrv_cfu_wbuf_words(void) { return CFU_WBUF_WORDS; }

void nrv_cfu_init(void)
{
    (void)cfu_set_xzp(0);
    (void)cfu_set_acc(0, 0);
    nrv_cfu_invalidate();
    cfu_ready = 1;
}

/* x as 32-bit words, zero padded to a multiple of 4 (copy only if needed) */
static inline const uint32_t *prep_x(const int8_t *x, int cols)
{
    if ((((uintptr_t)x) & 3u) == 0 && (cols & 3) == 0)
        return (const uint32_t *)x;
    int kt = (cols + 3) >> 2;
    uint8_t *d = (uint8_t *)xpad;
    for (int c = 0; c < cols; c++) d[c] = (uint8_t)x[c];
    for (int c = cols; c < kt * 4; c++) d[c] = 0;
    return xpad;
}

/* 4 weight bytes W[c..c+3] of one row, zero beyond cols (unaligned / ragged rows) */
static inline uint32_t wword_slow(const int8_t *w, int c, int cols)
{
    uint32_t v = 0;
    for (int j = 0; j < 4; j++)
        if (c + j < cols) v |= (uint32_t)(uint8_t)w[c + j] << (8 * j);
    return v;
}

static int32_t row_fast(const uint32_t *w, const uint32_t *xv, int kt)
{
    uint32_t r = 0;
    int k = 0;
    (void)cfu_set_acc(0, 0);
    for (; k + 4 <= kt; k += 4) {
        uint32_t w0 = w[k], w1 = w[k + 1], w2 = w[k + 2], w3 = w[k + 3];
        uint32_t x0 = xv[k], x1 = xv[k + 1], x2 = xv[k + 2], x3 = xv[k + 3];
        (void)cfu_mac4(x0, w0);
        (void)cfu_mac4(x1, w1);
        (void)cfu_mac4(x2, w2);
        r = cfu_mac4(x3, w3);
    }
    for (; k < kt; k++)
        r = cfu_mac4(xv[k], w[k]);
    return (int32_t)r;
}

void nrv_cfu_matvec_s8(const int8_t *W, const int8_t *x, int32_t *acc, int rows, int cols)
{
    if (!cfu_ready) nrv_cfu_init();
    const uint32_t *xv = prep_x(x, cols);
    int kt = (cols + 3) >> 2;
    if ((((uintptr_t)W) & 3u) == 0 && (cols & 3) == 0) {
        const uint32_t *w = (const uint32_t *)W;
        for (int r = 0; r < rows; r++, w += kt)
            acc[r] = row_fast(w, xv, kt);
    } else {
        for (int r = 0; r < rows; r++) {
            const int8_t *w = W + (long)r * cols;
            uint32_t s = 0;
            (void)cfu_set_acc(0, 0);
            for (int k = 0; k < kt; k++)
                s = cfu_mac4(xv[k], wword_slow(w, 4 * k, cols));
            acc[r] = (int32_t)s;
        }
    }
}

void nrv_cfu_matvec_s8_buf(const int8_t *W, const int8_t *x, int32_t *acc, int rows, int cols)
{
    if (!cfu_ready) nrv_cfu_init();
    int kt = (cols + 3) >> 2;
    if (rows * kt > CFU_WBUF_WORDS) {           /* does not fit: stream */
        nrv_cfu_matvec_s8(W, x, acc, rows, cols);
        return;
    }
    if (wb_ptr != (const void *)W || wb_rows != rows || wb_cols != cols) {
        int i = 0;
        for (int r = 0; r < rows; r++) {
            const int8_t *w = W + (long)r * cols;
            for (int k = 0; k < kt; k++, i++)
                (void)cfu_wbuf_write(i, wword_slow(w, 4 * k, cols));
        }
        wb_ptr = W; wb_rows = rows; wb_cols = cols;
    }
    const uint32_t *xv = prep_x(x, cols);
    (void)cfu_wbuf_setptr(0);                   /* rows are contiguous: pointer auto-increments */
    for (int r = 0; r < rows; r++) {
        uint32_t s = cfu_mac4_buf_first(xv[0]);
        int k = 1;
        for (; k + 4 <= kt; k += 4) {
            uint32_t x0 = xv[k], x1 = xv[k + 1], x2 = xv[k + 2], x3 = xv[k + 3];
            (void)cfu_mac4_buf(x0);
            (void)cfu_mac4_buf(x1);
            (void)cfu_mac4_buf(x2);
            s = cfu_mac4_buf(x3);
        }
        for (; k < kt; k++)
            s = cfu_mac4_buf(xv[k]);
        acc[r] = (int32_t)s;
    }
}

/* one plane: pairs of rows, byte [p*cols+c] holds rows 2p (low nibble) and 2p+1 (high nibble) */
static void cfu_plane(const uint8_t *P, const uint32_t *xv, int32_t *acc, int rows, int cols)
{
    int kt = (cols + 3) >> 2;
    int fast = ((((uintptr_t)P) & 3u) == 0) && ((cols & 3) == 0);
    for (int p = 0; p < (rows + 1) / 2; p++) {
        const uint8_t *b = P + (long)p * cols;
        (void)cfu_set_acc(0, 0);
        if (fast) {
            const uint32_t *w = (const uint32_t *)b;
            int k = 0;
            for (; k + 4 <= kt; k += 4) {
                uint32_t w0 = w[k], w1 = w[k + 1], w2 = w[k + 2], w3 = w[k + 3];
                uint32_t x0 = xv[k], x1 = xv[k + 1], x2 = xv[k + 2], x3 = xv[k + 3];
                (void)cfu_mac4_w4(x0, w0);
                (void)cfu_mac4_w4(x1, w1);
                (void)cfu_mac4_w4(x2, w2);
                (void)cfu_mac4_w4(x3, w3);
            }
            for (; k < kt; k++)
                (void)cfu_mac4_w4(xv[k], w[k]);
        } else {
            for (int k = 0; k < kt; k++)
                (void)cfu_mac4_w4(xv[k], wword_slow((const int8_t *)b, 4 * k, cols));
        }
        acc[2 * p] = (int32_t)cfu_get_acc0();
        if (2 * p + 1 < rows)
            acc[2 * p + 1] = (int32_t)cfu_get_acc1();
    }
}

void nrv_cfu_matvec_bp(const uint8_t *Whi, const uint8_t *Wlo, const int8_t *x,
                       int32_t *acc_hi, int32_t *acc_lo, int rows, int cols, int do_lo)
{
    if (!cfu_ready) nrv_cfu_init();
    const uint32_t *xv = prep_x(x, cols);
    cfu_plane(Whi, xv, acc_hi, rows, cols);
    if (do_lo)
        cfu_plane(Wlo, xv, acc_lo, rows, cols);
}

#ifdef NRV_BACKEND_CFU
void nrv_backend_matvec_s8(const int8_t *W, const int8_t *x, int32_t *acc, int rows, int cols)
{
    nrv_cfu_matvec_s8_buf(W, x, acc, rows, cols);
}
void nrv_backend_matvec_bp(const uint8_t *Whi, const uint8_t *Wlo, const int8_t *x,
                           int32_t *acc_hi, int32_t *acc_lo, int rows, int cols, int do_lo)
{
    nrv_cfu_matvec_bp(Whi, Wlo, x, acc_hi, acc_lo, rows, cols, do_lo);
}
#endif
