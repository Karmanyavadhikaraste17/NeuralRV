/**
 * @file nrv_npu.h
 * @brief Driver for the 4x4 INT8 systolic NPU (rtl/axi4_npu_slave.v).
 *
 * Programming model (Dec-2026 rtl/axi4_npu_slave.v, docs/MEMORY_MAP.md):
 *  1. write W[r] (4 x int8 per word) at +4r, x at +0x10, bias[r] at +0x14+4r of
 *     buffer A (+0x000) or B (+0x400);
 *  2. write CTRL = START | BUF_SEL | EN_BIAS | ACT;
 *  3. wait until CMDS_DONE increments, read y[r] at +0x24+4r.
 *  y[r] = act(sum_c W[r][c] * x[c] + bias[r]). The NPU IRQ is not wired to the
 *  CPU, so the driver polls. Results are pre-filled with a sentinel so a command
 *  that silently did nothing is reported as ::NRV_NPU_ERR_NO_RESULT.
 *
 * On a chip with the NPU v2 (NRV_NPU_V2) the same functions run the job as a W8A8 job of that array; bias is added by the CPU.
 *
 * The generic nrv_npu_matvec() tiles any M x K INT8 matrix into 4x4 blocks and
 * accumulates partial sums in INT32 on the CPU; nrv_npu_matvec_ref() is the
 * bit-exact CPU reference used by the self-test example.
 */
#ifndef NRV_NPU_H
#define NRV_NPU_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define NRV_NPU_DIM 4   /**< systolic array is NRV_NPU_DIM x NRV_NPU_DIM */

/** Status codes. */
typedef enum {
    NRV_NPU_OK = 0,
    NRV_NPU_ERR_TIMEOUT = -1,    /**< engine never went idle */
    NRV_NPU_ERR_NO_RESULT = -2,  /**< no OUT area was written by the engine */
    NRV_NPU_ERR_SIZE = -3        /**< the chip has an NPU v2 that is not 4x4: use libnrv */
} nrv_npu_status_t;

/** Reset driver state (call once). */
void nrv_npu_init(void);

/**
 * One 4x4 tile on the NPU: y[r] = bias[r] + sum_c W[r][c] * x[c].
 * @param W     4x4 weights, row-major
 * @param x     4 activations
 * @param bias  4 biases or NULL
 * @param y     4 INT32 results
 */
nrv_npu_status_t nrv_npu_tile4(const int8_t W[NRV_NPU_DIM][NRV_NPU_DIM], const int8_t x[NRV_NPU_DIM],
                               const int32_t *bias, int32_t y[NRV_NPU_DIM]);

/**
 * y[M] = W[M][K] * x[K] (+ bias[M] if not NULL), W row-major INT8, any M,K >= 1.
 * Tiles into 4x4 NPU jobs, accumulates in INT32 on the CPU.
 */
nrv_npu_status_t nrv_npu_matvec(const int8_t *W, const int8_t *x, const int32_t *bias,
                                int32_t *y, int M, int K);

/** CPU reference with identical semantics (for verification / fallback). */
void nrv_npu_matvec_ref(const int8_t *W, const int8_t *x, const int32_t *bias,
                        int32_t *y, int M, int K);

/** Cycles the engine spent computing / loading since reset (PERF counters). */
uint64_t nrv_npu_perf_active(void);
uint64_t nrv_npu_perf_load(void);

#ifdef __cplusplus
}
#endif
#endif /* NRV_NPU_H */
