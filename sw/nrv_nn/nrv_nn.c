/*
 * nrv_nn.c - NeuralRV portable int8 NN kernels (C99). See nrv_nn.h.
 */
#include "nrv_nn.h"

/* weight fetch for int8 or packed int4 */
static inline int32_t nrv_wget(const void *W, int wbits, int o, int k, int K)
{
    if (wbits == 8) return ((const int8_t *)W)[(size_t)o * K + k];
    {
        uint8_t b = ((const uint8_t *)W)[(size_t)(o >> 1) * K + k];
        uint8_t nib = (o & 1) ? (uint8_t)(b >> 4) : (uint8_t)(b & 0xF);
        return (int32_t)((int8_t)(uint8_t)(nib << 4) >> 4);
    }
}

/* ------------------------------------------------------------------ */
void nrv_fc_s8(const int8_t *x, int K, const void *W, int wbits, const int32_t *bias,
               int O, const nrv_qp_t *qp, int8_t *y)
{
    const int32_t zp = qp->in_zp;
    if (wbits == 8) {
        const int8_t *w = (const int8_t *)W;
        for (int o = 0; o < O; o++) {
            int32_t acc = bias[o];
            const int8_t *wr = w + (size_t)o * K;
            for (int k = 0; k < K; k++) acc += ((int32_t)x[k] - zp) * wr[k];
            y[o] = nrv_requant(acc, qp->M0[o], qp->shift[o], qp->out_zp, qp->act_min, qp->act_max);
        }
    } else {
        const uint8_t *w = (const uint8_t *)W;
        for (int o = 0; o < O; o += 2) {
            const uint8_t *wr = w + (size_t)(o >> 1) * K;
            int32_t a0 = bias[o];
            int32_t a1 = (o + 1 < O) ? bias[o + 1] : 0;
            for (int k = 0; k < K; k++) {
                int32_t xv = (int32_t)x[k] - zp;
                uint8_t b = wr[k];
                a0 += xv * (int32_t)((int8_t)(uint8_t)(b << 4) >> 4);
                a1 += xv * (int32_t)((int8_t)b >> 4);
            }
            y[o] = nrv_requant(a0, qp->M0[o], qp->shift[o], qp->out_zp, qp->act_min, qp->act_max);
            if (o + 1 < O)
                y[o + 1] = nrv_requant(a1, qp->M0[o + 1], qp->shift[o + 1], qp->out_zp,
                                       qp->act_min, qp->act_max);
        }
    }
}

/* ------------------------------------------------------------------ */
void nrv_conv2d_s8(const int8_t *x, const nrv_conv_geo_t *g, const void *W, int wbits,
                   const int32_t *bias, const nrv_qp_t *qp, int8_t *y)
{
    const int C = g->in_c, IH = g->in_h, IW = g->in_w;
    const int K = g->k_h * g->k_w * C;
    const int32_t zp = qp->in_zp;
    for (int oy = 0; oy < g->out_h; oy++) {
        for (int ox = 0; ox < g->out_w; ox++) {
            int8_t *yo = y + ((size_t)oy * g->out_w + ox) * g->out_c;
            for (int o = 0; o < g->out_c; o++) {
                int32_t acc = bias[o];
                for (int ky = 0; ky < g->k_h; ky++) {
                    int iy = oy * g->s_h - g->pad_t + ky * g->d_h;
                    if (iy < 0 || iy >= IH) continue;
                    for (int kx = 0; kx < g->k_w; kx++) {
                        int ix = ox * g->s_w - g->pad_l + kx * g->d_w;
                        if (ix < 0 || ix >= IW) continue;
                        const int8_t *xp = x + ((size_t)iy * IW + ix) * C;
                        int kb = (ky * g->k_w + kx) * C;
                        if (wbits == 8) {
                            const int8_t *wp = (const int8_t *)W + (size_t)o * K + kb;
                            for (int c = 0; c < C; c++) acc += ((int32_t)xp[c] - zp) * wp[c];
                        } else {
                            for (int c = 0; c < C; c++)
                                acc += ((int32_t)xp[c] - zp) * nrv_wget(W, 4, o, kb + c, K);
                        }
                    }
                }
                yo[o] = nrv_requant(acc, qp->M0[o], qp->shift[o], qp->out_zp, qp->act_min, qp->act_max);
            }
        }
    }
}

void nrv_conv1d_s8(const int8_t *x, const nrv_conv_geo_t *g, const void *W, int wbits,
                   const int32_t *bias, const nrv_qp_t *qp, int8_t *y)
{
    nrv_conv2d_s8(x, g, W, wbits, bias, qp, y);
}

/* ------------------------------------------------------------------ */
void nrv_dwconv_s8(const int8_t *x, const nrv_conv_geo_t *g, const int8_t *W,
                   const int32_t *bias, const nrv_qp_t *qp, int8_t *y)
{
    const int C = g->in_c, IH = g->in_h, IW = g->in_w, KK = g->k_h * g->k_w;
    const int32_t zp = qp->in_zp;
    for (int oy = 0; oy < g->out_h; oy++) {
        for (int ox = 0; ox < g->out_w; ox++) {
            int8_t *yo = y + ((size_t)oy * g->out_w + ox) * C;
            for (int c = 0; c < C; c++) {
                int32_t acc = bias[c];
                const int8_t *wc = W + (size_t)c * KK;
                for (int ky = 0; ky < g->k_h; ky++) {
                    int iy = oy * g->s_h - g->pad_t + ky * g->d_h;
                    if (iy < 0 || iy >= IH) continue;
                    for (int kx = 0; kx < g->k_w; kx++) {
                        int ix = ox * g->s_w - g->pad_l + kx * g->d_w;
                        if (ix < 0 || ix >= IW) continue;
                        acc += ((int32_t)x[((size_t)iy * IW + ix) * C + c] - zp) * wc[ky * g->k_w + kx];
                    }
                }
                yo[c] = nrv_requant(acc, qp->M0[c], qp->shift[c], qp->out_zp, qp->act_min, qp->act_max);
            }
        }
    }
}

/* ------------------------------------------------------------------ */
void nrv_maxpool_s8(const int8_t *x, const nrv_pool_geo_t *g, int8_t *y)
{
    const int C = g->c;
    for (int oy = 0; oy < g->out_h; oy++)
        for (int ox = 0; ox < g->out_w; ox++)
            for (int c = 0; c < C; c++) {
                int32_t m = -129;
                for (int ky = 0; ky < g->k_h; ky++) {
                    int iy = oy * g->s_h - g->pad_t + ky;
                    if (iy < 0 || iy >= g->in_h) continue;
                    for (int kx = 0; kx < g->k_w; kx++) {
                        int ix = ox * g->s_w - g->pad_l + kx;
                        if (ix < 0 || ix >= g->in_w) continue;
                        int32_t v = x[((size_t)iy * g->in_w + ix) * C + c];
                        if (v > m) m = v;
                    }
                }
                y[((size_t)oy * g->out_w + ox) * C + c] = (int8_t)m;
            }
}

void nrv_avgpool_s8(const int8_t *x, const nrv_pool_geo_t *g, int8_t *y)
{
    const int C = g->c;
    for (int oy = 0; oy < g->out_h; oy++)
        for (int ox = 0; ox < g->out_w; ox++)
            for (int c = 0; c < C; c++) {
                int32_t s = 0, n = 0;
                for (int ky = 0; ky < g->k_h; ky++) {
                    int iy = oy * g->s_h - g->pad_t + ky;
                    if (iy < 0 || iy >= g->in_h) continue;
                    for (int kx = 0; kx < g->k_w; kx++) {
                        int ix = ox * g->s_w - g->pad_l + kx;
                        if (ix < 0 || ix >= g->in_w) continue;
                        s += x[((size_t)iy * g->in_w + ix) * C + c];
                        n++;
                    }
                }
                if (g->count_pad) n = g->k_h * g->k_w;
                int32_t a = s >= 0 ? (s + n / 2) / n : (s - n / 2) / n;
                if (a < -128) a = -128;
                if (a > 127) a = 127;
                y[((size_t)oy * g->out_w + ox) * C + c] = (int8_t)a;
            }
}

/* ------------------------------------------------------------------ */
void nrv_add_s8(const int8_t *a, const int8_t *b, int n, const nrv_add_t *p, int8_t *y)
{
    for (int i = 0; i < n; i++) {
        int32_t x1 = (int32_t)((uint32_t)((int32_t)a[i] - p->in1_zp) << p->left_shift);
        int32_t x2 = (int32_t)((uint32_t)((int32_t)b[i] - p->in2_zp) << p->left_shift);
        int32_t s1 = nrv_mbqm(x1, p->M1, p->sh1);
        int32_t s2 = nrv_mbqm(x2, p->M2, p->sh2);
        int32_t r = nrv_mbqm(s1 + s2, p->Mo, p->sho) + p->out_zp;
        if (r < p->act_min) r = p->act_min;
        if (r > p->act_max) r = p->act_max;
        y[i] = (int8_t)r;
    }
}

void nrv_clamp_s8(const int8_t *x, int n, int32_t lo, int32_t hi, int8_t *y)
{
    for (int i = 0; i < n; i++) {
        int32_t v = x[i];
        y[i] = (int8_t)(v < lo ? lo : (v > hi ? hi : v));
    }
}

void nrv_softmax_s8(const int8_t *x, int n, const int32_t lut[256], int8_t *y)
{
    int32_t mx = -128, sum = 0;
    for (int i = 0; i < n; i++) if (x[i] > mx) mx = x[i];
    for (int i = 0; i < n; i++) sum += lut[mx - x[i]];
    for (int i = 0; i < n; i++) {
        int32_t v = (lut[mx - x[i]] * 256 + sum / 2) / sum - 128;
        y[i] = (int8_t)(v > 127 ? 127 : (v < -128 ? -128 : v));
    }
}

int nrv_argmax_s8(const int8_t *x, int n)
{
    int best = 0;
    for (int i = 1; i < n; i++) if (x[i] > x[best]) best = i;
    return best;
}

int nrv_margin_s8(const int8_t *x, int n, int *top1)
{
    int t1 = nrv_argmax_s8(x, n);
    int32_t second = -1000;
    for (int i = 0; i < n; i++) if (i != t1 && x[i] > second) second = x[i];
    if (top1) *top1 = t1;
    return n < 2 ? 0 : (int)(x[t1] - second);
}

int32_t nrv_margin_s32(const int32_t *x, int n, int *top1)
{
    int t1 = 0;
    for (int i = 1; i < n; i++) if (x[i] > x[t1]) t1 = i;
    int64_t second = INT64_MIN;
    for (int i = 0; i < n; i++) if (i != t1 && x[i] > second) second = x[i];
    if (top1) *top1 = t1;
    return n < 2 ? 0 : (int32_t)(x[t1] - second);
}

/* ================================================================== */
/* NPU path                                                            */
/* ================================================================== */
#ifdef NRV_USE_NPU
#include "npu.h"   /* sw/hal/npu.h (or a host emulator with the same API) */

#if NRV_NPU_N != 4
#error "sw/hal/npu.h exposes a 4x4 array; NRV_NPU_N must be 4"
#endif

uint32_t nrv_npu_launches = 0;

/* Stage one 4x4 tile: rows = output channels o0..o0+3, cols = k0..k0+3. */
static void npu_stage(int buf, const int8_t *xv, int K, const void *W, int wbits,
                      int O, int o0, int k0)
{
    for (int r = 0; r < 4; r++) {
        int8_t w[4] = {0, 0, 0, 0};
        int o = o0 + r;
        if (o < O)
            for (int c = 0; c < 4; c++)
                if (k0 + c < K) w[c] = (int8_t)nrv_wget(W, wbits, o, k0 + c, K);
        npu_load_weight_row(buf, r, w[0], w[1], w[2], w[3]);
    }
    int8_t a[4];
    for (int c = 0; c < 4; c++) a[c] = (k0 + c < K) ? xv[k0 + c] : 0;
    npu_set_activations(buf, a[0], a[1], a[2], a[3]);
}

/* acc[r] += sum_k W[o0+r][k] * xv[k] over all K, ping-ponging the two buffers. */
static void npu_matvec4(const int8_t *xv, int K, const void *W, int wbits, int O, int o0,
                        int32_t acc[4])
{
    int kt = (K + 3) / 4;
    npu_stage(0, xv, K, W, wbits, O, o0, 0);
    npu_launch(0, 0, 0);
    nrv_npu_launches++;
    for (int t = 1; t <= kt; t++) {
        int cur = t & 1, prev = cur ^ 1;
        if (t < kt) npu_stage(cur, xv, K, W, wbits, O, o0, t * 4);  /* overlaps compute */
        npu_wait_done();
        for (int r = 0; r < 4; r++) acc[r] += npu_read_result(prev, r);
        if (t < kt) { npu_launch(cur, 0, 0); nrv_npu_launches++; }
    }
}

void nrv_fc_s8_npu(const int8_t *x, int K, const void *W, int wbits, const int32_t *bias_npu,
                   int O, const nrv_qp_t *qp, int8_t *y)
{
    for (int o0 = 0; o0 < O; o0 += 4) {
        int32_t acc[4] = {0, 0, 0, 0};
        npu_matvec4(x, K, W, wbits, O, o0, acc);
        for (int r = 0; r < 4 && o0 + r < O; r++) {
            int o = o0 + r;
            y[o] = nrv_requant(acc[r] + bias_npu[o], qp->M0[o], qp->shift[o], qp->out_zp,
                               qp->act_min, qp->act_max);
        }
    }
}

void nrv_conv2d_s8_npu(const int8_t *x, const nrv_conv_geo_t *g, const void *W, int wbits,
                       const int32_t *bias_npu, const nrv_qp_t *qp, int8_t *y, int8_t *scratch)
{
    const int C = g->in_c;
    const int K = g->k_h * g->k_w * C;
    const int8_t zp = (int8_t)qp->in_zp;
    for (int oy = 0; oy < g->out_h; oy++)
        for (int ox = 0; ox < g->out_w; ox++) {
            /* im2col: padding taps are filled with in_zp so (x - zp) == 0 there */
            for (int ky = 0; ky < g->k_h; ky++) {
                int iy = oy * g->s_h - g->pad_t + ky * g->d_h;
                for (int kx = 0; kx < g->k_w; kx++) {
                    int ix = ox * g->s_w - g->pad_l + kx * g->d_w;
                    int8_t *col = scratch + (ky * g->k_w + kx) * C;
                    if (iy < 0 || iy >= g->in_h || ix < 0 || ix >= g->in_w) {
                        for (int c = 0; c < C; c++) col[c] = zp;
                    } else {
                        const int8_t *xp = x + ((size_t)iy * g->in_w + ix) * C;
                        for (int c = 0; c < C; c++) col[c] = xp[c];
                    }
                }
            }
            nrv_fc_s8_npu(scratch, K, W, wbits, bias_npu, g->out_c, qp,
                          y + ((size_t)oy * g->out_w + ox) * g->out_c);
        }
}
#endif /* NRV_USE_NPU */
