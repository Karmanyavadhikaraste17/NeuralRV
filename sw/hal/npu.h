/**
 * ============================================================================
 * @file npu.h
 * @brief Neural Processing Unit (NPU) Hardware Abstraction Layer (Phase 2 MMIO)
 *
 * @details
 * This module provides the direct register and memory-mapped interface (MMIO)
 * for the NeuralRV 4x4 INT8 Systolic Array hardware accelerator.
 *
 * Hardware Architecture & Dataflow:
 *   - Topology: 4x4 mesh of processing elements (PEs) with weight-stationary or
 *     output-stationary multiply-accumulate (MAC) units.
 *   - Precision: INT8 inputs (weights and activations) with 32-bit signed accumulation.
 *   - Dual Ping-Pong SRAM Buffers (Buffer 0 and Buffer 1, 1 KB each):
 *     Enables overlap of computation on Buffer A while CPU/DMA stages the next
 *     activation/weight tile into Buffer B.
 *   - Built-in Post-Processing: Hardware bias vector addition and non-linear
 *     Rectified Linear Unit (ReLU) clamping.
 * ============================================================================
 */

#ifndef NPU_H
#define NPU_H

#include "soc.h"

/**
 * @brief 1 if slot 4 holds this (legacy) array, 0 if it holds the NPU v2, whose registers are different.
 *
 * Call it before weights are loaded: it clears weight row 0 of buffer A.
 */
int npu_is_legacy(void);

/**
 * @brief Load one row of 4 packed INT8 weights into an NPU SRAM buffer.
 *
 * Packs four 8-bit weight values into a single 32-bit word and stores it
 * at the corresponding row offset in the designated Ping-Pong buffer.
 *
 * @param buf Target buffer ID (0 for Buffer A, 1 for Buffer B).
 * @param row Matrix row index (0..3).
 * @param w0  Weight value for column 0 (INT8).
 * @param w1  Weight value for column 1 (INT8).
 * @param w2  Weight value for column 2 (INT8).
 * @param w3  Weight value for column 3 (INT8).
 */
void npu_load_weight_row(int buf, int row, int8_t w0, int8_t w1, int8_t w2, int8_t w3);

/**
 * @brief Set the 4-element INT8 activation vector in an NPU SRAM buffer.
 *
 * Packs four 8-bit activation values into a 32-bit word and writes it to
 * the activation input register of the designated buffer.
 *
 * @param buf Target buffer ID (0 for Buffer A, 1 for Buffer B).
 * @param a0  Activation value for index 0 (INT8).
 * @param a1  Activation value for index 1 (INT8).
 * @param a2  Activation value for index 2 (INT8).
 * @param a3  Activation value for index 3 (INT8).
 */
void npu_set_activations(int buf, int8_t a0, int8_t a1, int8_t a2, int8_t a3);

/**
 * @brief Set the 32-bit bias value for a specific accumulator column.
 *
 * @param buf  Target buffer ID (0 for Buffer A, 1 for Buffer B).
 * @param col  Target column index (0..3).
 * @param bias Signed 32-bit bias value.
 */
void npu_set_bias(int buf, int col, int32_t bias);

/**
 * @brief Launch asynchronous systolic array matrix computation in hardware.
 *
 * Programs the NPU_CTRL register with the start pulse, selected buffer,
 * and optional activation functions.
 *
 * @param buf      Active buffer index to compute (0 = Buffer A, 1 = Buffer B).
 * @param use_bias 1 to enable hardware bias addition, 0 to bypass.
 * @param use_relu 1 to enable hardware ReLU activation, 0 to bypass.
 */
void npu_launch(int buf, int use_bias, int use_relu);

/**
 * @brief Poll until the NPU hardware execution finishes.
 *
 * Spins on the NPU_STATUS register until the BUSY bit is deasserted.
 */
void npu_wait_done(void);

/**
 * @brief Read the accumulated 32-bit result for an output column.
 *
 * @param buf Target buffer ID (0 for Buffer A, 1 for Buffer B).
 * @param col Column index (0..3).
 *
 * @return 32-bit signed accumulated output.
 */
int32_t npu_read_result(int buf, int col);

/**
 * @brief Perform a complete synchronous 4x4 matrix-vector multiplication.
 *
 * High-level driver helper that loads weights and activations into Buffer 0,
 * launches hardware execution, waits for completion, and returns the 4 results.
 *
 * @param[in]  weights     4x4 matrix of INT8 weights (row-major).
 * @param[in]  activations 4-element vector of INT8 input activations.
 * @param[out] results     4-element array of 32-bit accumulated outputs.
 */
void npu_matmul_4x4(const int8_t weights[4][4],
                     const int8_t activations[4],
                     int32_t results[4]);

#endif /* NPU_H */

