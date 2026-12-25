/**
 * ============================================================================
 * @file npu.c
 * @brief Neural Processing Unit (NPU) Driver Implementation (Phase 2 MMIO)
 *
 * @details
 * This driver module implements direct memory-mapped register interactions with
 * the NeuralRV 4x4 INT8 Systolic Array hardware accelerator. It handles weight
 * packing, activation staging, bias configuration, asynchronous compute launching,
 * completion polling, and result retrieval.
 * ============================================================================
 */

#include "npu.h"

int npu_is_legacy(void) {
    NPU_WEIGHT(0, 0) = 0;                        /* read-only in v2, which returns its ID "NRV2" here */
    return NPU_WEIGHT(0, 0) != 0x4E525632u;
}

/**
 * @brief Load four INT8 weights into a specific row of an NPU SRAM buffer.
 *
 * Packs the four 8-bit weights into a 32-bit word using little-endian byte ordering
 * and writes the word into the corresponding row of the selected Ping-Pong buffer.
 *
 * @param buf Target buffer index (0 = Buffer A, 1 = Buffer B).
 * @param row Matrix row index (0..3).
 * @param w0  Weight value for column 0.
 * @param w1  Weight value for column 1.
 * @param w2  Weight value for column 2.
 * @param w3  Weight value for column 3.
 */
void npu_load_weight_row(int buf, int row, int8_t w0, int8_t w1, int8_t w2, int8_t w3) {
    NPU_WEIGHT(buf, row) = pack_int8x4(w0, w1, w2, w3);
}

/**
 * @brief Stage a 4-element INT8 activation vector into an NPU SRAM buffer.
 *
 * Packs four input activations into a 32-bit word and writes to the buffer's
 * activation register offset (0x10).
 *
 * @param buf Target buffer index (0 = Buffer A, 1 = Buffer B).
 * @param a0  Activation value for index 0.
 * @param a1  Activation value for index 1.
 * @param a2  Activation value for index 2.
 * @param a3  Activation value for index 3.
 */
void npu_set_activations(int buf, int8_t a0, int8_t a1, int8_t a2, int8_t a3) {
    NPU_ACT(buf) = pack_int8x4(a0, a1, a2, a3);
}

/**
 * @brief Configure the 32-bit signed bias value for an accumulator column.
 *
 * @param buf  Target buffer index (0 = Buffer A, 1 = Buffer B).
 * @param col  Target column index (0..3).
 * @param bias Signed 32-bit bias value.
 */
void npu_set_bias(int buf, int col, int32_t bias) {
    NPU_BIAS(buf, col) = (uint32_t)bias;
}

/**
 * @brief Issue hardware command word to launch systolic array execution.
 *
 * Sets the NPU_CTRL_START bit, encodes the buffer selector, and enables or
 * disables bias addition and ReLU activation clamping.
 *
 * @param buf      Active buffer index (0 = Buffer A, 1 = Buffer B).
 * @param use_bias 1 to add bias vector to product, 0 to bypass.
 * @param use_relu 1 to clamp negative accumulated outputs to 0, 0 to bypass.
 */
void npu_launch(int buf, int use_bias, int use_relu) {
    uint32_t cmd = NPU_CTRL_START;
    if (buf) {
        cmd |= NPU_CTRL_BUF_SEL;
    }
    if (use_bias) {
        cmd |= NPU_CTRL_EN_BIAS;
    }
    if (use_relu) {
        cmd |= NPU_CTRL_EN_RELU;
    }
    NPU_CTRL = cmd;
}

/**
 * @brief Block execution until the systolic array finishes computing.
 *
 * Continuously polls the NPU_STATUS register until the NPU_STATUS_BUSY bit
 * is cleared by the hardware state machine.
 */
void npu_wait_done(void) {
    while ((NPU_STATUS & NPU_STATUS_BUSY) != 0) {
        /* Spin wait for systolic array pipeline flush */
    }
}

/**
 * @brief Read the accumulated 32-bit output for a designated column.
 *
 * @param buf Target buffer index (0 = Buffer A, 1 = Buffer B).
 * @param col Output column index (0..3).
 *
 * @return Signed 32-bit accumulated result.
 */
int32_t npu_read_result(int buf, int col) {
    return (int32_t)NPU_OUT(buf, col);
}

/**
 * @brief Execute a complete 4x4 matrix-vector multiplication synchronously.
 *
 * Sequences the entire operation:
 *   1. Writes 4 rows of packed weights into Buffer A.
 *   2. Writes packed activation vector into Buffer A.
 *   3. Clears column bias registers to zero.
 *   4. Launches the hardware accelerator without bias/ReLU.
 *   5. Waits for completion and copies the 4 outputs into the caller's array.
 *
 * @param[in]  weights     4x4 matrix of INT8 weights.
 * @param[in]  activations 4-element INT8 activation vector.
 * @param[out] results     4-element 32-bit integer array for computed outputs.
 */
void npu_matmul_4x4(const int8_t weights[4][4],
                     const int8_t activations[4],
                     int32_t results[4])
{
    const int buf = 0; /* Use Buffer A */

    /* Load 4 rows of weights */
    for (int row = 0; row < 4; row++) {
        npu_load_weight_row(buf, row, weights[row][0], weights[row][1],
                            weights[row][2], weights[row][3]);
    }

    /* Load 4 input activations */
    npu_set_activations(buf, activations[0], activations[1],
                        activations[2], activations[3]);

    /* Clear bias registers */
    for (int col = 0; col < 4; col++) {
        npu_set_bias(buf, col, 0);
    }

    /* Launch execution and wait for completion */
    npu_launch(buf, 0, 0);
    npu_wait_done();

    /* Retrieve 4 computed accumulator outputs */
    for (int i = 0; i < 4; i++) {
        results[i] = npu_read_result(buf, i);
    }
}

