/*
 * nrv_nn.h - NeuralRV portable int8 NN kernel library (C99)
 *
 * Bit-exact with the nrvc numpy golden model (compiler/nrvc/golden.py) and
 * CONTRACTS.md section 1 (TFLite/gemmlowp requantization).
 *
 * Tensor layout: channels-last.  1-D tensors are (1, W, C), 2-D (H, W, C),
 * vectors (1, 1, N).  Weights:
 *   fc      W[O][K]                      (int8)  or packed int4 (see below)
 *   conv    W[O][kh][kw][Cin]  => W[O][K], K = kh*kw*Cin
 *   dwconv  W[C][kh][kw]                 (int8 only)
 * Packed int4 (CONTRACTS.md 2): byte[p][k] = (w[2p+1][k] & 0xF) << 4 | (w[2p][k] & 0xF)
 *
 * Build with -DNRV_USE_NPU to get nrv_fc_s8_npu / nrv_conv2d_s8_npu, which
 * run the matmul inner loops on the 4x4 systolic array through sw/hal/npu.h.
 */
#ifndef NRV_NN_H
#define NRV_NN_H

#include <stdint.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

/* ------------------------------------------------------------------ */
/* Requantization primitives (CONTRACTS.md 1), exact 32-bit semantics */
/* ------------------------------------------------------------------ */
static inline int32_t nrv_srdhm(int32_t a, int32_t b)
{
    if (a == INT32_MIN && b == INT32_MIN) return INT32_MAX;
    int64_t ab = (int64_t)a * (int64_t)b;
    int64_t nudge = ab >= 0 ? (1LL << 30) : (1LL - (1LL << 30));
    int64_t v = ab + nudge;
    /* == v / 2^31 with C truncation, written with shifts so rv32 needs no __divdi3 */
    return (int32_t)(v >= 0 ? (v >> 31) : -((-v) >> 31));
}

static inline int32_t nrv_rdbpot(int32_t x, int e)
{
    const int32_t mask = (int32_t)((1LL << e) - 1);
    const int32_t rem = x & mask;
    const int32_t thr = (mask >> 1) + (x < 0 ? 1 : 0);
    return (x >> e) + (rem > thr ? 1 : 0);
}

static inline int32_t nrv_mbqm(int32_t x, int32_t M0, int shift)
{
    int ls = shift > 0 ? shift : 0;
    int rs = shift > 0 ? 0 : -shift;
    int32_t xs = (int32_t)((uint32_t)x << ls);
    return nrv_rdbpot(nrv_srdhm(xs, M0), rs);
}

static inline int8_t nrv_requant(int32_t acc, int32_t M0, int shift,
                                 int32_t out_zp, int32_t act_min, int32_t act_max)
{
    int32_t y = nrv_mbqm(acc, M0, shift) + out_zp;
    if (y < act_min) y = act_min;
    if (y > act_max) y = act_max;
    return (int8_t)y;
}

/* ------------------------------------------------------------------ */
/* Parameter blocks (emitted as const data by the compiler)            */
/* ------------------------------------------------------------------ */
typedef struct {
    int32_t in_zp, out_zp, act_min, act_max;
    const int32_t *M0;      /* per output channel, Q31 in [2^30, 2^31) */
    const int8_t  *shift;   /* per output channel, [-31, 30]          */
} nrv_qp_t;

typedef struct {
    uint16_t in_h, in_w, in_c;
    uint16_t out_h, out_w, out_c;
    uint16_t k_h, k_w, s_h, s_w, d_h, d_w, pad_t, pad_l;
} nrv_conv_geo_t;

typedef struct {
    uint16_t in_h, in_w, c;
    uint16_t out_h, out_w;
    uint16_t k_h, k_w, s_h, s_w, pad_t, pad_l;
    uint16_t count_pad;   /* avgpool: 1 = divide by k_h*k_w (ONNX count_include_pad) */
} nrv_pool_geo_t;

typedef struct {
    int32_t in1_zp, in2_zp, left_shift;
    int32_t M1, M2, Mo;
    int8_t  sh1, sh2, sho;
    int32_t out_zp, act_min, act_max;
} nrv_add_t;

typedef struct {
    int exited;     /* 1 if the early-exit branch was taken          */
    int margin;     /* top1 - top2 of exit-head int8 logits           */
    int top1;       /* argmax of the returned logits                  */
} nrv_exit_info_t;

/* ------------------------------------------------------------------ */
/* Reference (CPU) kernels                                             */
/* ------------------------------------------------------------------ */
void nrv_fc_s8(const int8_t *x, int K, const void *W, int wbits, const int32_t *bias,
               int O, const nrv_qp_t *qp, int8_t *y);

void nrv_conv2d_s8(const int8_t *x, const nrv_conv_geo_t *g, const void *W, int wbits,
                   const int32_t *bias, const nrv_qp_t *qp, int8_t *y);

/* 1-D convolution: g->in_h == g->out_h == g->k_h == 1 (same geometry struct). */
void nrv_conv1d_s8(const int8_t *x, const nrv_conv_geo_t *g, const void *W, int wbits,
                   const int32_t *bias, const nrv_qp_t *qp, int8_t *y);

/* Depthwise conv, depth multiplier 1, W[C][kh][kw], int8 weights, CPU only. */
void nrv_dwconv_s8(const int8_t *x, const nrv_conv_geo_t *g, const int8_t *W,
                   const int32_t *bias, const nrv_qp_t *qp, int8_t *y);

void nrv_maxpool_s8(const int8_t *x, const nrv_pool_geo_t *g, int8_t *y);
/* Average pool (padding excluded from the count), output qparams == input qparams. */
void nrv_avgpool_s8(const int8_t *x, const nrv_pool_geo_t *g, int8_t *y);

void nrv_add_s8(const int8_t *a, const int8_t *b, int n, const nrv_add_t *p, int8_t *y);
void nrv_clamp_s8(const int8_t *x, int n, int32_t lo, int32_t hi, int8_t *y);

/* Integer softmax: lut[d] = round(exp(-d*s_in)*65536); output scale 1/256, zp -128. */
void nrv_softmax_s8(const int8_t *x, int n, const int32_t lut[256], int8_t *y);

int  nrv_argmax_s8(const int8_t *x, int n);
/* margin = top1 - top2 (CONTRACTS.md 3); *top1 gets the argmax index (lowest on ties). */
int  nrv_margin_s8(const int8_t *x, int n, int *top1);
int32_t nrv_margin_s32(const int32_t *x, int n, int *top1);

/* ------------------------------------------------------------------ */
/* NPU-accelerated kernels (4x4 systolic array, sw/hal/npu.h)          */
/* ------------------------------------------------------------------ */
#ifdef NRV_USE_NPU
#ifndef NRV_NPU_N
#define NRV_NPU_N 4
#endif
/* bias_npu[o] = bias[o] - in_zp * sum_k W[o][k]  (precomputed by nrvc).
 * The NPU multiplies raw int8 activations, so the zero-point correction is
 * folded into the bias; padding positions are fed as in_zp => exact. */
void nrv_fc_s8_npu(const int8_t *x, int K, const void *W, int wbits, const int32_t *bias_npu,
                   int O, const nrv_qp_t *qp, int8_t *y);
/* scratch: >= k_h*k_w*in_c bytes (im2col column) */
void nrv_conv2d_s8_npu(const int8_t *x, const nrv_conv_geo_t *g, const void *W, int wbits,
                       const int32_t *bias_npu, const nrv_qp_t *qp, int8_t *y, int8_t *scratch);
/* Number of 4x4 NPU launches issued since reset (profiling). */
extern uint32_t nrv_npu_launches;
#endif

#ifdef __cplusplus
}
#endif
#endif /* NRV_NN_H */
