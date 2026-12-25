/*
 * nrv_cookbook - everyday jobs, each written twice: as the loops anyone would write, and as one
 * library call. Prints the cycles of both. Fails if a result differs or if the array was used and
 * turned out slower than the loops.
 *
 *   make -C sdk APP=examples/nrv_cookbook sim                       part 1: matrices, FIR
 *   make -C sdk APP=examples/nrv_cookbook APP_CFLAGS=-DPART=2 sim   part 2: images, CNN layer
 *   make -C sdk APP=examples/nrv_cookbook APP_CFLAGS=-DPART=3 sim   part 3: search, transform, statistics
 *   make -C sdk APP=examples/nrv_cookbook APP_CFLAGS=-DPART=4 sim   part 4: 16-bit fixed point
 *   make -C sdk APP=examples/nrv_cookbook APP_CFLAGS=-DPART=5 sim   part 5: float
 *
 * (NRV_NPU_V2=1 in the environment builds the simulated chip with the array. In parts, because all
 * jobs in both versions do not fit the 32 KB program memory together. sdk/sim/run_cookbook.sh runs
 * them all.)
 *
 * The loops are compiled with -O2, the rest of the program with -Os: plain C gets a fair chance.
 */
#include <string.h>
#include <nrv.h>
#include <nrv_print.h>

#ifndef PART
#define PART 1
#endif
/* The C side: -O2 as in most projects, or -DC_UNROLL for the fastest C the compiler makes of the same loops */
#ifdef C_UNROLL
#define LOOPS static __attribute__((noinline, optimize("O3", "unroll-loops")))
#else
#define LOOPS static __attribute__((noinline, optimize("O2")))
#endif

/* working memory: the SoC has 32 KB in total */
#if PART <= 3
static int8_t  a[4096], b[4096];
static int32_t out[2][1100];
#endif

/* ---------------------------------------------------------------- the jobs, as plain loops */
#if PART == 1
LOOPS void c_dense(int32_t *y)                      /* y = A x */
{
    for (int i = 0; i < 32; i++) {
        int32_t s = 0;
        for (int k = 0; k < 64; k++)
            s += a[i * 64 + k] * b[k];
        y[i] = s;
    }
}
LOOPS void c_matmul(int32_t *y)                     /* Y = A B */
{
    for (int i = 0; i < 16; i++)
        for (int j = 0; j < 16; j++) {
            int32_t s = 0;
            for (int k = 0; k < 32; k++)
                s += a[i * 32 + k] * b[k * 16 + j];
            y[i * 16 + j] = s;
        }
}
LOOPS void c_fir(int32_t *y)                        /* 64-tap filter over 512 samples */
{
    for (int i = 0; i < 512; i++) {
        int32_t s = 0;
        for (int t = 0; t < 64; t++)
            s += a[t] * b[i + 63 - t];
        y[i] = s;
    }
}
#elif PART == 2
static uint8_t image[32 * 32];
LOOPS void c_blur(int32_t *y, int n)                /* n x n weights slide over a 32 x 32 image */
{
    for (int i = 0; i <= 32 - n; i++)
        for (int j = 0; j <= 32 - n; j++) {
            int32_t s = 0;
            for (int u = 0; u < n; u++)
                for (int v = 0; v < n; v++)
                    s += a[u * n + v] * image[(i + u) * 32 + j + v];
            y[i * (33 - n) + j] = s;
        }
}
LOOPS void c_conv(int32_t *y)                       /* 16 filters of 3 x 3 x 8 over a 10 x 10 x 8 map */
{
    for (int i = 0; i < 8; i++)
        for (int j = 0; j < 8; j++)
            for (int o = 0; o < 16; o++) {
                int32_t s = 0;
                for (int u = 0; u < 3; u++)
                    for (int v = 0; v < 3; v++)
                        for (int c = 0; c < 8; c++)
                            s += a[((o * 3 + u) * 3 + v) * 8 + c] * b[((i + u) * 10 + j + v) * 8 + c];
                y[(i * 8 + j) * 16 + o] = s;
            }
}
#elif PART == 3
LOOPS int c_near(const int8_t *q)                   /* which of 64 stored vectors is closest to q */
{
    int best = 0;
    int32_t least = 0x7FFFFFFF;
    for (int i = 0; i < 64; i++) {
        int32_t d = 0;
        for (int k = 0; k < 32; k++) {
            int32_t t = a[i * 32 + k] - q[k];
            d += t * t;
        }
        if (d < least) {
            least = d;
            best = i;
        }
    }
    return best;
}
LOOPS void c_transform(int32_t *y)                  /* 8 x 8 matrix applied to 64 blocks (a DCT looks like this) */
{
    for (int n = 0; n < 64; n++)
        for (int u = 0; u < 8; u++) {
            int32_t s = 0;
            for (int k = 0; k < 8; k++)
                s += a[u * 8 + k] * b[n * 8 + k];
            y[n * 8 + u] = s;
        }
}
LOOPS void c_gram(int32_t *y)                       /* Y = A' A */
{
    for (int i = 0; i < 16; i++)
        for (int j = 0; j < 16; j++) {
            int32_t s = 0;
            for (int n = 0; n < 64; n++)
                s += a[n * 16 + i] * a[n * 16 + j];
            y[i * 16 + j] = s;
        }
}
LOOPS void c_poly(int32_t *y)                       /* product of two polynomials = full convolution */
{
    memset(y, 0, 319 * sizeof *y);
    for (int i = 0; i < 256; i++)
        for (int t = 0; t < 64; t++)
            y[i + t] += b[i] * a[t];
}
#elif PART == 4
static int16_t s16[512], h16[128], y16[2][384];
LOOPS void c_q15(int16_t *y, int n, int taps)       /* 16-bit fixed-point filter with rounding and saturation */
{
    for (int i = 0; i < n; i++) {
        int64_t s = 1 << 14;
        for (int t = 0; t < taps; t++)
            s += h16[t] * s16[i + taps - 1 - t];
        s >>= 15;
        y[i] = (int16_t)(s > 32767 ? 32767 : s < -32768 ? -32768 : s);
    }
}
#else
static float   fA[24 * 64], fx[64], fy[2][24];
static uint32_t fbuf[(24 * 64 + 24 * 4) / 4];
LOOPS void c_float(float *y)                        /* float matrix x vector on a core without an FPU */
{
    for (int i = 0; i < 24; i++) {
        float s = 0;
        for (int k = 0; k < 64; k++)
            s += fA[i * 64 + k] * fx[k];
        y[i] = s;
    }
}
#endif

/* ---------------------------------------------------------------- measuring */
static uint32_t cycles(void)
{
    uint32_t c;
    __asm__ volatile("fence\n csrr %0, mcycle" : "=r"(c) :: "memory");
    return c;
}

static int bad;
static uint32_t t0, tc, t1, tn;
/* no printf: it would take 2 to 6 KB of the program memory */
#define text   nrv_print
#define number nrv_print_u32
static void row(const char *name, int same)
{
    static const char *const where[] = { "  C", "  array", "  CFU" };
    int on = nrv_last()->where, slow = on != NRV_ON_CPU && tn > tc;
    uint32_t gain = (tc * 10u + tn / 2) / tn;       /* in tenths */
    text(name);
    for (size_t i = strlen(name); i < 33; i++) text(" ");
    number(tc, 8); number(t1, 9); number(tn, 8); number(gain / 10, 4); text("."); number(gain % 10, 1); text("x");
    text(where[on]);
    text(same ? slow ? "  SLOWER\n" : "\n" : "  WRONG RESULT\n");
    bad += !same + slow;
}
/* The loops run twice and the second round counts (caches warm). The library is called three times. In
 * the first call of a new shape (for small jobs: in the second) it also works out how to split the job;
 * "start" is the slower of these two, "then" is every later call. */
#define JOB(name, loops, call, same) do { \
        for (int r_ = 0; r_ < 2; r_++) { t0 = cycles(); loops; tc = cycles() - t0; } \
        t0 = cycles(); call; t1 = cycles() - t0; \
        t0 = cycles(); call; tn = cycles() - t0; if (tn > t1) t1 = tn; \
        t0 = cycles(); call; tn = cycles() - t0; row(name, same); } while (0)
#define SAME(n) (memcmp(out[0], out[1], 4 * (n)) == 0)

int main(void)
{
#if PART <= 3
    for (int i = 0; i < 4096; i++) {                /* any numbers will do */
        a[i] = (int8_t)((i * 37 + (i >> 5)) % 200 - 100);
        b[i] = (int8_t)((i * 91 + (i >> 7)) % 251 - 125);
    }
#endif
    text("array: ");
    number(nrv_hw()->n, 1);
    text(nrv_hw()->has_cfu ? " rows + CFU\n" : " rows\n");
    text("job                               C loops    start    then  gain  ran on\n");

#if PART == 1
    JOB("neural layer, 32 x 64", c_dense(out[0]), nrv_matvec(out[1], a, b, 32, 64), SAME(32));
    JOB("matrix product, 16x32 * 32x16", c_matmul(out[0]), nrv_matmul(out[1], a, b, 16, 32, 16), SAME(256));
    JOB("FIR filter, 64 taps, 512 samples", c_fir(out[0]), nrv_fir(out[1], b, 575, a, 64), SAME(512));
#elif PART == 2
    for (int i = 0; i < 1024; i++) image[i] = (uint8_t)(i * 29 + (i >> 4));
    JOB("image filter 5x5, 32x32 pixels", c_blur(out[0], 5), nrv_filter2d(out[1], image, 32, 32, a, 5, 5), SAME(784));
    JOB("image filter 7x7, 32x32 pixels", c_blur(out[0], 7), nrv_filter2d(out[1], image, 32, 32, a, 7, 7), SAME(676));
    static const nrv_conv_t g = { .h = 10, .w = 10, .c_in = 8, .c_out = 16, .kh = 3, .kw = 3 };
    JOB("CNN layer, 16 filters 3x3x8", c_conv(out[0]), nrv_conv2d(out[1], b, a, &g), SAME(1024));
#elif PART == 3
    int n1 = 0, n2 = 0;
    int32_t norm[64];
    nrv_norms(norm, a, 64, 32);
    JOB("nearest of 64 vectors, 32-D", n1 = c_near(b), n2 = nrv_nearest(b, a, norm, 64, 32, 0), n1 == n2);
    JOB("8-point transform, 64 blocks", c_transform(out[0]), nrv_transform(out[1], a, b, 64, 8, 8), SAME(512));
    JOB("covariance, 64 samples x 16", c_gram(out[0]), nrv_gram(out[1], a, 64, 16), SAME(256));
    JOB("polynomial product, 256 x 64", c_poly(out[0]), nrv_convolve(out[1], b, 256, a, 64), SAME(319));
#elif PART == 4
    for (int i = 0; i < 512; i++) s16[i] = (int16_t)(i * 7919);
    for (int i = 0; i < 128; i++) h16[i] = (int16_t)(i * 5003 - 9000);
    JOB("Q15 FIR, 128 taps, 384 samples", c_q15(y16[0], 384, 128), nrv_fir_q15(y16[1], s16, 511, h16, 128), !memcmp(y16[0], y16[1], 768));
    /* a short 16-bit filter needs six 8-bit passes: the library sees that C wins and stays there */
    JOB("Q15 FIR, 16 taps, 256 samples", c_q15(y16[0], 256, 16), nrv_fir_q15(y16[1], s16, 271, h16, 16), !memcmp(y16[0], y16[1], 512));
#else
    nrv_fmat_t M;
    float bound = 0;
    long worst = 0;
    for (int i = 0; i < 24 * 64; i++) fA[i] = (float)((i * 37) % 201 - 100) * 0.015625f;
    for (int i = 0; i < 64; i++) fx[i] = (float)((i * 11) % 41 - 20) * 0.11f;
    nrv_fmat_init(&M, fA, 24, 64, fbuf);
    JOB("float matrix x vector, 24 x 64", c_float(fy[0]), bound = nrv_fmatvec(&M, fy[1], fx), 1);
    for (int i = 0; i < 24; i++) {                  /* in millionths */
        long d = (long)(fy[0][i] * 1e6f) - (long)(fy[1][i] * 1e6f);
        if (d < 0) d = -d;
        if (d > worst) worst = d;
    }
    bad += worst > (long)(bound * 1e6f);
    text("   (approximate; in millionths: worst error"); number((uint32_t)worst, 7);
    text(", promised below"); number((uint32_t)(bound * 1e6f), 7); text(")\n");
#endif
    text(bad ? "NRV COOKBOOK FAILED\n" : "NRV COOKBOOK PASSED\n");
    return bad;
}
