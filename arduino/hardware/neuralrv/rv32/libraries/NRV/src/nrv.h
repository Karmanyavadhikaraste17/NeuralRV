/*
 * nrv.h - matrix, signal, image and search kernels in plain C, faster when an array is present.
 *
 *     #include <nrv.h>
 *     int8_t  A[16][64], x[64];
 *     int     y[16];
 *     nrv_matvec(y, A, x, 16, 64);          // y = A * x
 *
 * That is the whole interface: ordinary C arrays in, ordinary C arrays out. There is nothing to
 * initialise, allocate, align or free, and no word about the hardware. Every call
 *   - gives exactly the numbers the obvious C loops give,
 *   - runs on the systolic array when that is predicted to be faster, else runs those C loops,
 *   - compiles unchanged on a PC (where it always runs the C loops).
 *
 * Arrays: int8_t, uint8_t or int16_t in any mix (1-D or 2-D); results in int / int32_t or, when the
 * sums may exceed 32 bits, long long / int64_t. Other element types (int32_t, float ...) also work
 * but always run as plain C. Outputs must not overlap inputs. Return value: 0, or a negative
 * NRV_LIB_E_... code (nrv_strerror() explains it).
 *
 * Three optional hints:
 *   - declare tables that never change `const` (or nrv_keep() them): they may stay in the array;
 *   - nrv_explain() prints in words what the last call did and why;
 *   - nrv_check(1) recomputes every result in C and compares: nrv_check_errors() must stay 0.
 */
#ifndef NRV_H
#define NRV_H
#include "nrv_core.h"

#ifdef __cplusplus
extern "C" {
#endif
const char *nrv_strerror(int code);
void nrv_explain(void);                         /* a few plain sentences about the last call, on the console */

/* back ends of the macros below: 1 = done by hardware, 0 = run the loops, < 0 = error */
int nrv__matmul(void *c, int tc, const void *a, int ta, const void *b, int tb, int m, int k, int n, int form);
int nrv__matvec(void *y, int ty, const void *a, int ta, const void *x, int tx, int m, int k, int transposed);
int nrv__slide(void *y, int ty, const void *h, int th, int nh, const void *x, int tx, int nout, int reversed);
int nrv__filter2d(void *y, int ty, const void *k, int tk, int kh, int kw, const void *x, int tx, int h, int w);
typedef struct {
    int h, w, c_in, c_out;                      /* image: h x w pixels of c_in values; c_out filters */
    int kh, kw;                                 /* filter size */
    int stride_h, stride_w;                     /* 0 means 1 */
    int pad_top, pad_left, pad_bottom, pad_right;
    int pad_value;
} nrv_conv_t;
typedef struct { int oh, ow, y0, y1, x0, x1, sh, sw; } nrv__box_t;    /* output size; part without padding */
int nrv__conv2d(void *y, int ty, const void *k, int tk, const void *x, int tx, const nrv_conv_t *g, int depthwise, nrv__box_t *b);

/* ---------------------------------------------------- fixed-type helpers */
/* 16-bit fixed point (Q15) filter: y[i] = saturate((sum h[t] * x[i + nh - 1 - t] + round) >> 15),
 * nx - nh + 1 outputs. */
int nrv_fir_q15(int16_t *y, const int16_t *x, int nx, const int16_t *h, int nh);
/* y[i] = saturate((sum_k A[i][k] * x[k] + round) >> shift) */
int nrv_matvec_q15(int16_t *y, const int16_t *A, const int16_t *x, int m, int k, int shift);

/* float matrix x vector without an FPU: the matrix is converted once (buf: nrv_fmat_bytes(m, k)
 * bytes), then every product runs in integers. nrv_fmatvec() returns a bound: no output differs
 * from the exact real result by more than this. When buf is never used for anything else, nrv_keep(M.q, ...)
 * lets the matrix stay in the array. */
typedef struct { int m, k; int8_t *q; float *scale, coarsest; } nrv_fmat_t;
#define nrv_fmat_bytes(m, k) ((size_t)(m) * (((size_t)(k) + 3u) & ~(size_t)3u) + (size_t)(m) * sizeof(float))
int   nrv_fmat_init(nrv_fmat_t *M, const float *A, int m, int k, void *buf);
float nrv_fmatvec(const nrv_fmat_t *M, float *y, const float *x);

/* index of the row of db (count x dim) closest to q; *d2 (may be NULL) = squared distance.
 * norm2[i] = sum of squares of row i, computed once with nrv_norms(). */
void nrv_norms(int32_t *norm2, const int8_t *db, int count, int dim);
int  nrv_nearest(const int8_t *q, const int8_t *db, const int32_t *norm2, int count, int dim, int32_t *d2);
#ifdef __cplusplus
}
#endif

/* ======================================================== the loops themselves
 * T = type of the output. These are the reference: the array must give the same numbers. */
/* constant condition: programs without such types do not contain the splitting code */
#define NRV__LINK(ta, tx) do { if ((int)(ta) != 0 && (int)(tx) != 0 && ((int)(ta) != NRV_I8 || (int)(tx) == NRV_I16)) nrv__use_split(); } while (0)
/* one product as T. nrv_sm: both elements are 8-bit or int16_t, so int is enough (64-bit products are slow on RV32) */
#define NRV__MUL(T, p, q) (nrv_sm ? (T)((int)(p) * (int)(q)) : (T)(p) * (T)(q))
#define NRV__L_MATMUL(T, c, a, b, m, k, n, rb, cb) \
    for (int i_ = 0; i_ < (m); i_++) for (int j_ = 0; j_ < (n); j_++) { \
        T s_ = 0; for (int l_ = 0; l_ < (k); l_++) s_ += NRV__MUL(T, (a)[i_ * (k) + l_], (b)[l_ * (rb) + j_ * (cb)]); \
        (c)[i_ * (n) + j_] = s_; }
#define NRV__L_MATVEC(T, y, a, x, m, k, ra, ca) \
    for (int i_ = 0; i_ < (m); i_++) { \
        T s_ = 0; for (int l_ = 0; l_ < (k); l_++) s_ += NRV__MUL(T, (a)[i_ * (ra) + l_ * (ca)], (x)[l_]); \
        (y)[i_] = s_; }
#define NRV__L_GRAM(T, c, x, n, k) \
    for (int i_ = 0; i_ < (k); i_++) for (int j_ = 0; j_ < (k); j_++) { \
        T s_ = 0; for (int l_ = 0; l_ < (n); l_++) s_ += NRV__MUL(T, (x)[l_ * (k) + i_], (x)[l_ * (k) + j_]); \
        (c)[i_ * (k) + j_] = s_; }
#define NRV__L_SLIDE(T, y, h, nh, x, nout, rev) \
    for (int i_ = 0; i_ < (nout); i_++) { \
        T s_ = 0; for (int l_ = 0; l_ < (nh); l_++) s_ += NRV__MUL(T, (h)[(rev) ? (nh) - 1 - l_ : l_], (x)[i_ + l_]); \
        (y)[i_] = s_; }
#define NRV__L_EDGES(T, y, a, na, b, nb) /* the two ends of a full product, nb <= na */ \
    for (int i_ = 0; i_ < (na) + (nb) - 1; i_++) { \
        if (i_ >= (nb) - 1 && i_ < (na)) { i_ = (na) - 1; continue; } \
        T s_ = 0; for (int l_ = i_ < (na) ? 0 : i_ - (na) + 1; l_ <= i_ && l_ < (nb); l_++) s_ += NRV__MUL(T, (b)[l_], (a)[i_ - l_]); \
        (y)[i_] = s_; }
#define NRV__L_FILTER(T, y, k, kh, kw, x, h, w) \
    for (int r_ = 0; r_ + (kh) <= (h); r_++) for (int q_ = 0; q_ + (kw) <= (w); q_++) { \
        T s_ = 0; for (int i_ = 0; i_ < (kh); i_++) for (int l_ = 0; l_ < (kw); l_++) \
            s_ += NRV__MUL(T, (k)[i_ * (kw) + l_], (x)[(r_ + i_) * (w) + q_ + l_]); \
        (y)[r_ * ((w) - (kw) + 1) + q_] = s_; }
#define NRV__L_CONV(T, y, k, x, g, bx, done, dw) \
    for (int r_ = 0; r_ < (bx).oh; r_++) for (int q_ = 0; q_ < (bx).ow; q_++) { \
        if ((done) && r_ >= (bx).y0 && r_ < (bx).y1 && q_ == (bx).x0 && (bx).x1 > (bx).x0) { q_ = (bx).x1 - 1; continue; } \
        for (int o_ = 0; o_ < (g)->c_out; o_++) { \
            T s_ = 0; \
            for (int i_ = 0; i_ < (g)->kh; i_++) for (int l_ = 0; l_ < (g)->kw; l_++) { \
                int u_ = r_ * (bx).sh - (g)->pad_top + i_, v_ = q_ * (bx).sw - (g)->pad_left + l_; \
                int in_ = u_ >= 0 && u_ < (g)->h && v_ >= 0 && v_ < (g)->w; \
                for (int e_ = (dw) ? o_ : 0; e_ < ((dw) ? o_ + 1 : (g)->c_in); e_++) \
                { \
                    size_t f_ = (size_t)((dw) ? o_ * (g)->kh * (g)->kw + i_ * (g)->kw + l_ : ((o_ * (g)->kh + i_) * (g)->kw + l_) * (g)->c_in + e_); \
                    s_ += in_ ? NRV__MUL(T, (k)[f_], (x)[(u_ * (g)->w + v_) * (g)->c_in + e_]) : (T)(k)[f_] * (T)(g)->pad_value; \
                } \
            } \
            (y)[(r_ * (bx).ow + q_) * (g)->c_out + o_] = s_; } }

#ifndef __cplusplus
/* ============================================================== C interface */
/* element type code and element pointer of a 1-D or 2-D array / pointer */
#define NRV__CHAR ((char)-1 < 0 ? NRV_I8 : NRV_U8)
#define NRV__T(A) _Generic((A)[0], signed char: NRV_I8, signed char *: NRV_I8, const signed char *: NRV_I8, \
    unsigned char: NRV_U8, unsigned char *: NRV_U8, const unsigned char *: NRV_U8, char: NRV__CHAR, char *: NRV__CHAR, const char *: NRV__CHAR, \
    short: NRV_I16, short *: NRV_I16, const short *: NRV_I16, default: NRV_NONE)
#define NRV__TY(Y) _Generic((Y)[0], int: NRV_Y32, int *: NRV_Y32, long: (sizeof(long) == 8 ? NRV_Y64 : NRV_Y32), \
    long *: (sizeof(long) == 8 ? NRV_Y64 : NRV_Y32), long long: NRV_Y64, long long *: NRV_Y64, default: NRV_NONE)
#define NRV__C2(T) T *: (const T *)0, const T *: (const T *)0
#define NRV__P(A) ((__typeof__(_Generic((A)[0], NRV__C2(signed char), NRV__C2(unsigned char), NRV__C2(char), NRV__C2(short), \
    NRV__C2(int), NRV__C2(long), NRV__C2(long long), NRV__C2(float), NRV__C2(double), default: &(A)[0])))(const void *)(A))
#define NRV__PY(Y) ((__typeof__(_Generic((Y)[0], int *: (int *)0, long *: (long *)0, long long *: (long long *)0, \
    float *: (float *)0, double *: (double *)0, default: &(Y)[0])))(void *)(Y))
#define NRV__3(Y, A, X) \
    __typeof__(NRV__PY(Y)) nrv_y = NRV__PY(Y); __typeof__(NRV__P(A)) nrv_a = NRV__P(A); __typeof__(NRV__P(X)) nrv_x = NRV__P(X); \
    const int nrv_ty = NRV__TY(Y), nrv_ta = NRV__T(A), nrv_tx = NRV__T(X), nrv_sm = nrv_ta && nrv_tx; int nrv_r; NRV__LINK(nrv_ta, nrv_tx)
#define NRV__OUT __typeof__(nrv_y[0] + 0)
#define NRV__END nrv_r < 0 ? nrv_r : NRV_LIB_OK

/* C[m][n] = A[m][k] * B[k][n] */
#define nrv_matmul(C, A, B, m, k, n) __extension__({ NRV__3(C, A, B); const int nrv_1 = (m), nrv_2 = (k), nrv_3 = (n); \
    nrv_r = nrv__matmul(nrv_y, nrv_ty, nrv_a, nrv_ta, nrv_x, nrv_tx, nrv_1, nrv_2, nrv_3, 0); \
    if (!nrv_r) { NRV__L_MATMUL(NRV__OUT, nrv_y, nrv_a, nrv_x, nrv_1, nrv_2, nrv_3, nrv_3, 1) } NRV__END; })
/* C[m][n] = A[m][k] * transpose(B[n][k]): dot products of every row of A with every row of B */
#define nrv_matmul_t(C, A, B, m, k, n) __extension__({ NRV__3(C, A, B); const int nrv_1 = (m), nrv_2 = (k), nrv_3 = (n); \
    nrv_r = nrv__matmul(nrv_y, nrv_ty, nrv_a, nrv_ta, nrv_x, nrv_tx, nrv_1, nrv_2, nrv_3, 1); \
    if (!nrv_r) { NRV__L_MATMUL(NRV__OUT, nrv_y, nrv_a, nrv_x, nrv_1, nrv_2, nrv_3, 1, nrv_2) } NRV__END; })
/* y[m] = A[m][k] * x[k] */
#define nrv_matvec(Y, A, X, m, k) __extension__({ NRV__3(Y, A, X); const int nrv_1 = (m), nrv_2 = (k); \
    nrv_r = nrv__matvec(nrv_y, nrv_ty, nrv_a, nrv_ta, nrv_x, nrv_tx, nrv_1, nrv_2, 0); \
    if (!nrv_r) { NRV__L_MATVEC(NRV__OUT, nrv_y, nrv_a, nrv_x, nrv_1, nrv_2, nrv_2, 1) } NRV__END; })
/* y[k] = transpose(A[m][k]) * x[m] */
#define nrv_matvec_t(Y, A, X, m, k) __extension__({ NRV__3(Y, A, X); const int nrv_1 = (m), nrv_2 = (k); \
    nrv_r = nrv__matvec(nrv_y, nrv_ty, nrv_a, nrv_ta, nrv_x, nrv_tx, nrv_1, nrv_2, 1); \
    if (!nrv_r) { NRV__L_MATVEC(NRV__OUT, nrv_y, nrv_a, nrv_x, nrv_2, nrv_1, 1, nrv_2) } NRV__END; })
/* every block of k samples times the same matrix T[u][k]: y[b][u] = sum T[u][k] * x[b][k] (DCT, DFT, Haar, rotation ...) */
#define nrv_transform(Y, T, X, blocks, u, k) nrv_matmul_t(Y, X, T, blocks, k, u)
/* C[k][k] = transpose(X[n][k]) * X: Gram / covariance / autocorrelation matrix */
#define nrv_gram(C, X, n, k) __extension__({ NRV__3(C, X, X); const int nrv_1 = (n), nrv_2 = (k); \
    nrv_r = nrv__matmul(nrv_y, nrv_ty, nrv_a, nrv_ta, nrv_x, nrv_tx, nrv_2, nrv_1, nrv_2, 2); \
    if (!nrv_r) { NRV__L_GRAM(NRV__OUT, nrv_y, nrv_a, nrv_1, nrv_2) } NRV__END; })
/* FIR filter: y[i] = sum_t h[t] * x[i + nh - 1 - t], for the nx - nh + 1 places where h fits */
#define nrv_fir(Y, X, nx, H, nh) NRV__SLIDE(Y, X, nx, H, nh, 1)
/* correlation: y[i] = sum_t h[t] * x[i + t], nx - nh + 1 outputs */
#define nrv_correlate(Y, X, nx, H, nh) NRV__SLIDE(Y, X, nx, H, nh, 0)
#define NRV__SLIDE(Y, X, nx, H, nh, rev) __extension__({ NRV__3(Y, H, X); const int nrv_1 = (nh), nrv_2 = (nx) - nrv_1 + 1; \
    nrv_r = nrv__slide(nrv_y, nrv_ty, nrv_a, nrv_ta, nrv_1, nrv_x, nrv_tx, nrv_2, rev); \
    if (!nrv_r) { NRV__L_SLIDE(NRV__OUT, nrv_y, nrv_a, nrv_1, nrv_x, nrv_2, rev) } NRV__END; })
/* full convolution = product of two polynomials: na + nb - 1 outputs, nb <= na */
#define nrv_convolve(Y, A, na, B, nb) __extension__({ NRV__3(Y, B, A); const int nrv_1 = (nb), nrv_2 = (na); \
    nrv_r = nrv_1 < 1 || nrv_1 > nrv_2 ? NRV_LIB_E_ARG : nrv__slide(nrv_y + nrv_1 - 1, nrv_ty, nrv_a, nrv_ta, nrv_1, nrv_x, nrv_tx, nrv_2 - nrv_1 + 1, 1); \
    if (!nrv_r) { NRV__L_SLIDE(NRV__OUT, nrv_y + nrv_1 - 1, nrv_a, nrv_1, nrv_x, nrv_2 - nrv_1 + 1, 1) } \
    if (nrv_r >= 0) { NRV__L_EDGES(NRV__OUT, nrv_y, nrv_x, nrv_2, nrv_a, nrv_1) } NRV__END; })
/* 2-D filter of a grey image (h x w) with a kh x kw kernel: (h - kh + 1) x (w - kw + 1) outputs */
#define nrv_filter2d(Y, X, h, w, K, kh, kw) __extension__({ NRV__3(Y, K, X); const int nrv_1 = (h), nrv_2 = (w), nrv_3 = (kh), nrv_4 = (kw); \
    nrv_r = nrv__filter2d(nrv_y, nrv_ty, nrv_a, nrv_ta, nrv_3, nrv_4, nrv_x, nrv_tx, nrv_1, nrv_2); \
    if (!nrv_r) { NRV__L_FILTER(NRV__OUT, nrv_y, nrv_a, nrv_3, nrv_4, nrv_x, nrv_1, nrv_2) } NRV__END; })
/* neural-network style convolution. x[h][w][c_in], K[c_out][kh][kw][c_in] -> y[oh][ow][c_out] */
#define nrv_conv2d(Y, X, K, geo) NRV__CONV(Y, X, K, geo, 0)
/* one filter per channel: K[c][kh][kw], c_out = c_in = c */
#define nrv_depthwise2d(Y, X, K, geo) NRV__CONV(Y, X, K, geo, 1)
#define NRV__CONV(Y, X, K, geo, dw) __extension__({ NRV__3(Y, K, X); const nrv_conv_t *nrv_g = (geo); nrv__box_t nrv_b; \
    nrv_r = nrv__conv2d(nrv_y, nrv_ty, nrv_a, nrv_ta, nrv_x, nrv_tx, nrv_g, dw, &nrv_b); \
    if (nrv_r >= 0) { NRV__L_CONV(NRV__OUT, nrv_y, nrv_a, nrv_x, nrv_g, nrv_b, nrv_r, dw) } NRV__END; })

#else
/* ============================================================ C++ interface (Arduino) */
namespace nrv_detail {
template <class T> struct code { enum { v = NRV_NONE }; };
template <> struct code<signed char> { enum { v = NRV_I8 }; };
template <> struct code<unsigned char> { enum { v = NRV_U8 }; };
template <> struct code<char> { enum { v = ((char)-1 < 0) ? NRV_I8 : NRV_U8 }; };
template <> struct code<short> { enum { v = NRV_I16 }; };
template <class T> struct ycode { enum { v = NRV_NONE }; };
template <> struct ycode<int> { enum { v = NRV_Y32 }; };
template <> struct ycode<long> { enum { v = sizeof(long) == 8 ? NRV_Y64 : NRV_Y32 }; };
template <> struct ycode<long long> { enum { v = NRV_Y64 }; };
template <class T> T *flat(T *p) { return p; }
template <class T, size_t N> T *flat(T (*p)[N]) { return *p; }

template <class Y, class A, class B> int matmul(Y *c, const A *a, const B *b, int m, int k, int n, int form)
{
    const int nrv_sm = (int)code<A>::v * (int)code<B>::v; NRV__LINK(code<A>::v, code<B>::v);
    int r = nrv__matmul(c, ycode<Y>::v, a, code<A>::v, b, code<B>::v, m, k, n, form);
    if (!r && !form) { NRV__L_MATMUL(Y, c, a, b, m, k, n, n, 1) }
    else if (!r) { NRV__L_MATMUL(Y, c, a, b, m, k, n, 1, k) }
    return r < 0 ? r : NRV_LIB_OK;
}
template <class Y, class A, class X> int matvec(Y *y, const A *a, const X *x, int m, int k, int t)
{
    const int nrv_sm = (int)code<A>::v * (int)code<X>::v; NRV__LINK(code<A>::v, code<X>::v);
    int r = nrv__matvec(y, ycode<Y>::v, a, code<A>::v, x, code<X>::v, m, k, t);
    if (!r && !t) { NRV__L_MATVEC(Y, y, a, x, m, k, k, 1) }
    else if (!r) { NRV__L_MATVEC(Y, y, a, x, k, m, 1, k) }
    return r < 0 ? r : NRV_LIB_OK;
}
template <class Y, class X> int gram(Y *c, const X *x, int n, int k)
{
    const int nrv_sm = (int)code<X>::v * (int)code<X>::v; NRV__LINK(code<X>::v, code<X>::v);
    int r = nrv__matmul(c, ycode<Y>::v, x, code<X>::v, x, code<X>::v, k, n, k, 2);
    if (!r) { NRV__L_GRAM(Y, c, x, n, k) }
    return r < 0 ? r : NRV_LIB_OK;
}
template <class Y, class H, class X> int slide(Y *y, const X *x, int nx, const H *h, int nh, int rev)
{
    const int nrv_sm = (int)code<H>::v * (int)code<X>::v; NRV__LINK(code<H>::v, code<X>::v);
    int n = nx - nh + 1, r = nrv__slide(y, ycode<Y>::v, h, code<H>::v, nh, x, code<X>::v, n, rev);
    if (!r) { NRV__L_SLIDE(Y, y, h, nh, x, n, rev) }
    return r < 0 ? r : NRV_LIB_OK;
}
template <class Y, class K, class X> int filter2d(Y *y, const X *x, int h, int w, const K *k, int kh, int kw)
{
    const int nrv_sm = (int)code<K>::v * (int)code<X>::v; NRV__LINK(code<K>::v, code<X>::v);
    int r = nrv__filter2d(y, ycode<Y>::v, k, code<K>::v, kh, kw, x, code<X>::v, h, w);
    if (!r) { NRV__L_FILTER(Y, y, k, kh, kw, x, h, w) }
    return r < 0 ? r : NRV_LIB_OK;
}
template <class Y, class K, class X> int conv(Y *y, const X *x, const K *k, const nrv_conv_t *g, int dw)
{
    const int nrv_sm = (int)code<K>::v * (int)code<X>::v; NRV__LINK(code<K>::v, code<X>::v);
    nrv__box_t b;
    int r = nrv__conv2d(y, ycode<Y>::v, k, code<K>::v, x, code<X>::v, g, dw, &b);
    if (r >= 0) { NRV__L_CONV(Y, y, k, x, g, b, r, dw) }
    return r < 0 ? r : NRV_LIB_OK;
}
template <class Y, class A, class B> int convolve(Y *y, const A *a, int na, const B *b, int nb)
{
    const int nrv_sm = (int)code<A>::v * (int)code<B>::v; NRV__LINK(code<A>::v, code<B>::v);
    if (nb < 1 || nb > na) return NRV_LIB_E_ARG;
    int r = slide(y + nb - 1, a, na, b, nb, 1);
    if (!r) { NRV__L_EDGES(Y, y, a, na, b, nb) }
    return r;
}
} /* namespace nrv_detail */
#define nrv_matmul(C, A, B, m, k, n)   nrv_detail::matmul(nrv_detail::flat(C), nrv_detail::flat(A), nrv_detail::flat(B), m, k, n, 0)
#define nrv_matmul_t(C, A, B, m, k, n) nrv_detail::matmul(nrv_detail::flat(C), nrv_detail::flat(A), nrv_detail::flat(B), m, k, n, 1)
#define nrv_transform(Y, T, X, blocks, u, k) nrv_matmul_t(Y, X, T, blocks, k, u)
#define nrv_matvec(Y, A, X, m, k)      nrv_detail::matvec(nrv_detail::flat(Y), nrv_detail::flat(A), nrv_detail::flat(X), m, k, 0)
#define nrv_matvec_t(Y, A, X, m, k)    nrv_detail::matvec(nrv_detail::flat(Y), nrv_detail::flat(A), nrv_detail::flat(X), m, k, 1)
#define nrv_gram(C, X, n, k)           nrv_detail::gram(nrv_detail::flat(C), nrv_detail::flat(X), n, k)
#define nrv_fir(Y, X, nx, H, nh)       nrv_detail::slide(nrv_detail::flat(Y), nrv_detail::flat(X), nx, nrv_detail::flat(H), nh, 1)
#define nrv_correlate(Y, X, nx, H, nh) nrv_detail::slide(nrv_detail::flat(Y), nrv_detail::flat(X), nx, nrv_detail::flat(H), nh, 0)
#define nrv_convolve(Y, A, na, B, nb)  nrv_detail::convolve(nrv_detail::flat(Y), nrv_detail::flat(A), na, nrv_detail::flat(B), nb)
#define nrv_filter2d(Y, X, h, w, K, kh, kw) nrv_detail::filter2d(nrv_detail::flat(Y), nrv_detail::flat(X), h, w, nrv_detail::flat(K), kh, kw)
#define nrv_conv2d(Y, X, K, geo)       nrv_detail::conv(nrv_detail::flat(Y), nrv_detail::flat(X), nrv_detail::flat(K), geo, 0)
#define nrv_depthwise2d(Y, X, K, geo)  nrv_detail::conv(nrv_detail::flat(Y), nrv_detail::flat(X), nrv_detail::flat(K), geo, 1)
#endif
#endif
