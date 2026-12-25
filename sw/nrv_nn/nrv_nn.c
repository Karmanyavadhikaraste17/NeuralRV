/*
 * nrv_nn.c - NeuralRV portable int8 NN kernels (C99). See nrv_nn.h.
 */
#include "nrv_nn.h"

#if defined(__GNUC__) || defined(__clang__)
#define NRV_WEAK __attribute__((weak))
#else
#define NRV_WEAK
#endif
/* the innermost loops: worth -O2 in a program compiled for size */
#if defined(__GNUC__) && !defined(__clang__)
#define NRV_FAST static __attribute__((noinline, optimize("O2")))
#else
#define NRV_FAST static
#endif

static inline int32_t nrv_nib_lo(uint8_t b) { return (int32_t)((int8_t)(uint8_t)(b << 4) >> 4); }
static inline int32_t nrv_nib_hi(uint8_t b) { return (int32_t)((int8_t)b >> 4); }

/* ------------------------------------------------------------------ */
/* Weak default backends (portable C). CONTRACTS.md 6.                 */
/* ------------------------------------------------------------------ */
NRV_WEAK void nrv_backend_matvec_s8(const int8_t *W, const int8_t *x, int32_t *acc, int rows, int cols)
{
    for (int r = 0; r < rows; r++) {
        const int8_t *wr = W + (size_t)r * cols;
        int32_t s = 0;
        for (int c = 0; c < cols; c++) s += (int32_t)wr[c] * x[c];
        acc[r] = s;
    }
}

static void nrv_matvec_packed(const uint8_t *P, const int8_t *x, int32_t *acc, int rows, int cols)
{
    for (int r = 0; r < rows; r += 2) {
        const uint8_t *pr = P + (size_t)(r >> 1) * cols;
        int32_t a0 = 0, a1 = 0;
        for (int c = 0; c < cols; c++) {
            int32_t xv = x[c];
            uint8_t b = pr[c];
            a0 += nrv_nib_lo(b) * xv;
            a1 += nrv_nib_hi(b) * xv;
        }
        acc[r] = a0;
        if (r + 1 < rows) acc[r + 1] = a1;
    }
}

NRV_WEAK void nrv_backend_matvec_bp(const uint8_t *Whi_packed, const uint8_t *Wlo_packed, const int8_t *x,
                                    int32_t *acc_hi, int32_t *acc_lo, int rows, int cols, int do_lo)
{
    nrv_matvec_packed(Whi_packed, x, acc_hi, rows, cols);
    if (do_lo) nrv_matvec_packed(Wlo_packed, x, acc_lo, rows, cols);
}

NRV_WEAK const int32_t *nrv_backend_conv(const int8_t *x, const nrv_conv_geo_t *g, const void *W, int wbits, int *pixels)
{
    (void)x; (void)g; (void)W; (void)wbits; (void)pixels;
    return (const int32_t *)0;
}

/* ------------------------------------------------------------------ */
/* FC: y = requant(W x + bias_folded), rows in chunks through the hooks */
/* ------------------------------------------------------------------ */
#if (NRV_ROW_CHUNK % 2) != 0
#error "NRV_ROW_CHUNK must be even (packed int4 / bit-plane row pairs)"
#endif

NRV_FAST void nrv_requant_row(const int32_t *acc, const int32_t *bias, int O, const nrv_qp_t *qp, int8_t *y)
{
    const int32_t zp = qp->out_zp, lo = qp->act_min, hi = qp->act_max;
    const int32_t *M0 = qp->M0;
    const int8_t *sh = qp->shift;
    for (int o = 0; o < O; o++)
        y[o] = nrv_requant(acc[o] + bias[o], M0[o], sh[o], zp, lo, hi);
}

static void nrv_matvec_any(const int8_t *x, int K, const void *W, int wbits, int r0, int n, int32_t *acc)
{
    if (wbits == 8)
        nrv_backend_matvec_s8((const int8_t *)W + (size_t)r0 * K, x, acc, n, K);
    else
        nrv_backend_matvec_bp((const uint8_t *)W + (size_t)(r0 >> 1) * K, (const uint8_t *)0, x,
                              acc, (int32_t *)0, n, K, 0);
}

void nrv_fc_s8(const int8_t *x, int K, const void *W, int wbits, const int32_t *bias,
               int O, const nrv_qp_t *qp, int8_t *y)
{
    int32_t acc[NRV_ROW_CHUNK];
    for (int r0 = 0; r0 < O; r0 += NRV_ROW_CHUNK) {
        int n = O - r0 < NRV_ROW_CHUNK ? O - r0 : NRV_ROW_CHUNK;
        nrv_matvec_any(x, K, W, wbits, r0, n, acc);
        const nrv_qp_t part = { qp->in_zp, qp->out_zp, qp->act_min, qp->act_max, qp->M0 + r0, qp->shift + r0 };
        nrv_requant_row(acc, bias + r0, n, &part, y + r0);
    }
}

/* Bit-plane FC / one output pixel of a bit-plane conv. */
static void nrv_bp_rows(const int8_t *x, int K, const uint8_t *Whi, const uint8_t *Wlo,
                        const int32_t *bias, int O, const nrv_qp_t *qp, int8_t *y, int mode,
                        int32_t *store)
{
    int32_t ah[NRV_ROW_CHUNK], al[NRV_ROW_CHUNK];
    for (int r0 = 0; r0 < O; r0 += NRV_ROW_CHUNK) {
        int n = O - r0 < NRV_ROW_CHUNK ? O - r0 : NRV_ROW_CHUNK;
        const uint8_t *ph = Whi + (size_t)(r0 >> 1) * K;
        const uint8_t *pl = Wlo + (size_t)(r0 >> 1) * K;
        if (mode == NRV_BP_FULL) {
            nrv_backend_matvec_bp(ph, pl, x, ah, al, n, K, 1);
        } else if (mode == NRV_BP_REUSE) {
            nrv_backend_matvec_bp(pl, (const uint8_t *)0, x, al, (int32_t *)0, n, K, 0);  /* low plane only */
            for (int r = 0; r < n; r++) ah[r] = store[r0 + r];
        } else {
            nrv_backend_matvec_bp(ph, (const uint8_t *)0, x, ah, (int32_t *)0, n, K, 0);
            if (store) for (int r = 0; r < n; r++) store[r0 + r] = ah[r];
        }
        for (int r = 0; r < n; r++) {
            int o = r0 + r;
            int32_t acc = (int32_t)((uint32_t)ah[r] << 4) + bias[o];
            if (mode != NRV_BP_CHEAP) acc += al[r];
            y[o] = nrv_requant(acc, qp->M0[o], qp->shift[o], qp->out_zp, qp->act_min, qp->act_max);
        }
    }
}

void nrv_fc_bp_s8(const int8_t *x, int K, const uint8_t *Whi, const uint8_t *Wlo,
                  const int32_t *bias, int O, const nrv_qp_t *qp, int8_t *y, int mode, int32_t *store)
{
    nrv_bp_rows(x, K, Whi, Wlo, bias, O, qp, y, mode, store);
}

/* ------------------------------------------------------------------ */
/* Conv: im2col one output pixel (padding taps = in_zp), then the FC path */
/* ------------------------------------------------------------------ */
static void nrv_im2col_fill(const int8_t *x, const nrv_conv_geo_t *g, int oy, int ox, int8_t zp, int8_t *col)
{
    const int C = g->in_c;
    for (int ky = 0; ky < g->k_h; ky++) {
        int iy = oy * g->s_h - g->pad_t + ky * g->d_h;
        for (int kx = 0; kx < g->k_w; kx++) {
            int ix = ox * g->s_w - g->pad_l + kx * g->d_w;
            int8_t *cp = col + (ky * g->k_w + kx) * C;
            if (iy < 0 || iy >= g->in_h || ix < 0 || ix >= g->in_w) {
                for (int c = 0; c < C; c++) cp[c] = zp;
            } else {
                const int8_t *xp = x + ((size_t)iy * g->in_w + ix) * C;
                for (int c = 0; c < C; c++) cp[c] = xp[c];
            }
        }
    }
}

static const int8_t *nrv_column(const int8_t *x, const nrv_conv_geo_t *g, int oy, int ox,
                                int8_t zp, int8_t *col)
{
    /* 1x1 unpadded conv: the column is the input pixel itself, no copy */
    if (g->k_h == 1 && g->k_w == 1 && g->pad_t == 0 && g->pad_l == 0 &&
        oy * g->s_h < g->in_h && ox * g->s_w < g->in_w)
        return x + ((size_t)(oy * g->s_h) * g->in_w + (size_t)ox * g->s_w) * g->in_c;
    nrv_im2col_fill(x, g, oy, ox, zp, col);
    return col;
}

void nrv_conv2d_s8(const int8_t *x, const nrv_conv_geo_t *geo, const void *W, int wbits,
                   const int32_t *bias, const nrv_qp_t *qp, int8_t *y, int8_t *col)
{
    nrv_conv_geo_t flat = *geo;
    const nrv_conv_geo_t *g = &flat;
    if (g->k_h == 1 && g->k_w == 1 && g->s_h == 1 && g->s_w == 1 && !g->pad_t && !g->pad_l && g->in_w == g->out_w &&
        (uint32_t)g->out_h * g->out_w <= 0xFFFFu) {
        flat.in_w = flat.out_w = (uint16_t)(g->out_h * g->out_w);   /* 1x1: the image is one long row of pixels */
        flat.in_h = flat.out_h = 1;
    }
    const int K = g->k_h * g->k_w * g->in_c, O = g->out_c;
    /* columns [x0, x1) of the output see no padding (given that the row does not) */
    const int span = (g->k_w - 1) * g->d_w, x0 = (g->pad_l + g->s_w - 1) / g->s_w;
    int x1 = g->in_w - 1 - span + g->pad_l < 0 ? 0 : (g->in_w - 1 - span + g->pad_l) / g->s_w + 1;
    if (x1 > g->out_w) x1 = g->out_w;
    for (int oy = 0; oy < g->out_h; oy++) {
        const int iy = oy * g->s_h - g->pad_t, inside = iy >= 0 && iy + (g->k_h - 1) * g->d_h < g->in_h;
        for (int ox = 0; ox < g->out_w; ) {
            if (inside && ox >= x0 && ox < x1) {
                int n = x1 - ox;
                const int32_t *acc = nrv_backend_conv(x + ((size_t)iy * g->in_w + (size_t)(ox * g->s_w - g->pad_l)) * g->in_c, g, W, wbits, &n);
                if (acc) {
                    for (; n > 0; n--, ox++, acc += O, y += O)
                        nrv_requant_row(acc, bias, O, qp, y);
                    continue;
                }
            }
            nrv_fc_s8(nrv_column(x, g, oy, ox, (int8_t)qp->in_zp, col), K, W, wbits, bias, O, qp, y);
            ox++; y += O;
        }
    }
}

void nrv_conv1d_s8(const int8_t *x, const nrv_conv_geo_t *g, const void *W, int wbits,
                   const int32_t *bias, const nrv_qp_t *qp, int8_t *y, int8_t *col)
{
    nrv_conv2d_s8(x, g, W, wbits, bias, qp, y, col);
}

void nrv_conv_bp_s8(const int8_t *x, const nrv_conv_geo_t *g, const uint8_t *Whi, const uint8_t *Wlo,
                    const int32_t *bias, const nrv_qp_t *qp, int8_t *y, int8_t *col,
                    int mode, int32_t *store)
{
    const int K = g->k_h * g->k_w * g->in_c, O = g->out_c;
    for (int oy = 0; oy < g->out_h; oy++)
        for (int ox = 0; ox < g->out_w; ox++) {
            size_t pix = (size_t)oy * g->out_w + ox;
            const int8_t *xc = nrv_column(x, g, oy, ox, (int8_t)qp->in_zp, col);
            nrv_bp_rows(xc, K, Whi, Wlo, bias, O, qp, y + pix * O, mode, store ? store + pix * O : (int32_t *)0);
        }
}

/* ------------------------------------------------------------------ */
typedef struct {
    int kh, kw;                 /* taps that lie inside the input */
    int wskip;                  /* weights to skip after each row of taps (those outside) */
    int wnext;                  /* ... and to the first used weight of the next channel */
    int right, down;            /* input distance to the next tap; from the end of a row of taps to the next row */
} nrv_dw_t;

/* All channels of one output pixel. One function without calls: it has to run from a small cache, and
 * neighbouring channels sit next to each other in x, so this order reuses every line that is loaded. */
NRV_FAST void nrv_dw_pixel(const nrv_dw_t *d, const int8_t *x, const int8_t *w, const int32_t *bias, const nrv_qp_t *qp, int C, int8_t *y)
{
    const int kh = d->kh, kw = d->kw, wskip = d->wskip, wnext = d->wnext, right = d->right, down = d->down;
    const int32_t in_zp = qp->in_zp, zp = qp->out_zp, lo = qp->act_min, hi = qp->act_max;
    const int32_t *M0 = qp->M0;
    const int8_t *shift = qp->shift;
    for (; C; C--, x++, w += wnext) {
        const int8_t *p = x;
        int32_t acc = *bias++;
        for (int j = kh; j; j--, p += down, w += wskip)
            for (int k = kw; k; k--, p += right)
                acc += (*p - in_zp) * *w++;
        *y++ = nrv_requant(acc, *M0++, *shift++, zp, lo, hi);
    }
}

void nrv_dwconv_s8(const int8_t *x, const nrv_conv_geo_t *g, const int8_t *W,
                   const int32_t *bias, const nrv_qp_t *qp, int8_t *y)
{
    const int C = g->in_c, IH = g->in_h, IW = g->in_w, kh = g->k_h, kw = g->k_w;
    nrv_dw_t d;
    d.right = g->d_w * C;
    for (int oy = 0; oy < g->out_h; oy++) {
        /* taps outside the input count as the zero point, i.e. contribute nothing: use only the taps
         * [ky0, ky1) x [kx0, kx1) */
        const int iy = oy * g->s_h - g->pad_t;
        int ky0 = 0, ky1 = kh;
        while (ky0 < kh && iy + ky0 * g->d_h < 0) ky0++;
        while (ky1 > ky0 && iy + (ky1 - 1) * g->d_h >= IH) ky1--;
        for (int ox = 0; ox < g->out_w; ox++, y += C) {
            const int ix = ox * g->s_w - g->pad_l;
            int kx0 = 0, kx1 = kw;
            while (kx0 < kw && ix + kx0 * g->d_w < 0) kx0++;
            while (kx1 > kx0 && ix + (kx1 - 1) * g->d_w >= IW) kx1--;
            d.kh = kx1 > kx0 ? ky1 - ky0 : 0;
            d.kw = kx1 - kx0;
            d.wskip = kw - d.kw;
            d.wnext = (kh - d.kh) * kw;
            d.down = g->d_h * IW * C - d.kw * d.right;
            nrv_dw_pixel(&d, x + ((ptrdiff_t)(iy + ky0 * g->d_h) * IW + ix + kx0 * g->d_w) * C, W + ky0 * kw + kx0, bias, qp, C, y);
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
                if (g->count_pad) {                    /* padding is the number 0, stored as the zero point */
                    const int all = g->k_h * g->k_w;
                    s += (all - n) * (int8_t)(g->count_pad >> 8);
                    n = all;
                }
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

/* The legacy 4x4 NPU backend lives in backend_npu_legacy.c (strong hook overrides). */
