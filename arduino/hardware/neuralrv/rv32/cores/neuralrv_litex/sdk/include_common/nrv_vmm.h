/**
 * @file nrv_vmm.h
 * @brief Driver for the NPU v2 adaptive VMM (rtl/npu_v2/nrv_vmm_axi4.v).
 *
 * Present only in SoC builds with `define NRV_NPU_V2 (slot 4, 0x8000_3000, it
 * replaces the legacy 4x4 NPU - nrv_npu_* calls do NOT work on such a build).
 * Check with nrv_vmm_present().
 *
 * The engine computes y = W.(x - x_zp) for N=4 rows per pass, streamed over K in
 * chunks of 4, in W8A8 or W4A8 (two output channels per row), skips lanes/tiles
 * whose activation is zero, requantizes (bit-exact TFLite MBQM) and decides
 * confidence in hardware (margin = top1 - top2). An "exit layer" runs a cheap
 * pass A (W4A8, fewer rows) and, if the margin is below THRESH and the energy
 * BUDGET allows it, automatically re-runs pass B in W8A8.
 *
 * Register map: nrv_vmm_regs.h (verbatim copy of rtl/npu_v2/nrv_vmm_regs.h; the
 * top-level run_all_tests.sh checks they are identical).
 *
 * Memory layout (N = 4, one 32-bit word = 4 INT8 lanes):
 *  - XMEM word XBASE+kt, byte j = x[4*kt + j]
 *  - W8A8: WMEM word WBASE+4*kt+r, byte j = W[r][4*kt + j]
 *  - W4A8: WMEM word WBASE+4*kt+r, byte j = (W[2r+1][4kt+j] & 0xF) << 4 | (W[2r][4kt+j] & 0xF)
 */
#ifndef NRV_VMM_H
#define NRV_VMM_H

#include <stddef.h>
#include <stdint.h>
#include "nrv_vmm_regs.h"

#ifdef __cplusplus
extern "C" {
#endif

#define NRV_VMM_N        4u
#define NRV_VMM_ID_VALUE 0x4E525632u   /* "NRV2" */

/** 1 if the SoC was built with the NPU v2 in slot 4. */
int nrv_vmm_present(void);

/** Copy @p words 32-bit words into WMEM / XMEM starting at word @p base. */
void nrv_vmm_write_wmem(uint32_t base, const uint32_t *src, size_t words);
void nrv_vmm_write_xmem(uint32_t base, const uint32_t *src, size_t words);

/** Pack an INT8 matrix W[rows][K] (row-major, K % 4 == 0) as W8A8 words; dst needs rows*K/4 words. */
void nrv_vmm_pack_w8(uint32_t *dst, const int8_t *W, int rows, int K);
/** Pack an INT4 matrix W[2*rows][K] (values -8..7) as W4A8 words; dst needs rows*K/4 words. */
void nrv_vmm_pack_w4(uint32_t *dst, const int8_t *W, int rows, int K);
/** Pack an INT8 activation vector (K % 4 == 0); dst needs K/4 words. */
void nrv_vmm_pack_x(uint32_t *dst, const int8_t *x, int K);

/** Per-channel requantization parameters (table index c < 2N). */
void nrv_vmm_set_requant(int c, int32_t bias, int32_t m0, int shift);
/** Output zero point and clamp. */
void nrv_vmm_set_output(int32_t y_zp, int32_t act_min, int32_t act_max);

/** Confidence / energy policy. */
typedef struct {
    uint32_t threshold;  /**< exit if margin >= threshold (margin units of CONF_SRC) */
    uint32_t budget;     /**< energy budget level (hardware decrements on escalation) */
    uint32_t min_level;  /**< escalate only if budget >= min_level */
    uint32_t esc_cost;   /**< budget cost of one escalation */
} nrv_vmm_policy_t;
void nrv_vmm_set_policy(const nrv_vmm_policy_t *p);
uint32_t nrv_vmm_budget(void);
void nrv_vmm_set_budget(uint32_t b);

/** One exit-layer job: cheap pass A, optional automatic W8A8 pass B. */
typedef struct {
    uint32_t kt;          /**< K / 4 */
    uint32_t xbase;       /**< XMEM word base */
    int8_t   x_zp;        /**< activation zero point */
    uint32_t wbase_a;     /**< pass A weights (WMEM word base) */
    uint32_t rows_a;      /**< row-enable mask, pass A */
    uint32_t nout_a;      /**< outputs post-processed in pass A */
    uint32_t poff_a;      /**< parameter-table offset, pass A */
    int      w4_a;        /**< 1 = pass A in W4A8 */
    uint32_t wbase_b;     /**< pass B (W8A8) weights */
    uint32_t rows_b;
    uint32_t nout_b;
    uint32_t poff_b;
    int      auto_esc;    /**< 1 = escalate automatically */
    int      zskip;       /**< 1 = zero-skip / operand isolation */
    int      conf_acc32;  /**< 1 = confidence on INT32 accumulators, 0 = on INT8 outputs */
} nrv_vmm_job_t;

/** Result of a job. */
typedef struct {
    uint32_t status;      /**< raw STATUS */
    uint32_t top1;        /**< winning class index */
    uint32_t margin;      /**< top1 - top2 of the final pass */
    int      exited;      /**< pass A was confident enough */
    int      escalated;   /**< pass B (W8A8) ran */
    uint32_t seq_cycles;  /**< accelerator busy cycles (CNT_SEQ_CYC delta) */
} nrv_vmm_result_t;

/** Start a job (non-blocking). */
void nrv_vmm_start(const nrv_vmm_job_t *job);
/** 1 when the started job finished (STATUS.DONE). */
static inline int nrv_vmm_done(void) { return (NRV_VMM_REG(NRV_STATUS) & NRV_ST_DONE) ? 1 : 0; }
/** Start, wait (polling) and collect the result. Returns 0, or -1 on timeout. */
int nrv_vmm_run(const nrv_vmm_job_t *job, nrv_vmm_result_t *res);

/** Accumulator / requantized output of channel c from the last pass. */
static inline int32_t nrv_vmm_acc(int c)  { return (int32_t)NRV_VMM_REG(NRV_ACC(c)); }
static inline int32_t nrv_vmm_out8(int c) { return (int32_t)NRV_VMM_REG(NRV_OUT8(c)); }

/** Activity counters (energy accounting). */
typedef struct {
    uint32_t seq_cycles, core_cycles, lane_ops, gated_zero, gated_row,
             mode_switches, wmem_reads, xmem_reads, tiles_skipped, escalations, decisions;
} nrv_vmm_counters_t;
void nrv_vmm_read_counters(nrv_vmm_counters_t *c);
void nrv_vmm_clear_counters(void);

/* ------------------------------------------------------------------------
 * v2.1 bit-plane (BP) jobs - CONTRACTS.md 5, rtl/npu_v2/README.md "BP job".
 * W = 16*hi + lo (W in [-119,119]); cheap pass = hi plane (x16), escalation adds
 * the lo plane on top of the kept partial sums -> exact W8A8 result. Decision in
 * hardware from margin, THRESH, ENERGY_LEVEL, MIN_LEVEL, SKIP_LEVEL.
 * ---------------------------------------------------------------------- */

/** 1 if the accelerator implements BP jobs (FEATURES.BP); *pd gets the max outputs per job. */
int nrv_vmm_bp_supported(uint32_t *pd);

/** Number of WMEM words of one plane of a C x K BP layer (N = 4: T = ceil(C/8) tiles, K/4 chunks). */
static inline uint32_t nrv_vmm_bp_plane_words(int C, int K) { return (uint32_t)(((C + 7) / 8) * (K / 4) * 4); }

/** Split INT8 weights W[C][K] (K % 4 == 0) into hi/lo planes and pack both in the BP
 *  layout; hi/lo need nrv_vmm_bp_plane_words(C, K) words each. */
void nrv_vmm_pack_bp(uint32_t *hi, uint32_t *lo, const int8_t *W, int C, int K);
/** Same from one plane already packed like INT4 / nrv_nn (byte[p][k] = ch 2p+1 << 4 | ch 2p),
 *  i.e. the L*_WH / L*_WL arrays of a compiled model; K % 4 == 0. */
void nrv_vmm_pack_bp_plane(uint32_t *dst, const uint8_t *packed, int C, int K);

/** One BP job. */
typedef struct {
    uint32_t kt;            /**< K / 4 */
    uint32_t xbase;         /**< XMEM word base of x */
    int8_t   x_zp;          /**< activation zero point */
    uint32_t wbase_hi;      /**< WMEM word base of the hi plane */
    uint32_t wbase_lo;      /**< WMEM word base of the lo plane */
    uint32_t nout;          /**< C (<= PD) */
    uint32_t poff;          /**< parameter-table offset (BIAS/M0/SHIFT[(c + poff) mod PD]) */
    uint32_t threshold;     /**< EXIT if margin >= threshold */
    uint32_t min_level;     /**< ESCALATE only if level >= min_level */
    uint32_t skip_level;    /**< SKIP if level < skip_level (with skip_en) */
    uint32_t energy_level;  /**< written to ENERGY_LEVEL before START */
    int      auto_esc;      /**< allow ESCALATE */
    int      skip_en;       /**< allow SKIP */
    int      full;          /**< BP_FULL: always escalate (exact hidden layer) */
    int      zskip;         /**< zero-skip */
    int      conf_acc32;    /**< confidence on INT32 accumulators instead of INT8 outputs */
} nrv_vmm_bp_job_t;

typedef struct {
    uint32_t decision;      /**< NRV_DEC_EXIT / ESCALATE / ACCEPT / SKIP */
    int      top1;          /**< -1 if SKIP */
    uint32_t margin;
    uint32_t seq_cycles;    /**< accelerator busy cycles of the job */
} nrv_vmm_bp_result_t;

/** Start a BP job and wait (polling). Returns 0 or -1 on timeout. OUT8 / ACC (raw
 *  accumulators: 16*acc_hi, or 16*acc_hi + acc_lo when escalated) hold the result. */
int nrv_vmm_bp_run(const nrv_vmm_bp_job_t *job, nrv_vmm_bp_result_t *res);
/** Decision name ("EXIT", "ESCALATE", "ACCEPT_CHEAP", "SKIP"). */
const char *nrv_vmm_decision_name(uint32_t d);

#ifdef __cplusplus
}
#endif
#endif /* NRV_VMM_H */
