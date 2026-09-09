/* ===================================================================
 * npu.h - NPU Systolic Array Driver API (Phase 2 Ping-Pong)
 * =================================================================== */
#ifndef NPU_H
#define NPU_H

#include "soc.h"

/* Load one row of 4 packed INT8 weights into a specific buffer. */
void npu_load_weight_row(int buf, int row, int8_t w0, int8_t w1, int8_t w2, int8_t w3);

/* Set activation vector (4 packed INT8 values) in a specific buffer. */
void npu_set_activations(int buf, int8_t a0, int8_t a1, int8_t a2, int8_t a3);

/* Set Bias value for a specific column in a specific buffer. */
void npu_set_bias(int buf, int col, int32_t bias);

/* Launch the NPU hardware controller asynchronously.
 * buf: 0 for Buffer A, 1 for Buffer B
 * use_bias: 1 to enable bias, 0 to disable
 * use_relu: 1 to enable relu, 0 to disable */
void npu_launch(int buf, int use_bias, int use_relu);

/* Poll until NPU computation is complete */
void npu_wait_done(void);

/* Read result from accumulator column in a specific buffer */
int32_t npu_read_result(int buf, int col);

/* High-level: Perform a complete 4x4 matrix vector multiply using Ping-Pong buffer 0. */
void npu_matmul_4x4(const int8_t weights[4][4],
                     const int8_t activations[4],
                     int32_t results[4]);

#endif /* NPU_H */
