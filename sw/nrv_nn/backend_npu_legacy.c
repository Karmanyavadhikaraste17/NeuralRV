/*
 * backend_npu_legacy.c - nrv_nn backend for the legacy 4x4 INT8 systolic NPU
 * (sw/hal/npu.h, rtl/npu_systolic_array.v).  Strong overrides of the CONTRACTS.md 6
 * hooks.  Compile ONLY with -DNRV_USE_NPU, together with sw/hal/npu.c (or the host
 * emulator compiler/tests/host_npu/npu_emul.c):
 *
 *     gcc ... -DNRV_USE_NPU -Isw/hal sw/nrv_nn/nrv_nn.c sw/nrv_nn/backend_npu_legacy.c sw/hal/npu.c
 *
 * The array computes out[r] = sum_c W[r][c] * act[c] (raw int32, bias/ReLU off) per
 * 4x4 tile; this backend ping-pongs the two buffers (stage B while A computes).
 * The NPU has no 4-bit mode, so packed INT4 / bit-plane nibbles are sign-extended
 * to int8 while staging the tile (correct, but no energy benefit on this NPU).
 * On a chip with the NPU v2 in slot 4 it computes in C; use libnrv (sw/nrv) or nrv_vmm.h there.
 */
#ifdef NRV_USE_NPU
#include "nrv_nn.h"
#include "npu.h"   /* sw/hal/npu.h (or a host emulator with the same API) */

#if NRV_NPU_N != 4
#error "sw/hal/npu.h exposes a 4x4 array; NRV_NPU_N must be 4"
#endif

uint32_t nrv_npu_launches = 0;

typedef struct {
    const void *W;   /* int8 [rows][cols] or packed nibbles [(rows+1)/2][cols] */
    int packed;
    int rows, cols;
} nrv_wsrc_t;

static inline int8_t wsrc_get(const nrv_wsrc_t *s, int r, int c)
{
    if (!s->packed) return ((const int8_t *)s->W)[(size_t)r * s->cols + c];
    {
        uint8_t b = ((const uint8_t *)s->W)[(size_t)(r >> 1) * s->cols + c];
        return (r & 1) ? (int8_t)((int8_t)b >> 4) : (int8_t)((int8_t)(uint8_t)(b << 4) >> 4);
    }
}

/* Stage one 4x4 tile: rows r0..r0+3, cols k0..k0+3. */
static void npu_stage(int buf, const nrv_wsrc_t *s, const int8_t *x, int r0, int k0)
{
    for (int r = 0; r < 4; r++) {
        int8_t w[4] = {0, 0, 0, 0};
        if (r0 + r < s->rows)
            for (int c = 0; c < 4; c++)
                if (k0 + c < s->cols) w[c] = wsrc_get(s, r0 + r, k0 + c);
        npu_load_weight_row(buf, r, w[0], w[1], w[2], w[3]);
    }
    int8_t a[4];
    for (int c = 0; c < 4; c++) a[c] = (k0 + c < s->cols) ? x[k0 + c] : 0;
    npu_set_activations(buf, a[0], a[1], a[2], a[3]);
}

static void npu_matvec(const nrv_wsrc_t *s, const int8_t *x, int32_t *acc)
{
    const int K = s->cols, kt = (K + 3) / 4;
    static signed char legacy = -1;
    if (legacy < 0) legacy = (signed char)npu_is_legacy();
    if (!legacy) {                                         /* a chip with the NPU v2: right and slow instead of wrong */
        for (int r = 0; r < s->rows; r++) {
            int32_t a = 0;
            for (int c = 0; c < K; c++) a += (int32_t)wsrc_get(s, r, c) * x[c];
            acc[r] = a;
        }
        return;
    }
    for (int r0 = 0; r0 < s->rows; r0 += 4) {
        int32_t a4[4] = {0, 0, 0, 0};
        npu_stage(0, s, x, r0, 0);
        npu_launch(0, 0, 0);
        nrv_npu_launches++;
        for (int t = 1; t <= kt; t++) {
            int cur = t & 1, prev = cur ^ 1;
            if (t < kt) npu_stage(cur, s, x, r0, t * 4);   /* overlaps compute */
            npu_wait_done();
            for (int r = 0; r < 4; r++) a4[r] += npu_read_result(prev, r);
            if (t < kt) { npu_launch(cur, 0, 0); nrv_npu_launches++; }
        }
        for (int r = 0; r < 4 && r0 + r < s->rows; r++) acc[r0 + r] = a4[r];
    }
}

void nrv_backend_matvec_s8(const int8_t *W, const int8_t *x, int32_t *acc, int rows, int cols)
{
    nrv_wsrc_t s = { W, 0, rows, cols };
    npu_matvec(&s, x, acc);
}

void nrv_backend_matvec_bp(const uint8_t *Whi_packed, const uint8_t *Wlo_packed, const int8_t *x,
                           int32_t *acc_hi, int32_t *acc_lo, int rows, int cols, int do_lo)
{
    nrv_wsrc_t s = { Whi_packed, 1, rows, cols };
    npu_matvec(&s, x, acc_hi);
    if (do_lo) {
        s.W = Wlo_packed;
        npu_matvec(&s, x, acc_lo);
    }
}
#else
typedef int nrv_backend_npu_legacy_unused_t;   /* ISO C: no empty translation unit */
#endif /* NRV_USE_NPU */
