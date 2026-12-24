/*
 * nrv.c - the easy functions of nrv.h, each written as one loop nest for the engine in nrv_core.c.
 * One table row per loop: { trip count, step in y, step in a, step in x }.
 */
#include "nrv.h"

/* functions with their own loops are worth -O2 even in a size-optimised program */
#if defined(__GNUC__) && !defined(__clang__) && !defined(__cplusplus)
#define FAST __attribute__((optimize("O2")))
#else
#define FAST
#endif

static int go(void *y, int ty, const void *a, int ta, const void *x, int tx, int nd, const nrv_loop_t *d)
{
    if (!y || !a || !x)
        return NRV_LIB_E_ARG;
    for (int i = 0; i < nd; i++)
        if (d[i].n < 0)
            return NRV_LIB_E_ARG;
    if (ty == NRV_NONE || ta == NRV_NONE || tx == NRV_NONE)
        return 0;                                      /* e.g. float: plain C */
    nrv_nest_t q;
    q.y = y; q.a = a; q.x = x; q.ty = (uint8_t)ty; q.ta = (uint8_t)ta; q.tx = (uint8_t)tx; q.add = 0; q.nd = (uint8_t)nd;
    for (int i = 0; i < nd; i++)
        q.d[i] = d[i];
    return nrv__go(&q);
}

int nrv__matmul(void *c, int tc, const void *a, int ta, const void *b, int tb, int m, int k, int n, int form)
{
    nrv_loop_t d[3] = { { m, n, k, 0 }, { n, 1, 0, 1 }, { k, 0, 1, n } };
    if (form == 1) { d[1].sx = k; d[2].sx = 1; }                       /* A * transpose(B) */
    if (form == 2) { d[0].sa = 1; d[2].sa = n; }                       /* transpose(X) * X */
    return go(c, tc, a, ta, b, tb, 3, d);
}

int nrv__matvec(void *y, int ty, const void *a, int ta, const void *x, int tx, int m, int k, int transposed)
{
    nrv_loop_t d[2] = { { m, 1, k, 0 }, { k, 0, 1, 1 } };
    if (transposed) { d[0] = (nrv_loop_t){ k, 1, 1, 0 }; d[1] = (nrv_loop_t){ m, 0, k, 1 }; }
    return go(y, ty, a, ta, x, tx, 2, d);
}

int nrv__slide(void *y, int ty, const void *h, int th, int nh, const void *x, int tx, int nout, int reversed)
{
    nrv_loop_t d[2] = { { nout, 1, 0, 1 }, { nh, 0, reversed ? -1 : 1, 1 } };
    if (nh < 1 || nout < 0)
        return NRV_LIB_E_ARG;
    if (reversed)
        h = (const char *)h + (nh - 1) * (th == NRV_I16 ? 2 : 1);
    return go(y, ty, h, th, x, tx, 2, d);
}

int nrv__filter2d(void *y, int ty, const void *k, int tk, int kh, int kw, const void *x, int tx, int h, int w)
{
    const nrv_loop_t d[4] = { { h - kh + 1, w - kw + 1, 0, w }, { w - kw + 1, 1, 0, 1 }, { kh, 0, kw, w }, { kw, 0, 1, 1 } };
    if (kh < 1 || kw < 1)
        return NRV_LIB_E_ARG;
    nrv__use_columns();
    return go(y, ty, k, tk, x, tx, 4, d);
}

/* first output index whose window starts inside, and the number of outputs whose window ends inside */
static void inside(int size, int k, int stride, int pad, int out, int *lo, int *hi)
{
    *lo = pad > 0 ? (pad + stride - 1) / stride : 0;
    *hi = size - k + pad < 0 ? 0 : (size - k + pad) / stride + 1;
    if (*hi > out) *hi = out;
    if (*lo > *hi) *lo = *hi;
}

int nrv__conv2d(void *y, int ty, const void *k, int tk, const void *x, int tx, const nrv_conv_t *g, int dw, nrv__box_t *b)
{
    if (!g || g->h < 1 || g->w < 1 || g->c_in < 1 || g->c_out < 1 || g->kh < 1 || g->kw < 1 || g->stride_h < 0 || g->stride_w < 0 ||
        g->pad_top < 0 || g->pad_left < 0 || g->pad_bottom < 0 || g->pad_right < 0 || (dw && g->c_in != g->c_out))
        return NRV_LIB_E_ARG;
    b->sh = g->stride_h ? g->stride_h : 1;
    b->sw = g->stride_w ? g->stride_w : 1;
    int fh = g->h + g->pad_top + g->pad_bottom - g->kh, fw = g->w + g->pad_left + g->pad_right - g->kw;
    if (fh < 0 || fw < 0)
        return NRV_LIB_E_ARG;
    b->oh = fh / b->sh + 1;
    b->ow = fw / b->sw + 1;
    inside(g->h, g->kh, b->sh, g->pad_top, b->oh, &b->y0, &b->y1);
    inside(g->w, g->kw, b->sw, g->pad_left, b->ow, &b->x0, &b->x1);
    /* the part of the output that never touches the padding; the frame around it is done in C */
    int ey = ty == NRV_Y64 ? 8 : 4, ex = tx == NRV_I16 ? 2 : 1, c = g->c_in, o = g->c_out;
    if (y) y = (char *)y + (b->y0 * b->ow + b->x0) * o * ey;
    if (x) x = (const char *)x + ((b->y0 * b->sh - g->pad_top) * g->w + b->x0 * b->sw - g->pad_left) * c * ex;
    nrv_loop_t d[6] = { { o, 1, g->kh * g->kw * c, 0 }, { b->y1 - b->y0, b->ow * o, 0, b->sh * g->w * c }, { b->x1 - b->x0, o, 0, b->sw * c },
                        { g->kh, 0, g->kw * c, g->w * c }, { g->kw, 0, c, c }, { c, 0, 1, 1 } };
    if (dw) {
        d[0].sa = g->kh * g->kw; d[0].sx = 1;
        d[3].sa = g->kw; d[4].sa = 1;
        d[5].n = 1;
    }
    return go(y, ty, k, tk, x, tx, 6, d);
}

/* ------------------------------------------------------------- fixed point */
static int16_t sat16(int64_t v) { return (int16_t)(v > 32767 ? 32767 : v < -32768 ? -32768 : v); }

FAST int nrv_fir_q15(int16_t *y, const int16_t *x, int nx, const int16_t *h, int nh)
{
    enum { N = 128 };                                  /* outputs at a time */
    static int64_t t[N];
    int n = nx - nh + 1, i = 0;
    nrv__use_split();
    if (!y || !x || !h || nh < 1 || n < 0)
        return NRV_LIB_E_ARG;
    for (; i < n; i += N) {
        int c = n - i < N ? n - i : N, r = nrv__slide(t, NRV_Y64, h, NRV_I16, nh, x + i, NRV_I16, c, 1);
        if (r < 0) return r;
        if (!r) break;
        for (int j = 0; j < c; j++) y[i + j] = sat16((t[j] + (1 << 14)) >> 15);
    }
    for (; i < n; i++) {                               /* no hardware, or not worth it */
        const int16_t *p = x + i + nh - 1;
        int64_t s = 1 << 14;
        for (int l = 0; l < nh; l++) s += h[l] * *p--;
        y[i] = sat16(s >> 15);
    }
    return NRV_LIB_OK;
}

FAST int nrv_matvec_q15(int16_t *y, const int16_t *A, const int16_t *x, int m, int k, int shift)
{
    enum { N = 32 };
    int64_t t[N], round = shift > 0 ? (int64_t)1 << (shift - 1) : 0;
    int i = 0;
    nrv__use_split();
    if (!y || !A || !x || m < 0 || k < 0 || shift < 0 || shift > 62)
        return NRV_LIB_E_ARG;
    for (; i < m; i += N, A += (size_t)N * (size_t)k) {
        int c = m - i < N ? m - i : N, r = nrv__matvec(t, NRV_Y64, A, NRV_I16, x, NRV_I16, c, k, 0);
        if (r < 0) return r;
        if (!r) break;
        for (int j = 0; j < c; j++) y[i + j] = sat16((t[j] + round) >> shift);
    }
    for (; i < m; i++, A += k) {
        int64_t s = round;
        for (int l = 0; l < k; l++) s += A[l] * x[l];
        y[i] = sat16(s >> shift);
    }
    return NRV_LIB_OK;
}

/* ------------------------------------------------------------------ search */
FAST void nrv_norms(int32_t *norm2, const int8_t *db, int count, int dim)
{
    for (int i = 0; i < count; i++) {
        int32_t s = 0;
        for (int j = 0; j < dim; j++, db++) s += *db * *db;
        norm2[i] = s;
    }
}

FAST int nrv_nearest(const int8_t *q, const int8_t *db, const int32_t *norm2, int count, int dim, int32_t *d2)
{
    int best = -1;
    int32_t bd = 0, qq = 0, t[64];
    if (!q || !db || !norm2 || count < 1 || dim < 1)
        return NRV_LIB_E_ARG;
    for (int j = 0; j < dim; j++) qq += q[j] * q[j];
    for (int i = 0; i < count; i += 64) {              /* |p - q|^2 = |p|^2 - 2 p.q + |q|^2 */
        int c = count - i < 64 ? count - i : 64, r = nrv_matvec(t, db + (size_t)i * (size_t)dim, q, c, dim);
        if (r < 0) return r;
        for (int j = 0; j < c; j++) {
            int32_t d = norm2[i + j] - 2 * t[j] + qq;
            if (best < 0 || d < bd) { best = i + j; bd = d; }
        }
    }
    if (d2) *d2 = bd;
    return best;
}

/* ------------------------------------------------------------------- float */
static float fabsmax(const float *p, int n)
{
    float m = 0;
    for (int i = 0; i < n; i++) { float v = p[i] < 0 ? -p[i] : p[i]; if (v > m) m = v; }
    return m;
}
/* one addition for both signs: no need to link the float subtraction too */
static int32_t nearest_int(float v) { float h = v < 0 ? -0.5f : 0.5f; return (int32_t)(v + h); }

int nrv_fmat_init(nrv_fmat_t *M, const float *A, int m, int k, void *buf)
{
    if (!M || !A || !buf || m < 1 || k < 1 || k > 60000 || ((uintptr_t)buf & 3u))
        return NRV_LIB_E_ARG;
    int kp = (k + 3) & ~3;
    M->m = m; M->k = k;
    M->scale = (float *)buf;                           /* one scale per row, then the rows (word aligned) */
    M->q = (int8_t *)(M->scale + m);
    M->coarsest = 0;
    for (int i = 0; i < m; i++, A += k) {
        float mx = fabsmax(A, k), s = mx > 0 ? mx / 127.0f : 1.0f, inv = 1.0f / s;
        M->scale[i] = s;
        if (s > M->coarsest) M->coarsest = s;
        for (int j = 0; j < kp; j++) M->q[i * kp + j] = (int8_t)(j < k ? nearest_int(A[j] * inv) : 0);
    }
    nrv_keep(M->q, (size_t)m * (size_t)kp);            /* the converted matrix may stay in the array */
    return NRV_LIB_OK;
}

FAST float nrv_fmatvec(const nrv_fmat_t *M, float *y, const float *x)
{
    enum { N = 128, R = 16 };                          /* pieces of x: small stack, and 128 * 127 * 32767 fits 32 bits */
    int16_t xq[N];
    int32_t t[R];
    int kp = (M->k + 3) & ~3;
    float mx = fabsmax(x, M->k), sx = mx > 0 ? mx / 32767.0f : 1.0f, inv = 1.0f / sx;
    nrv__use_split();
    for (int i = 0; i < M->m; i++) y[i] = 0;
    for (int j0 = 0; j0 < M->k; j0 += N) {
        int c = M->k - j0 < N ? M->k - j0 : N;
        for (int j = 0; j < c; j++) xq[j] = (int16_t)nearest_int(x[j0 + j] * inv);
        for (int i = 0; i < M->m; i += R) {
            int r = M->m - i < R ? M->m - i : R;
            const int8_t *q = M->q + i * kp + j0;
            const nrv_loop_t d[2] = { { r, 1, kp, 0 }, { c, 0, 1, 1 } };
            if (go(t, NRV_Y32, q, NRV_I8, xq, NRV_I16, 2, d) <= 0)
                for (int u = 0; u < r; u++, q += kp) {
                    int32_t v = 0;
                    for (int j = 0; j < c; j++) v += q[j] * xq[j];
                    t[u] = v;
                }
            for (int u = 0; u < r; u++) y[i + u] += (float)t[u] * (M->scale[i + u] * sx);
        }
    }
    /* |error| <= sum |x| * (half a step of A) + sum |A| * (half a step of x), plus float rounding */
    return (float)M->k * M->coarsest * (0.50018f * mx + 64.01f * sx);
}

/* ---------------------------------------------------------------- in words */
const char *nrv_strerror(int code)
{
    switch (code) {
    case NRV_LIB_OK: return "ok";
    case NRV_LIB_E_ARG: return "bad argument: a null pointer, a negative size, or a filter larger than its input";
    case NRV_LIB_E_OVERLAP: return "the output array overlaps an input array";
    case NRV_LIB_E_HW: return "the accelerator stopped answering; it is now switched off, call again";
    }
    return "unknown error";
}

#if defined(__riscv)
#include <nrv_print.h>                                 /* printf would add 2 to 6 KB to a small program */
static void say(const char *t) { nrv_print(t); }
static void say_n(uint32_t v, const char *t) { nrv_print_u32(v, 1); nrv_print(t); }
#else
#include <stdio.h>
static void say(const char *t) { fputs(t, stdout); }
static void say_n(uint32_t v, const char *t) { printf("%lu%s", (unsigned long)v, t); }
#endif

void nrv_explain(void)
{
    const nrv_info_t *i = nrv_last();
    const nrv_hw_t *h = nrv_hw();
    say("nrv: "); say_n(i->macs, " multiplications. ");
    if (i->where == NRV_ON_CPU) {
        say("Plain C: ");
        if (!h->has_array && !h->has_cfu) say("this machine has no array.\n");
        else if (i->seen) say("small job of a new shape; if it comes again, the array will be considered.\n");
        else if (!i->cpu_estimate) say("too small to be worth starting the array.\n");
        else say_n(i->cpu_estimate, " cycles predicted, moving the data to the array would take longer.\n");
        return;
    }
    say(i->where == NRV_ON_ARRAY ? "Systolic array: " : "Custom instruction: ");
    if (i->cycles) { say_n(i->cycles - i->planning, " cycles, plain C about "); say_n(i->cpu_estimate, "."); }
    if (i->planning) { say(" First call of this shape: "); say_n(i->planning, " more cycles to plan it."); }
    if (i->where == NRV_ON_ARRAY) {
        say(" "); say_n(h->n, " x "); say_n(h->n, " array, "); say_n(i->jobs, " runs, "); say_n(i->w_words, " + "); say_n(i->x_words, " words loaded.");
        if (i->shifted) { say(" Its rows hold "); say_n(i->shifted, " shifted copies of the filter, so each run gives as many outputs."); }
        else if (i->shared) say(" Neighbouring outputs share one loaded window.");
        if (i->swapped) say(" The second operand sits in the array.");
        if (i->resident) say(" The table was still loaded from last time.");
    }
    say("\n");
}
