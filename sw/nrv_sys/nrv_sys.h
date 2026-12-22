/**
 * @file nrv_sys.h
 * @brief Zero-RTL, self-adapting C compute runtime over NeuralRV systolic back-ends.
 *
 * CONTRACTS (enforced across CPU, tight CFU, loose VMM bus, and Legacy 4x4 NPU):
 *   G1 Exactness   : every MAC result equals sum_k A[m][k]*X[n][k] mod 2^32 in int32,
 *                    bit-identical across backends, plans, loop orders, and K-slabs.
 *   G2 Bounded HW  : the RTL silently wraps XMEM/WMEM addresses on overflow; software
 *                    planning strictly caps every job to local SRAM or falls back to CPU.
 *   G3 No malloc   : all scratch comes from a caller-owned arena (or compact static default).
 *   G4 Single owner: non-reentrant; caller must not invoke concurrently or from ISRs.
 *   G5 No ptr cache: raw pointers are NEVER cached across calls by address comparison. Weight
 *                    residency lives strictly inside an explicit NRV_W_CONST nrv_plan_t.
 *   G6 Exact prec  : default is W8A8; bit-plane execution is allowed only when all |w|<=119
 *                    is proven at plan time (or explicitly requested for pre-split weights).
 *
 * Layout convention (channels-last, matching nrv_nn and NRV contracts):
 *   A : M x K row-major weights, leading dimension lda >= K
 *   X : N x K row-major activation vectors, leading dimension ldx >= K
 *   Y : N x M row-major int32 outputs, Y[n][m] = sum_k A[m][k]*X[n][k], ldy >= M
 *   (Textbook C[M][N] = A[M][K]*B[K][N] is provided directly by nrv_gemm_i8().)
 */
#ifndef NRV_SYS_H
#define NRV_SYS_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* ------------------------------------------------------------------ 1. status */
typedef enum {
    NRV_OK            = 0,
    NRV_E_ARG         = -1, /**< null pointer, non-positive dim, or ld < extent */
    NRV_E_NOMEM       = -2, /**< arena too small for the requested NRV_W_CONST plan */
    NRV_E_UNSUPPORTED = -3, /**< explicitly requested backend/BP cannot be met */
    NRV_E_HW          = -4, /**< accelerator timeout; plan demoted to CPU */
    NRV_E_STATE       = -5  /**< nrv_sys_init() not called, or plan invalid/released */
} nrv_status_t;

/* ---------------------------------------------------- 2. runtime capabilities */
typedef struct {
    uint8_t  has_vmm;        /**< NRV_ID == "NRV2" at platform VMM base */
    uint8_t  has_cfu;        /**< cfu_id() == "NRCF" (probed only on VexRiscv target) */
    uint8_t  has_dma;        /**< memory-to-VMM DMA path present */
    uint8_t  has_bp;         /**< NRV_FEATURES bit 0 (v2.1 bit-plane jobs) */
    uint8_t  has_legacy_npu; /**< legacy 4x4 MMIO systolic array detected in slot 4 */
    uint8_t  vmm_n;          /**< array rows N = NRV_INFO[31:24] */
    uint8_t  bp_pd;          /**< max BP outputs/job = NRV_FEATURES[21:16] */
    uint16_t vmm_wmem_words; /**< NRV_INFO[23:12] (each word holds N bytes) */
    uint16_t vmm_xmem_words; /**< NRV_INFO[11:0] */
    uint16_t cfu_wbuf_words; /**< CFU WBUF depth (256 words on LiteX; 0 otherwise) */
} nrv_caps_t;

typedef enum {
    NRV_F_NONE      = 0,
    NRV_F_CPU_ONLY  = 1u << 0, /**< force portable CPU execution everywhere */
    NRV_F_CALIBRATE = 1u << 1, /**< run micro-probe calibration inside init */
    NRV_F_TRACE     = 1u << 2  /**< record cycles and predictions in nrv_stats_t */
} nrv_init_flags_t;

typedef struct {
    void     *arena;            /**< caller scratch, 4-byte aligned; NULL -> built-in arena */
    size_t    arena_bytes;      /**< ignored when arena == NULL */
    uint32_t  flags;            /**< bitmask of nrv_init_flags_t */
    uint32_t (*cycle_counter)(void); /**< NULL -> mcycle CSR on RISC-V */
} nrv_cfg_t;

nrv_status_t      nrv_sys_init(const nrv_cfg_t *cfg); /**< idempotent */
const nrv_caps_t *nrv_sys_caps(void);
nrv_status_t      nrv_sys_calibrate(void);

/* ------------------------------------------------------------------- 3. plans */
typedef enum {
    NRV_BE_AUTO  = 0,
    NRV_BE_CPU   = 1,
    NRV_BE_TIGHT = 2, /**< VexRiscv CFU (streaming or WBUF-resident) */
    NRV_BE_LOOSE = 3  /**< Bus-attached VMM (PIO or DMA); falls back on Legacy if present only on CPU override */
} nrv_backend_t;

typedef enum {
    NRV_W_MUTABLE = 0,      /**< weights may change between calls: never cached */
    NRV_W_CONST   = 1u << 0 /**< weights constant while plan lives: pack/keep copy */
} nrv_wflags_t;

typedef enum {
    NRV_PREC_EXACT      = 0, /**< exact W8A8 (default) */
    NRV_PREC_ALLOW_BP   = 1, /**< allow hi/lo bit-planes if |w|<=119 scan + HW pass */
    NRV_PREC_REQUIRE_BP = 2, /**< fail NRV_E_UNSUPPORTED if BP exactness/HW unavailable */
    NRV_PREC_PACKED4    = 3  /**< A holds CONTRACTS s.2 packed nibbles ((M+1)/2 x K) */
} nrv_prec_t;

typedef struct {
    const void   *A;      /**< M x K int8_t (or packed uint8_t if NRV_PREC_PACKED4) */
    int32_t       M, K, lda;
    int32_t       n_hint; /**< expected reuse vector count (1=FC, pixels=Conv) */
    uint32_t      wflags; /**< nrv_wflags_t */
    uint32_t      prec;   /**< nrv_prec_t */
    nrv_backend_t force;  /**< NRV_BE_AUTO except tests/benchmarks */
} nrv_gemm_desc_t;

#define NRV_PLAN_BYTES 128
typedef struct {
    uintptr_t _align;
    uint8_t   opaque[NRV_PLAN_BYTES - sizeof(uintptr_t)];
} nrv_plan_t;

typedef struct {
    nrv_backend_t backend;           /**< selected backend */
    uint16_t      m_blocks;          /**< ceil(M / N) */
    uint16_t      k_slabs;           /**< equalized K-slabs S (>= 1) */
    uint16_t      slab_words;        /**< max kt words (4 int8 each) per slab */
    uint16_t      cols_per_chunk;    /**< cb: X vectors resident per XMEM fill */
    uint32_t      arena_bytes;       /**< bytes owned in arena by this plan */
    uint32_t      pred_cycles_first; /**< predicted first run cycles for n_hint vecs */
    uint32_t      pred_cycles_next;  /**< predicted subsequent run cycles */
    uint8_t       loop_order_w_stat; /**< 1 = W-stationary, 0 = X-stationary */
    uint8_t       bp_exact;          /**< 1 = verified |w|<=119 exact hi+lo bit-plane */
} nrv_plan_info_t;

nrv_status_t nrv_gemm_plan(nrv_plan_t *plan, const nrv_gemm_desc_t *desc);
nrv_status_t nrv_gemm_run(const nrv_plan_t *plan, const int8_t *X, int32_t ldx,
                          int32_t N, int32_t *Y, int32_t ldy);
nrv_status_t nrv_plan_info(const nrv_plan_t *plan, nrv_plan_info_t *out);
void         nrv_plan_release(nrv_plan_t *plan);

/* ----------------------------------------------------- 4. one-shot workloads */
nrv_status_t nrv_gemv_i8(const int8_t *A, int32_t M, int32_t K, int32_t lda,
                         const int8_t *x, int32_t *y);
nrv_status_t nrv_gemm_i8(const int8_t *A, const int8_t *B, int32_t *C,
                         int32_t M, int32_t N, int32_t K,
                         int32_t lda, int32_t ldb, int32_t ldc);

/* --------------------------------------------------------- 5. DSP / stencil */
/** Valid-mode channels-last 1D cross-correlation via banded-Toeplitz lowering.
 *  x: L x C, h: F x T x C, y: F x Lout (Lout = (L - T)/stride + 1). */
nrv_status_t nrv_corr1d_i8(const int8_t *h, int32_t F, int32_t T, int32_t C,
                           const int8_t *x, int32_t L, int32_t stride,
                           int32_t *y, int32_t ldy);

/** Valid-mode channels-last 1D convolution (FIR, taps time-reversed). */
nrv_status_t nrv_fir_i8(const int8_t *h, int32_t F, int32_t T, int32_t C,
                        const int8_t *x, int32_t L, int32_t stride,
                        int32_t *y, int32_t ldy);

typedef struct {
    int32_t H, W, Cin, Cout, KH, KW, stride_h, stride_w, pad_t, pad_l, pad_b, pad_r;
    int8_t  pad_val;
} nrv_conv2d_geo_t;

/** General NHWC 2D convolution / stencil -> raw int32 y[OH][OW][Cout]. */
nrv_status_t nrv_conv2d_raw_i8(const nrv_conv2d_geo_t *g, const int8_t *x,
                               const int8_t *k, int32_t *y);

/* --------------------------------------------------- 6. cost model & stats */
typedef struct {
    uint32_t cpu_per_mac_x16;
    uint32_t cfu_per_mac_x16;
    uint32_t cfu_ragged_x16;
    uint32_t vmm_per_job;
    uint32_t vmm_per_w_word_pio, vmm_per_w_word_dma, vmm_dma_setup;
    uint32_t vmm_per_x_word;
    uint32_t fixed_cpu, fixed_cfu, fixed_vmm;
} nrv_cost_t;

const nrv_cost_t *nrv_sys_cost(void);
void              nrv_sys_set_cost(const nrv_cost_t *c);

typedef struct {
    uint32_t runs[4];
    uint32_t cycles[4];
    uint32_t pred_cycles[4];
    uint32_t w_words, x_words, acc_reads, jobs, cpu_fallbacks;
} nrv_stats_t;

const nrv_stats_t *nrv_sys_stats(void);
void               nrv_sys_stats_clear(void);

const char *nrv_sys_backend_name(nrv_backend_t b);

/* ----------------- Optional host simulation / custom HAL override hooks */
typedef struct {
    int  (*probe)(nrv_caps_t *caps);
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

#if !defined(__riscv) || defined(NRV_SYS_ENABLE_MOCK_HAL)
void nrv_sys_set_hal(const nrv_sys_hal_t *hal);
#endif

/** Helper for NRV_PREC_PACKED4 / NRV_F_LEGACY legacy self-test if needed. */
nrv_status_t nrv_sys_legacy_matvec(const int8_t *A, int32_t M, int32_t K, int32_t lda,
                                   const int8_t *x, int32_t *y);

#ifdef __cplusplus
}
#endif
#endif /* NRV_SYS_H */
