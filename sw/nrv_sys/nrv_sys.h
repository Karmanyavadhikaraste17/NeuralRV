/**
 * @file nrv_sys.h
 * @brief Zero-RTL, self-adapting C compute library for NeuralRV systolic hardware.
 *
 * A pure-C programmer includes only this header and calls standard linear algebra,
 * DSP, convolution, or NN primitives on ordinary row-major int8_t arrays. At runtime
 * the library discovers attached systolic hardware (CPU fallback, Legacy 4x4 MMIO
 * NPU, tight VexRiscv CFU, or loose NPU v2/v2.1 VMM + DMA), tiles arbitrary
 * (M, N, K) shapes cleanly into local SRAM limits, manages weight residency, and
 * selects the fastest execution path using a calibrated cost model.
 */
#ifndef NRV_SYS_H
#define NRV_SYS_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/** Primary systolic hardware discovered at boot by nrv_sys_init(). */
typedef enum {
    NRV_HW_CPU        = 0,
    NRV_HW_LEGACY_NPU = 1,
    NRV_HW_CFU        = 2,
    NRV_HW_VMM_V2     = 3,
    NRV_HW_VMM_V2_1   = 4
} nrv_hw_t;

/** Execution policy selector (AUTO uses the calibrated crossover cost model). */
typedef enum {
    NRV_DISPATCH_AUTO       = 0,
    NRV_DISPATCH_CPU        = 1,
    NRV_DISPATCH_SYSTOLIC   = 2,
    NRV_DISPATCH_CFU        = 3,
    NRV_DISPATCH_VMM        = 4,
    NRV_DISPATCH_LEGACY_NPU = 5
} nrv_dispatch_t;

/** Semantic weight-reuse hints for nrv_mat_bind() / nrv_matvec_i8(). */
typedef enum {
    NRV_REUSE_ONCE = 1,
    NRV_REUSE_LOW  = 8,
    NRV_REUSE_HIGH = 64
} nrv_reuse_t;

/** Probed hardware capabilities and runtime dispatch counters. */
typedef struct {
    nrv_hw_t primary_hw;
    uint8_t  has_legacy_npu;
    uint8_t  has_cfu;
    uint8_t  has_vmm;
    uint8_t  has_vmm_bp;
    uint8_t  has_dma;
    uint16_t vmm_n;
    uint16_t vmm_wmem_words;
    uint16_t vmm_xmem_words;
    uint16_t vmm_pd;
    uint16_t cfu_wbuf_words;
    uint32_t cpu_calls;
    uint32_t cfu_calls;
    uint32_t vmm_calls;
    uint32_t legacy_calls;
    uint32_t cache_hits;
    uint32_t cache_misses;
    uint32_t vmm_uploads;
} nrv_sys_caps_t;

/** Matrix descriptor wrapping standard row-major C weights (or packed 4-bit nibbles). */
typedef struct {
    const void *data;
    int         rows;
    int         cols;
    int         wbits;       /**< 8 = INT8 row-major, 4 = packed nibble pairs (CONTRACTS s.2) */
    int         calls_hint;  /**< expected repeated calls with the same matrix (>= 1) */
    uint32_t   *pack_buf;    /**< optional tile-layout scratch buffer for DMA upload */
    size_t      pack_words;  /**< capacity of pack_buf in 32-bit words */
} nrv_mat_t;

/** Spatial 2D convolution shape in NHWC layout (general filtering / stencils / CV). */
typedef struct {
    int in_h, in_w, in_c;
    int out_c;
    int k_h, k_w;
    int s_h, s_w;
    int pad_h, pad_w;
} nrv_conv2d_spec_t;

/**
 * Optional low-level HAL override table (used on host test harnesses or custom ports).
 * Compiled out on standard RISC-V targets unless NRV_SYS_ENABLE_MOCK_HAL is defined.
 */
typedef struct {
    int  (*probe)(nrv_sys_caps_t *caps);
    void (*vmm_write_wmem)(uint32_t base, const uint32_t *src, size_t words);
    void (*vmm_write_xmem)(uint32_t base, const uint32_t *src, size_t words);
    void (*vmm_dma_wmem)(uint32_t base, const uint32_t *src, size_t words);
    int  (*vmm_run_raw)(uint32_t wbase, uint32_t xbase, uint32_t kt,
                        uint32_t row_en, int w4, int clear_acc, int zskip,
                        int32_t *acc_out, int n_acc);
    void (*cfu_matvec)(const void *W, int stride, const int8_t *x, int32_t *acc,
                       int rows, int cols, int wbits, int reuse);
    int  (*legacy_matvec)(const int8_t *W, int stride, const int8_t *x,
                          const int32_t *bias, int32_t *y, int M, int K);
} nrv_sys_hal_t;

/* ---- Lifecycle, introspection & dispatch policy ---- */

/** Probe attached hardware (idempotent) and initialize runtime state. Returns primary_hw. */
int nrv_sys_init(nrv_sys_caps_t *caps_out);

/** Return read-only pointer to current runtime capabilities and dispatch counters. */
const nrv_sys_caps_t *nrv_sys_caps(void);

/** Reset dispatch and cache telemetry counters inside nrv_sys_caps(). */
void nrv_sys_reset_stats(void);

/** Invalidate on-chip WMEM / CFU WBUF residency caches (call if a static W array changes). */
void nrv_sys_invalidate(void);

/** Override global dispatch policy (default: NRV_DISPATCH_AUTO). */
void nrv_sys_set_dispatch(nrv_dispatch_t policy);
nrv_dispatch_t nrv_sys_get_dispatch(void);

/** Evaluate the runtime cost model for a shape without running math. */
nrv_dispatch_t nrv_sys_choose(int rows, int cols, int calls_hint, int packed_w4);

const char *nrv_sys_hw_name(nrv_hw_t hw);
const char *nrv_sys_dispatch_name(nrv_dispatch_t d);

#if !defined(__riscv) || defined(NRV_SYS_ENABLE_MOCK_HAL)
/** Register custom hardware callbacks (or NULL to restore default CPU/target HAL) and re-init. */
void nrv_sys_set_hal(const nrv_sys_hal_t *hal);
#endif

/* ---- Matrix binding & optional offline/DMA tile packing ---- */

/** Number of 32-bit tile words needed to pre-pack an (rows x cols) matrix for VMM DMA. */
size_t nrv_mat_pack_words(int rows, int cols, int wbits);

/** Wrap an ordinary row-major int8_t[rows * cols] matrix (zero copy, zero allocation). */
nrv_mat_t nrv_mat_bind(const int8_t *W, int rows, int cols, int calls_hint);

/** Wrap packed 4-bit nibble pairs in CONTRACTS s.2 layout: byte[p*cols+k] = (ch 2p+1)<<4 | ch 2p. */
nrv_mat_t nrv_mat_bind_packed4(const uint8_t *W_packed, int rows, int cols, int calls_hint);

/**
 * Optionally pre-pack *mat into caller-provided scratch buffer in VMM tile order.
 * Returns 0 on success, -1 if scratch is NULL or smaller than nrv_mat_pack_words().
 * Computation remains valid either way.
 */
int nrv_mat_prepare(nrv_mat_t *mat, uint32_t *scratch, size_t scratch_words);

/* ---- General-purpose pure-C compute primitives ---- */

/** Exact INT32 matrix-vector multiply: y[r] = (bias?bias[r]:0) + sum_k W[r][k] * x[k]. */
void nrv_matvec_mat(const nrv_mat_t *W, const int8_t *x, const int32_t *bias, int32_t *y);

/** Convenience wrapper over ordinary C row-major int8_t[rows * cols] array. */
void nrv_matvec_i8(const int8_t *W, const int8_t *x, const int32_t *bias,
                   int32_t *y, int rows, int cols, int calls_hint);

/** Fixed-point quantized GEMV: y[r] = clamp(round_rshift(acc[r], rshift), out_min, out_max). */
void nrv_gemv_q8(const nrv_mat_t *W, const int8_t *x, const int32_t *bias,
                 int8_t *y, int rshift, int32_t out_min, int32_t out_max);

/**
 * Exact INT32 matrix-matrix multiply:
 *   C[m * ldc + n] = (bias_m ? bias_m[m] : 0) + sum_{k=0..K-1} A[m * lda + k] * B[k * ldb + n].
 * Blocks A into local SRAM tiles across N columns of B for weight-stationary reuse.
 */
void nrv_gemm_i8(int M, int N, int K,
                 const int8_t *A, int lda,
                 const int8_t *B, int ldb,
                 const int32_t *bias_m,
                 int32_t *C, int ldc);

/** Quantized INT8 matrix-matrix multiply with rounding right-shift and clamp. */
void nrv_gemm_q8(int M, int N, int K,
                 const int8_t *A, int lda,
                 const int8_t *B, int ldb,
                 const int32_t *bias_m,
                 int8_t *C, int ldc,
                 int rshift, int32_t out_min, int32_t out_max);

/**
 * Multi-channel causal 1D FIR filter bank:
 *   y[ch * x_len + t] = (bias ? bias[ch] : 0) + sum_{k=0..n_taps-1} taps[ch * n_taps + k] * x[t - k]
 * (with x[idx] = 0 for idx < 0). All n_ch filters share the delay window on systolic passes.
 */
void nrv_fir_i32(const int8_t *x, int x_len,
                 const int8_t *taps_ch_first, int n_ch, int n_taps,
                 const int32_t *bias, int32_t *y_ch_first);

/** Quantized INT8 multi-channel causal 1D FIR filter bank clamped to [-128, 127]. */
void nrv_fir_i8(const int8_t *x, int x_len,
                const int8_t *taps_ch_first, int n_ch, int n_taps,
                const int32_t *bias, int8_t *y_ch_first, int rshift);

/**
 * Multi-template 1D valid cross-correlation (matched filtering):
 *   out_len = sig_len - tmpl_len + 1
 *   out[m * out_len + s] = sum_{k=0..tmpl_len-1} tmpl[m * tmpl_len + k] * sig[s + k]
 */
void nrv_corr1d_i32(const int8_t *sig, int sig_len,
                    const int8_t *tmpl, int n_tmpl, int tmpl_len,
                    int32_t *out);

/**
 * General NHWC 2D spatial convolution (Sobel / Gaussian / arbitrary stencil filters):
 *   x[in_h, in_w, in_c], W_ohwi[out_c, k_h, k_w, in_c], y[out_h, out_w, out_c].
 */
void nrv_conv2d_raw_i32(const int8_t *x, const nrv_conv2d_spec_t *spec,
                        const int8_t *W_ohwi, const int32_t *bias, int32_t *y);

/** Quantized INT8 NHWC 2D convolution with rounding right-shift and clamp. */
void nrv_conv2d_raw_i8(const int8_t *x, const nrv_conv2d_spec_t *spec,
                       const int8_t *W_ohwi, const int32_t *bias, int8_t *y,
                       int rshift, int32_t out_min, int32_t out_max);

#ifdef __cplusplus
}
#endif
#endif /* NRV_SYS_H */
