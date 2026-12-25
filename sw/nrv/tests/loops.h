#ifndef LOOPS_H
#define LOOPS_H
#include <stdint.h>
#include <string.h>
#define LEN 80
#define LAGS (LEN / 2)
typedef struct { int id; int16_t s[LEN + LAGS]; } frame_t;
#define if_clamp(v) ((v) = (v) > 127 ? 127 : (v) < -128 ? -128 : (v))
#ifdef TRANSLATED
#define F(x) x##_nrv
#else
#define F(x) x##_c
#endif
#define BOTH(ret, x, args) ret x##_c args; ret x##_nrv args
BOTH(void, repeat_element, (const int8_t A[3][24][40], const int8_t x[40], int32_t y[24]));
BOTH(void, scaled_element, (const int8_t A[24][40], const int8_t x[40], int32_t y[24]));
BOTH(void, float_sum, (const int16_t A[24][40], const int16_t x[40], int32_t y[24]));
BOTH(void, repeat, (const int8_t A[16][32], const int8_t B[32][16], int32_t C[16][16], int times));
BOTH(void, overlapped, (const int8_t A[16][32], const int8_t B[32][16], int32_t *y, int step));
BOTH(void, matmul, (const int8_t A[16][32], const int8_t B[32][16], int32_t C[16][16]));
BOTH(int, matmul_ikj, (const int8_t *A, const uint8_t *B, int32_t *C, int m, int n, int p));
BOTH(void, matvec, (const int8_t A[24][40], const int16_t x[40], int32_t y[24]));
BOTH(void, fir_q15, (const int16_t *h, const int16_t *x, int16_t *y, int taps, int n));
BOTH(void, conv_s8, (const int8_t in[14][14][6], const int8_t w[10][3][3][6], const int32_t bias[10], int8_t out[12][12][10]));
BOTH(void, two_sums, (const int8_t *re, const int8_t *im, const int8_t *h, int32_t *out));
BOTH(void, blur, (const uint8_t *img, const uint8_t *g, uint16_t *out, int w, int h));
BOTH(void, narrow, (const int8_t A[20][30], const int8_t x[30], int16_t y[20]));
BOTH(int64_t, dot, (const int16_t *a, const int16_t *b, int n));
BOTH(void, floats, (const float *a, const float *b, float *y));
BOTH(void, maybe_overlap, (const int8_t *a, const int8_t *x, int32_t *y));
BOTH(void, triangle, (const int8_t X[40][12], int32_t G[12][12]));
BOTH(void, autocorr, (const frame_t *f, int64_t *r));
BOTH(void, decimate, (const int16_t *lr, const int8_t *h, int32_t *y));
BOTH(void, dct2, (const int8_t T[8][8], const uint8_t px[8][8], int32_t out[8][8]));
BOTH(void, nested, (const int8_t *a, const int8_t *x, int32_t *y));
#endif
