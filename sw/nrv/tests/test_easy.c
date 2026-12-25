/* Every function of nrv.h against independently written loops, all element types, many sizes, on
 * several arrays and on plain C. Compiles as C and as C++ (the Arduino interface). */
#include "mock_hw.h"
#include "../nrv.h"
#include <math.h>

static uint64_t rs = 1234567891234567ull;
static uint32_t rnd(void) { rs ^= rs << 13; rs ^= rs >> 7; rs ^= rs << 17; return (uint32_t)(rs >> 11); }
static int ri(int lo, int hi) { return lo + (int)(rnd() % (uint32_t)(hi - lo + 1)); }
static int fails, checks;
static unsigned long hw_calls;
#define CHECK(cond, name) do { checks++; hw_calls += nrv_last()->where != NRV_ON_CPU; \
        if (!(cond)) { if (fails++ < 10) printf("FAIL %s (line %d, where=%d)\n", name, __LINE__, nrv_last()->where); } } while (0)
#define FILL(p, n) do { for (int f_ = 0; f_ < (int)(n); f_++) (p)[f_] = (__typeof__((p)[0]))rnd(); } while (0)
#define MAXN 20000
#ifdef __cplusplus
extern "C" {
#endif

/* one round for one combination of element types */
#define ROUND(NAME, TA, TX, TY) \
static void NAME(void) \
{ \
    static TA a[MAXN]; static TX x[MAXN]; static TY y[MAXN], r[MAXN]; \
    FILL(a, MAXN); FILL(x, MAXN); \
    int m = ri(1, 24), k = ri(1, 90), n = ri(1, 24), e = 0; \
    if (rnd() % 3 == 0) k &= ~3, k += 4; \
    CHECK(nrv_matmul(y, a, x, m, k, n) == 0, "matmul rc"); \
    for (int i = 0; i < m; i++) for (int j = 0; j < n; j++) { TY s = 0; for (int l = 0; l < k; l++) s += (TY)a[i * k + l] * x[l * n + j]; e += y[i * n + j] != s; } \
    CHECK(!e, #NAME " matmul"); \
    CHECK(nrv_matmul_t(y, a, x, m, k, n) == 0, "matmul_t rc"); \
    for (int i = 0; i < m; i++) for (int j = 0; j < n; j++) { TY s = 0; for (int l = 0; l < k; l++) s += (TY)a[i * k + l] * x[j * k + l]; e += y[i * n + j] != s; } \
    CHECK(!e, #NAME " matmul_t"); \
    nrv_matvec(y, a, x, m, k); \
    for (int i = 0; i < m; i++) { TY s = 0; for (int l = 0; l < k; l++) s += (TY)a[i * k + l] * x[l]; e += y[i] != s; } \
    CHECK(!e, #NAME " matvec"); \
    nrv_matvec_t(y, a, x, m, k); \
    for (int l = 0; l < k; l++) { TY s = 0; for (int i = 0; i < m; i++) s += (TY)a[i * k + l] * x[i]; e += y[l] != s; } \
    CHECK(!e, #NAME " matvec_t"); \
    nrv_transform(y, a, x, n, m, k); \
    for (int b = 0; b < n; b++) for (int u = 0; u < m; u++) { TY s = 0; for (int l = 0; l < k; l++) s += (TY)a[u * k + l] * x[b * k + l]; e += y[b * m + u] != s; } \
    CHECK(!e, #NAME " transform"); \
    nrv_gram(y, x, k, n); \
    for (int i = 0; i < n; i++) for (int j = 0; j < n; j++) { TY s = 0; for (int l = 0; l < k; l++) s += (TY)x[l * n + i] * x[l * n + j]; e += y[i * n + j] != s; } \
    CHECK(!e, #NAME " gram"); \
    int nh = ri(1, 70), nx = nh + ri(0, 400); \
    nrv_fir(y, x, nx, a, nh); \
    for (int i = 0; i < nx - nh + 1; i++) { TY s = 0; for (int t = 0; t < nh; t++) s += (TY)a[t] * x[i + nh - 1 - t]; e += y[i] != s; } \
    CHECK(!e, #NAME " fir"); \
    nrv_correlate(y, x, nx, a, nh); \
    for (int i = 0; i < nx - nh + 1; i++) { TY s = 0; for (int t = 0; t < nh; t++) s += (TY)a[t] * x[i + t]; e += y[i] != s; } \
    CHECK(!e, #NAME " correlate"); \
    CHECK(nrv_convolve(y, x, nx, a, nh) == 0, "convolve rc"); \
    memset(r, 0, sizeof r); \
    for (int i = 0; i < nx; i++) for (int t = 0; t < nh; t++) r[i + t] += (TY)a[t] * x[i]; \
    for (int i = 0; i < nx + nh - 1; i++) e += y[i] != r[i]; \
    CHECK(!e, #NAME " convolve"); \
    int kh = ri(1, 7), kw = ri(1, 7), h = kh + ri(0, 20), w = kw + ri(0, 30); \
    if (rnd() & 1) w = (w + 3) & ~3; \
    CHECK(nrv_filter2d(y, x, h, w, a, kh, kw) == 0, "filter2d rc"); \
    for (int i = 0; i + kh <= h; i++) for (int j = 0; j + kw <= w; j++) { TY s = 0; \
        for (int u = 0; u < kh; u++) for (int v = 0; v < kw; v++) s += (TY)a[u * kw + v] * x[(i + u) * w + j + v]; \
        e += y[i * (w - kw + 1) + j] != s; } \
    CHECK(!e, #NAME " filter2d"); \
    for (int dw = 0; dw < 2; dw++) { \
        nrv_conv_t g; memset(&g, 0, sizeof g); \
        g.h = ri(1, 12); g.w = ri(1, 14); g.c_in = ri(1, 9); g.c_out = dw ? g.c_in : ri(1, 10); g.kh = ri(1, 5); g.kw = ri(1, 5); \
        g.stride_h = ri(0, 3); g.stride_w = ri(0, 3); g.pad_top = ri(0, 3); g.pad_left = ri(0, 3); g.pad_bottom = ri(0, 3); g.pad_right = ri(0, 3); \
        g.pad_value = rnd() % 2 ? 0 : ri(0, 100); \
        int fh = g.h + g.pad_top + g.pad_bottom - g.kh, fw = g.w + g.pad_left + g.pad_right - g.kw; \
        int rc = dw ? nrv_depthwise2d(y, x, a, &g) : nrv_conv2d(y, x, a, &g); \
        if (fh < 0 || fw < 0) { CHECK(rc == NRV_LIB_E_ARG, "conv too large"); continue; } \
        CHECK(rc == 0, "conv rc"); \
        int sh = g.stride_h ? g.stride_h : 1, sw = g.stride_w ? g.stride_w : 1, oh = fh / sh + 1, ow = fw / sw + 1; \
        for (int i = 0; i < oh; i++) for (int j = 0; j < ow; j++) for (int o = 0; o < g.c_out; o++) { TY s = 0; \
            for (int u = 0; u < g.kh; u++) for (int v = 0; v < g.kw; v++) for (int c = 0; c < (dw ? 1 : g.c_in); c++) { \
                int yy = i * sh + u - g.pad_top, xx = j * sw + v - g.pad_left, ci = dw ? o : c; \
                TY pv = yy < 0 || xx < 0 || yy >= g.h || xx >= g.w ? (TY)g.pad_value : (TY)x[(yy * g.w + xx) * g.c_in + ci]; \
                s += pv * (TY)(dw ? a[(o * g.kh + u) * g.kw + v] : a[((o * g.kh + u) * g.kw + v) * g.c_in + c]); } \
            e += y[(i * ow + j) * g.c_out + o] != s; } \
        CHECK(!e, dw ? #NAME " depthwise2d" : #NAME " conv2d"); \
    } \
}
ROUND(r_i8_i8, int8_t, int8_t, int32_t)
ROUND(r_i8_u8, int8_t, uint8_t, int)
ROUND(r_u8_i8, uint8_t, int8_t, int32_t)
ROUND(r_u8_u8, uint8_t, uint8_t, int32_t)
ROUND(r_i8_i16, int8_t, int16_t, int64_t)
ROUND(r_i16_i8, int16_t, int8_t, int64_t)
ROUND(r_i16_i16, int16_t, int16_t, int64_t)
ROUND(r_i16_u8, int16_t, uint8_t, long long)
ROUND(r_i16_u16, int16_t, uint16_t, int64_t)         /* uint16_t input: always plain C */

static void special(void)
{
    /* 2-D arrays, const arrays, plain char, overlap, errors */
    static int8_t A[12][40], B[40][9]; static const int8_t T[4][4] = { { 1, 1, 1, 1 }, { 1, -1, 1, -1 }, { 1, 1, -1, -1 }, { 1, -1, -1, 1 } };
    static int C[12][9]; char text[64]; int e = 0, y[64];
    FILL(&A[0][0], sizeof A); FILL(&B[0][0], sizeof B);
    nrv_matmul(C, A, B, 12, 40, 9);
    for (int i = 0; i < 12; i++) for (int j = 0; j < 9; j++) { int s = 0; for (int l = 0; l < 40; l++) s += A[i][l] * B[l][j]; e += s != C[i][j]; }
    CHECK(!e, "2-D arrays");
    FILL(text, 64);
    nrv_transform(y, T, text, 16, 4, 4);
    for (int b = 0; b < 16; b++) for (int u = 0; u < 4; u++) { int s = 0; for (int l = 0; l < 4; l++) s += T[u][l] * text[4 * b + l]; e += s != y[4 * b + u]; }
    CHECK(!e, "const 2-D matrix, char data");
    static int32_t big[4096]; FILL(big, 4096);
    CHECK(nrv_matvec(big, (int8_t *)big, (int8_t *)big + 8192, 32, 64) == NRV_LIB_E_OVERLAP || !nrv_hw()->has_array, "overlap");
    CHECK(nrv_fir(y, &A[0][0], 3, &B[0][0], 5) < 0, "filter longer than input");
    static float fa[600], fx[30], fy[20]; static double dy[20];
    for (int i = 0; i < 600; i++) fa[i] = (float)ri(-1000, 1000) / 300.0f;
    for (int i = 0; i < 30; i++) fx[i] = (float)ri(-1000, 1000) / 77.0f;
    nrv_matvec(dy, fa, fx, 20, 30);                 /* float in, double out: plain C, still correct */
    for (int i = 0; i < 20; i++) { double s = 0; for (int l = 0; l < 30; l++) s += (double)fa[i * 30 + l] * (double)fx[l]; e += fabs(s - dy[i]) > 1e-9; }
    CHECK(!e, "double matvec");
    static uint32_t buf[600]; nrv_fmat_t M;
    CHECK(nrv_fmat_bytes(20, 30) <= sizeof buf && nrv_fmat_init(&M, fa, 20, 30, buf) == 0, "fmat_init");
    float bound = nrv_fmatvec(&M, fy, fx); double worst = 0, size = 0;
    for (int i = 0; i < 20; i++) { double d = fabs(dy[i] - (double)fy[i]); if (d > worst) worst = d; if (fabs(dy[i]) > size) size = fabs(dy[i]); }
    CHECK(worst <= (double)bound && (double)bound < 0.2 * size + 1e9, "float bound holds");
    CHECK(worst < 0.02 * size, "float accuracy 2 %");
    {                                                  /* the buffer of a float matrix is ordinary memory afterwards */
        int8_t *w = (int8_t *)buf + 64, b8[48]; int32_t r[12]; int wrong = 0;
        for (int frame = 0; frame < 5; frame++) {
            FILL(w, 12 * 48); FILL(b8, 48);
            nrv_matvec(r, w, b8, 12, 48);
            for (int i = 0; i < 12; i++) { int32_t s = 0; for (int l = 0; l < 48; l++) s += w[48 * i + l] * b8[l]; wrong += s != r[i]; }
        }
        CHECK(!wrong, "buffer reused after nrv_fmat_init");
    }
    static int8_t db[90 * 24], q[24]; static int32_t n2[90]; int32_t d2, bi = -1; long bd = 0;
    FILL(db, sizeof db); FILL(q, 24);
    nrv_norms(n2, db, 90, 24);
    int got = nrv_nearest(q, db, n2, 90, 24, &d2);
    for (int i = 0; i < 90; i++) { long d = 0; for (int l = 0; l < 24; l++) { long t = db[24 * i + l] - q[l]; d += t * t; } if (bi < 0 || d < bd) { bi = i; bd = d; } }
    CHECK(got == bi && d2 == bd, "nearest");
    static int16_t h[40], xs[300], ys[300], As[20 * 40];
    FILL(h, 40); FILL(xs, 300); FILL(As, 800);
    nrv_fir_q15(ys, xs, 300, h, 40);
    for (int i = 0; i < 261; i++) { int64_t s = 1 << 14; for (int t = 0; t < 40; t++) s += (int64_t)h[t] * xs[i + 39 - t]; s >>= 15; if (s > 32767) s = 32767; if (s < -32768) s = -32768; e += ys[i] != s; }
    CHECK(!e, "fir_q15");
    nrv_matvec_q15(ys, As, xs, 20, 40, 18);
    for (int i = 0; i < 20; i++) { int64_t s = 1 << 17; for (int t = 0; t < 40; t++) s += (int64_t)As[i * 40 + t] * xs[t]; s >>= 18; if (s > 32767) s = 32767; if (s < -32768) s = -32768; e += ys[i] != s; }
    CHECK(!e, "matvec_q15");
}

/* a kept table that is used by many calls, evicted by others, then changed after nrv_unkeep() */
static void kept(void)
{
    static int8_t W[16 * 32], V[8 * 20], x[32]; int y[16]; int e = 0;
    FILL(W, sizeof W); FILL(V, sizeof V);
    nrv_keep(W, sizeof W);
    for (int t = 0; t < 40; t++) {
        FILL(x, 32);
        if (t == 25) { nrv_unkeep(W); FILL(W, sizeof W); nrv_keep(W, sizeof W); }
        if (t % 7 == 3) nrv_matvec(y, V, x, 8, 20);
        nrv_matvec(y, W, x, 16, 32);
        for (int i = 0; i < 16; i++) { int s = 0; for (int l = 0; l < 32; l++) s += W[i * 32 + l] * x[l]; e += s != y[i]; }
    }
    CHECK(!e, "kept weights");
    nrv_unkeep(NULL);
}

/* the array stops answering at the n-th run: results must still be right */
static void broken(void)
{
    static int8_t A[24 * 50], B[50 * 20]; static int y[24 * 20]; int e = 0;
    FILL(A, sizeof A); FILL(B, sizeof B);
    for (int t = 1; t < 12; t++) {
        mock_setup(4, 1024, 1024, 1, 0, 1);
        hw.fail_after = t;
        int rc = nrv_matmul(y, A, B, 24, 50, 20);
        for (int i = 0; i < 24; i++) for (int j = 0; j < 20; j++) { int s = 0; for (int l = 0; l < 50; l++) s += A[i * 50 + l] * B[l * 20 + j]; e += s != y[i * 20 + j]; }
        CHECK(rc == 0 && !e, "result after a hardware failure");
    }
}
#ifdef __cplusplus
}
#endif

int main(int argc, char **argv)
{
    int rounds = argc > 1 ? atoi(argv[1]) : 40;
    static const struct { uint32_t n, w, x; int arr, cfu, dma; const char *name; } prof[] = {
        { 4, 1024, 1024, 1, 0, 1, "4x4 array" }, { 8, 1024, 1024, 1, 0, 1, "8x8 array" }, { 16, 4096, 4096, 1, 0, 0, "16x16 array" },
        { 4, 4096, 1024, 1, 1, 0, "4x4 array + CFU" }, { 0, 0, 0, 0, 0, 0, "plain C" } };
    void (*const f[])(void) = { r_i8_i8, r_i8_u8, r_u8_i8, r_u8_u8, r_i8_i16, r_i16_i8, r_i16_i16, r_i16_u8, r_i16_u16 };
    for (unsigned p = 0; p < sizeof prof / sizeof prof[0]; p++) {
        mock_setup(prof[p].n, prof[p].w, prof[p].x, prof[p].arr, prof[p].cfu, prof[p].dma);
        hw_calls = 0; int c0 = checks, f0 = fails;
        for (int t = 0; t < rounds; t++) {
            nrv_force(t % 2 && prof[p].arr ? NRV_ON_ARRAY : -1);
            f[t % (int)(sizeof f / sizeof f[0])]();
        }
        nrv_force(-1);
        for (int t = 0; t < 5; t++) { special(); kept(); }
        nrv_force(prof[p].arr ? NRV_ON_ARRAY : -1);
        for (int t = 0; t < 5; t++) { special(); kept(); }
        nrv_force(-1);
        printf("%s %-16s %d checks, %lu used the hardware\n", fails == f0 ? "PASS" : "FAIL", prof[p].name, checks - c0, hw_calls);
    }
    broken();
    printf(fails ? "NRV EASY TESTS FAILED (%d)\n" : "NRV EASY TESTS PASSED (%d checks)\n", fails ? fails : checks);
    return fails != 0;
}
