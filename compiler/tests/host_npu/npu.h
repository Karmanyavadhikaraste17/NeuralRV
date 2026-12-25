/* Host emulator of the sw/hal/npu.h API (same prototypes) for testing the
 * NRV_USE_NPU path on a PC.  Semantics mirror rtl/npu_systolic_array.v:
 *   out[r] = sum_c W[r][c] * act[c] (+ bias[r] if enabled), int32. */
#ifndef NPU_H
#define NPU_H
#include <stdint.h>
int npu_is_legacy(void);
void npu_load_weight_row(int buf, int row, int8_t w0, int8_t w1, int8_t w2, int8_t w3);
void npu_set_activations(int buf, int8_t a0, int8_t a1, int8_t a2, int8_t a3);
void npu_set_bias(int buf, int col, int32_t bias);
void npu_launch(int buf, int use_bias, int use_relu);
void npu_wait_done(void);
int32_t npu_read_result(int buf, int col);
#endif
