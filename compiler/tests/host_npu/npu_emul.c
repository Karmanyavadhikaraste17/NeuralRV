#include "npu.h"
#include <stdio.h>
#include <stdlib.h>
static int8_t W[2][4][4], A[2][4];
static int32_t B[2][4], OUT[2][4];
static int busy_buf = -1;           /* buffer whose launch has not been waited on */
static int pending_use_bias[2], pending_relu[2];
static void compute(int b) {
    for (int r = 0; r < 4; r++) {
        int32_t acc = 0;
        for (int c = 0; c < 4; c++) acc += (int32_t)W[b][r][c] * A[b][c];
        if (pending_use_bias[b]) acc += B[b][r];
        if (pending_relu[b] && acc < 0) acc = 0;
        OUT[b][r] = acc;
    }
}
int npu_is_legacy(void) { return 1; }
void npu_load_weight_row(int b, int r, int8_t w0, int8_t w1, int8_t w2, int8_t w3) {
    if (b == busy_buf) { fprintf(stderr, "npu_emul: write to busy buffer %d\n", b); exit(3); }
    W[b][r][0] = w0; W[b][r][1] = w1; W[b][r][2] = w2; W[b][r][3] = w3;
}
void npu_set_activations(int b, int8_t a0, int8_t a1, int8_t a2, int8_t a3) {
    if (b == busy_buf) { fprintf(stderr, "npu_emul: write to busy buffer %d\n", b); exit(3); }
    A[b][0] = a0; A[b][1] = a1; A[b][2] = a2; A[b][3] = a3;
}
void npu_set_bias(int b, int c, int32_t v) { B[b][c] = v; }
void npu_launch(int b, int ub, int ur) {
    if (busy_buf >= 0) { fprintf(stderr, "npu_emul: launch while busy\n"); exit(3); }
    pending_use_bias[b] = ub; pending_relu[b] = ur; compute(b); busy_buf = b;
}
void npu_wait_done(void) { busy_buf = -1; }
int32_t npu_read_result(int b, int c) {
    if (b == busy_buf) { fprintf(stderr, "npu_emul: read of busy buffer\n"); exit(3); }
    return OUT[b][c];
}
