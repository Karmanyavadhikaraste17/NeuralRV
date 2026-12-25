/* Plain C kernels as people write them, for testing nrvcc.py. This file is compiled twice: as it is,
 * and after translation; test_loops.c compares the results. F(name) gives the two versions different
 * names. The comment after each function name says what nrvcc must do with it. */
#include "loops.h"

/* whole */
void F(matmul)(const int8_t A[16][32], const int8_t B[32][16], int32_t C[16][16])
{
    #pragma nrv
    for (int i = 0; i < 16; i++)
        for (int j = 0; j < 16; j++) {
            int32_t s = 0;
            for (int k = 0; k < 32; k++)
                s += A[i][k] * B[k][j];
            C[i][j] = s;
        }
}
/* whole: loops in another order, accumulating, C89 style variables that are used afterwards */
int F(matmul_ikj)(const int8_t *A, const uint8_t *B, int32_t *C, int m, int n, int p)
{
    int i, j, k;
#pragma nrv
    for (i = 0; i < m; ++i)
        for (k = 0; k < p; ++k)
            for (j = 0; j < n; ++j)
                C[i * n + j] += A[i * p + k] * B[k * n + j];
    return i * 10000 + k * 100 + j;
}
/* whole: output cleared inside */
void F(matvec)(const int8_t A[24][40], const int16_t x[40], int32_t y[24])
{
#pragma nrv
    for (int i = 0; i < 24; i++) {
        y[i] = 0;
        for (int k = 0; k < 40; k++)
            y[i] = y[i] + A[i][k] * x[k];
    }
}
/* stream: rounding, shift, saturation, a function call */
static int16_t clip(int64_t v) { return (int16_t)(v > 32767 ? 32767 : v < -32768 ? -32768 : v); }
void F(fir_q15)(const int16_t *h, const int16_t *x, int16_t *y, int taps, int n)
{
#pragma nrv
    for (int i = 0; i < n; i++) {
        int64_t acc = 1 << 14;
        for (int t = 0; t < taps; t++)
            acc += (int32_t)h[t] * x[i + taps - 1 - t];
        y[i] = clip(acc >> 15);
    }
}
/* stream: CNN layer with bias, scaling, zero point and clamping */
void F(conv_s8)(const int8_t in[14][14][6], const int8_t w[10][3][3][6], const int32_t bias[10], int8_t out[12][12][10])
{
    #pragma nrv
    for (int y = 0; y < 12; y++)
        for (int x = 0; x < 12; x++)
            for (int o = 0; o < 10; o++) {
                int32_t acc = bias[o];
                for (int ky = 0; ky < 3; ky++)
                    for (int kx = 0; kx < 3; kx++)
                        for (int c = 0; c < 6; c++)
                            acc += w[o][ky][kx][c] * in[y + ky][x + kx][c];
                acc = (acc * 77) >> 12;
                acc += 3;
                if_clamp(acc);
                out[y][x][o] = (int8_t)acc;
            }
}
/* stream: two sums in one loop (complex FIR part), pointers with offsets, counting down */
void F(two_sums)(const int8_t *re, const int8_t *im, const int8_t *h, int32_t *out)
{
    int k;
#pragma nrv
    for (int n = 0; n < 100; n++) {
        int a = 0, b = 5;
        for (k = 15; k >= 0; k--)
            a += *(h + k) * re[n + k];
        for (int j = 0; j <= 15; j += 1)
            b += h[j] * *(im + n + 15 - j);
        out[2 * n] = a - k;
        out[2 * n + 1] = b;
    }
}
/* stream: unsigned image, every second pixel, 16-bit output */
void F(blur)(const uint8_t *img, const uint8_t *g, uint16_t *out, int w, int h)
{
#pragma nrv
    for (int y = 0; y < h - 4; y += 2)
        for (int x = 0; x < w - 4; x += 2) {
            int s = 128;
            for (int v = 0; v < 5; v++)
                for (int u = 0; u < 5; u++)
                    s += g[v * 5 + u] * img[(y + v) * w + x + u];
            out[(y / 2) * ((w - 3) / 2) + x / 2] = (uint16_t)(s >> 8);
        }
}
/* whole, but the output type decides at compile time that the array cannot write it: stream */
void F(narrow)(const int8_t A[20][30], const int8_t x[30], int16_t y[20])
{
#pragma nrv
    for (int i = 0; i < 20; i++) {
        int s = 0;
        for (int k = 0; k < 30; k++)
            s += A[i][k] * x[k];
        y[i] = s;
    }
}
/* a single dot product */
int64_t F(dot)(const int16_t *a, const int16_t *b, int n)
{
    int64_t s = 100;
#pragma nrv
    for (int i = 0; i < n; i++)
        s += a[i] * b[i];
    return s;
}
/* types that the array cannot use: compiles, and the loops run */
void F(floats)(const float *a, const float *b, float *y)
{
#pragma nrv
    for (int i = 0; i < 8; i++) {
        float s = 0;
        for (int k = 0; k < 20; k++)
            s += a[i * 20 + k] * b[k];
        y[i] = s;
    }
}
/* output overlaps an operand in the last calls: must be noticed at run time */
void F(maybe_overlap)(const int8_t *a, const int8_t *x, int32_t *y)
{
#pragma nrv
    for (int i = 0; i < 16; i++) {
        int s = 0;
        for (int k = 0; k < 64; k++)
            s += a[i * 64 + k] * x[k];
        y[i] = s >> 3;
    }
}
/* triangular: the inner loops qualify one row at a time */
void F(triangle)(const int8_t X[40][12], int32_t G[12][12])
{
#pragma nrv
    for (int i = 0; i < 12; i++)
        for (int j = 0; j <= i; j++) {
            int s = 0;
            for (int n = 0; n < 40; n++)
                s += X[n][i] * X[n][j];
            G[i][j] = G[j][i] = s;
        }
}
/* correlation with lag, structure member, shift as multiplication, macro bounds */
void F(autocorr)(const frame_t *f, int64_t *r)
{
#pragma nrv
    for (int lag = 0; lag < LAGS; lag++) {
        r[lag] = 0;
        for (int i = 0; i < LEN; i++)
            r[lag] += (int64_t)f->s[i] * f->s[i + lag];
    }
}
/* strided and interleaved data: one channel of a stereo stream, decimated */
void F(decimate)(const int16_t *lr, const int8_t *h, int32_t *y)
{
#pragma nrv
    for (int i = 0; i < 90; i++) {
        int s = 0;
        for (int t = 0; t < 20; t++)
            s += h[19 - t] * lr[((4 * i + t) << 1) + 1];
        y[i] = s;
    }
}
/* DCT on blocks: matrix twice, second operand is the output of the first nest */
void F(dct2)(const int8_t T[8][8], const uint8_t px[8][8], int32_t out[8][8])
{
    static int16_t tmp[8][8];
#pragma nrv
    for (int u = 0; u < 8; u++)
        for (int x = 0; x < 8; x++) {
            int s = 0;
            for (int y = 0; y < 8; y++)
                s += T[u][y] * px[y][x];
            tmp[u][x] = (int16_t)(s >> 4);
        }
#pragma nrv
    for (int u = 0; u < 8; u++)
        for (int v = 0; v < 8; v++) {
            int s = 0;
            for (int x = 0; x < 8; x++)
                s += T[v][x] * tmp[u][x];
            out[u][v] = s;
        }
}
/* a marked loop that calls a function with a marked loop: the inner one must leave the buffer alone */
static int32_t energy(const int8_t *p, int n)
{
    int32_t e = 0;
#pragma nrv
    for (int i = 0; i < n; i++)
        e += p[i] * p[i];
    return e;
}
void F(nested)(const int8_t *a, const int8_t *x, int32_t *y)
{
#pragma nrv
    for (int i = 0; i < 30; i++) {
        int s = 0;
        for (int k = 0; k < 50; k++)
            s += a[i * 50 + k] * x[k];
        y[i] = s ^ energy(a + i, 600);
    }
}
/* stream, not whole: the loop over the frames writes the same outputs again, the last frame counts */
void F(repeat)(const int8_t A[16][32], const int8_t B[32][16], int32_t C[16][16], int times)
{
#pragma nrv
    for (int f = 0; f < times; f++)
        for (int i = 0; i < 16; i++)
            for (int j = 0; j < 16; j++) {
                int32_t s = 0;
                for (int k = 0; k < 32; k++)
                    s += A[i][k] * B[k][j];
                C[i][j] = s;
            }
}
/* whole, but outputs overlap when step < 16: decided when it runs */
void F(overlapped)(const int8_t A[16][32], const int8_t B[32][16], int32_t *y, int step)
{
#pragma nrv
    for (int i = 0; i < 16; i++)
        for (int j = 0; j < 16; j++) {
            int32_t s = 0;
            for (int k = 0; k < 32; k++)
                s += A[i][k] * B[k][j];
            y[i * step + j] = s;
        }
}
/* stream: like repeat, but the output itself is the accumulator */
void F(repeat_element)(const int8_t A[3][24][40], const int8_t x[40], int32_t y[24])
{
#pragma nrv
    for (int f = 0; f < 3; f++)
        for (int i = 0; i < 24; i++) {
            y[i] = 0;
            for (int k = 0; k < 40; k++)
                y[i] += A[f][i][k] * x[k];
        }
}
/* stream: the output is changed after the sum */
void F(scaled_element)(const int8_t A[24][40], const int8_t x[40], int32_t y[24])
{
#pragma nrv
    for (int i = 0; i < 24; i++) {
        y[i] = 0;
        for (int k = 0; k < 40; k++)
            y[i] += A[i][k] * x[k];
        y[i] >>= 3;
    }
}
/* whole, but plain C when it runs: a float accumulator rounds where an integer does not */
void F(float_sum)(const int16_t A[24][40], const int16_t x[40], int32_t y[24])
{
#pragma nrv
    for (int i = 0; i < 24; i++) {
        float s = 0;
        for (int k = 0; k < 40; k++)
            s += A[i][k] * x[k];
        y[i] = s;
    }
}
