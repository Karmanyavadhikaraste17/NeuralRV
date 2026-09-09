/* ===================================================================
 * npu.c - NPU Systolic Array Driver Implementation (Phase 2 Ping-Pong)
 * =================================================================== */
#include "npu.h"

void npu_load_weight_row(int buf, int row, int8_t w0, int8_t w1, int8_t w2, int8_t w3) {
    NPU_WEIGHT(buf, row) = pack_int8x4(w0, w1, w2, w3);
}

void npu_set_activations(int buf, int8_t a0, int8_t a1, int8_t a2, int8_t a3) {
    NPU_ACT(buf) = pack_int8x4(a0, a1, a2, a3);
}

void npu_set_bias(int buf, int col, int32_t bias) {
    NPU_BIAS(buf, col) = bias;
}

void npu_launch(int buf, int use_bias, int use_relu) {
    uint32_t cmd = NPU_CTRL_START;
    if (buf) cmd |= NPU_CTRL_BUF_SEL;
    if (use_bias) cmd |= NPU_CTRL_EN_BIAS;
    if (use_relu) cmd |= NPU_CTRL_EN_RELU;
    
    NPU_CTRL = cmd;
}

void npu_wait_done(void) {
    while (NPU_STATUS & NPU_STATUS_BUSY)
        ;
}

int32_t npu_read_result(int buf, int col) {
    return (int32_t)NPU_OUT(buf, col);
}

void npu_matmul_4x4(const int8_t weights[4][4],
                     const int8_t activations[4],
                     int32_t results[4])
{
    int buf = 0; // Using Buffer 0 for simplicity

    for (int row = 0; row < 4; row++) {
        npu_load_weight_row(buf, row, weights[row][0], weights[row][1],
                            weights[row][2], weights[row][3]);
    }

    npu_set_activations(buf, activations[0], activations[1],
                        activations[2], activations[3]);

    for (int col = 0; col < 4; col++) {
        npu_set_bias(buf, col, 0);
    }

    npu_launch(buf, 0, 0);
    npu_wait_done();

    for (int i = 0; i < 4; i++) {
        results[i] = npu_read_result(buf, i);
    }
}
