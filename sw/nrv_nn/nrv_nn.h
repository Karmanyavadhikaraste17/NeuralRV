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
 * All FC / conv inner products go through the replaceable backend hooks
 * nrv_backend_matvec_s8 / nrv_backend_matvec_bp (CONTRACTS.md 6). nrv_nn.c holds
 * weak portable-C defaults. For the legacy 4x4 NPU, build with -DNRV_USE_NPU and
 * add backend_npu_legacy.c (+ sw/hal/npu.c) to the sources.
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
    if (b == INT32_MIN && a == b) return INT32_MAX;
    /* gemmlowp adds +-2^30 and truncates towards zero; that equals floor((a*b + 2^30) / 2^31) for either
     * sign, which is five instructions on rv32 */
    return (int32_t)(((int64_t)a * b + (1 << 30)) >> 31);
}

static inline int32_t nrv_rdbpot(int32_t x, int e)
{
    const int32_t mask = (int32_t)((1u << e) - 1u);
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
    uint16_t count_pad;   /* avgpool: 0, or 1 | (zero point & 0xFF) << 8 = padding counts (ONNX count_include_pad) */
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
    int action;     /* NRV_ACT_* (bit-plane cascade models), else 0   */
} nrv_exit_info_t;

/* ------------------------------------------------------------------ */
/* Replaceable backend hooks (CONTRACTS.md 6)                          */
/* ------------------------------------------------------------------ */
/* Every FC and conv (im2col) inner product in this library goes through these
 * two functions.  nrv_nn.c defines them as WEAK portable-C defaults; a backend
 * (legacy NPU: backend_npu_legacy.c, VMM, CFU, ...) overrides them with strong
 * definitions in its own translation unit.  x is raw int8 (no zero point); the
 * zero-point correction is folded into the bias by the compiler.
 *
 *   nrv_backend_matvec_s8: acc[r] = sum_{c<cols} W[r*cols + c] * x[c]   (overwrite)
 *   nrv_backend_matvec_bp: bit-plane / packed-int4 version (CONTRACTS.md 5):
 *       planes packed like INT4 (byte[p][c] = row 2p+1 high nibble | row 2p low nibble)
 *       acc_hi[r] = sum_c hi[r][c] * x[c];  if do_lo: acc_lo[r] = sum_c lo[r][c] * x[c]
 *   Callers pass rows starting at an even row, so packed pointers are (r0/2)*cols.
 *   A packed-INT4 layer is matvec_bp(W4, NULL, x, acc, NULL, rows, cols, 0);
 *   a low-plane-only pass is matvec_bp(Wlo, NULL, x, acc_lo, NULL, rows, cols, 0). */
void nrv_backend_matvec_s8(const int8_t *W, const int8_t *x, int32_t *acc, int rows, int cols);
void nrv_backend_matvec_bp(const uint8_t *Whi_packed, const uint8_t *Wlo_packed, const int8_t *x,
                           int32_t *acc_hi, int32_t *acc_lo, int rows, int cols, int do_lo);

/* Optional: `*pixels` neighbouring output pixels of one row at once, all windows completely inside the
 * input; x points at the first window. A backend that wants the job computes the raw sums of the first n
 * pixels (n >= 1, its choice), sets *pixels = n and returns them as acc[pixel][out_c] in its own
 * buffer. The weak default returns NULL: pixels are then done one by one through the hooks above. */
const int32_t *nrv_backend_conv(const int8_t *x, const nrv_conv_geo_t *g, const void *W, int wbits, int *pixels);

/* Rows handed to one hook call (even; bounds the int32 stack buffers). */
#ifndef NRV_ROW_CHUNK
#define NRV_ROW_CHUNK 32
#endif

/* ------------------------------------------------------------------ */
/* Kernels                                                             */
/* ------------------------------------------------------------------ */
/* IMPORTANT (since wave 3): `bias` of fc/conv is ZERO-POINT FOLDED:
 *     bias[o] = bias_int32[o] - in_zp * sum_k W[o][k]
 * (identical to the former bias_npu).  Conv padding taps are fed as in_zp, so
 * the result is bit-identical to sum_k (x[k]-in_zp)*W[o][k] + bias_int32[o].
 * conv `col` is an im2col scratch of >= k_h*k_w*in_c bytes (may be NULL for
 * 1x1, stride-free, unpadded convs). */
void nrv_fc_s8(const int8_t *x, int K, const void *W, int wbits, const int32_t *bias,
               int O, const nrv_qp_t *qp, int8_t *y);

void nrv_conv2d_s8(const int8_t *x, const nrv_conv_geo_t *g, const void *W, int wbits,
                   const int32_t *bias, const nrv_qp_t *qp, int8_t *y, int8_t *col);

/* 1-D convolution: g->in_h == g->out_h == g->k_h == 1 (same geometry struct). */
void nrv_conv1d_s8(const int8_t *x, const nrv_conv_geo_t *g, const void *W, int wbits,
                   const int32_t *bias, const nrv_qp_t *qp, int8_t *y, int8_t *col);

/* ---- bit-plane layers (CONTRACTS.md 5): W = 16*hi + lo, W in [-119,119] ----
 * mode NRV_BP_CHEAP : acc = 16*acc_hi + bias          (bias = cheap-folded bias,
 *                     bias_c[o] = bias_int32[o] - 16*in_zp*sum_k hi[o][k]);
 *                     if store != NULL, acc_hi is saved there for later reuse.
 * mode NRV_BP_FULL  : acc = 16*acc_hi + acc_lo + bias  (bias = full folded bias) == INT8 layer
 * mode NRV_BP_REUSE : acc = 16*store + acc_lo + bias   (only the low plane is computed)
 * store layout: fc [O]; conv [out_h*out_w][out_c] (int32). */
#define NRV_BP_CHEAP 0
#define NRV_BP_FULL  1
#define NRV_BP_REUSE 2
void nrv_fc_bp_s8(const int8_t *x, int K, const uint8_t *Whi, const uint8_t *Wlo,
                  const int32_t *bias, int O, const nrv_qp_t *qp, int8_t *y, int mode, int32_t *store);
void nrv_conv_bp_s8(const int8_t *x, const nrv_conv_geo_t *g, const uint8_t *Whi, const uint8_t *Wlo,
                    const int32_t *bias, const nrv_qp_t *qp, int8_t *y, int8_t *col,
                    int mode, int32_t *store);

/* Cascade policy actions (CONTRACTS.md 5), reported in nrv_exit_info_t.action */
#define NRV_ACT_NONE         0   /* model has no cascade                      */
#define NRV_ACT_EXIT         1   /* cheap pass confident: cheap result returned */
#define NRV_ACT_ESCALATE     2   /* low plane computed: exact INT8 result      */
#define NRV_ACT_ACCEPT_CHEAP 3   /* not confident but energy too low: cheap result (low confidence) */
#define NRV_ACT_SKIP         4   /* energy_level < skip_level: no inference, returns -1 */

/* Depthwise conv, depth multiplier 1, W[C][kh][kw], int8 weights, CPU only.
 * (Not a matrix-vector product: C independent length-kh*kw dot products, so it
 * does not use the backend hooks; bias here is the plain, unfolded int32 bias.) */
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
/* Legacy 4x4 NPU backend (backend_npu_legacy.c, build with -DNRV_USE_NPU)
 * Overrides both hooks; the old entry points are kept as aliases because the
 * former bias_npu is exactly the folded bias used everywhere now.          */
/* ------------------------------------------------------------------ */
#ifdef NRV_USE_NPU
#ifndef NRV_NPU_N
#define NRV_NPU_N 4
#endif
/* Number of 4x4 NPU launches issued since reset (profiling). */
extern uint32_t nrv_npu_launches;
#endif
#define nrv_fc_s8_npu(x, K, W, wb, b, O, qp, y)          nrv_fc_s8(x, K, W, wb, b, O, qp, y)
#define nrv_conv2d_s8_npu(x, g, W, wb, b, qp, y, s)      nrv_conv2d_s8(x, g, W, wb, b, qp, y, s)

#ifdef __cplusplus
}
#endif
#endif /* NRV_NN_H */
