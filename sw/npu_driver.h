/**
 * @file npu_driver.h
 * @brief Legacy dense-layer API, now a thin wrapper over the NeuralRV SDK
 *        (sdk/include/nrv_npu.h). New code should call nrv_npu_matvec() directly.
 */
#ifndef NPU_DRIVER_H
#define NPU_DRIVER_H

#include <stdint.h>

/** Reset driver state. */
void npu_init(void);

/**
 * Y[out] = act(sum_in X[in] * W[in][out] + B[out]).
 * @param W  row-major [in_features][out_features] (legacy layout)
 * @param B  bias or NULL
 * @param apply_relu  clamp negatives to 0
 */
void npu_dense_layer(const int8_t *X, const int8_t *W, const int32_t *B, int32_t *Y,
                     int in_features, int out_features, int apply_relu);

#endif /* NPU_DRIVER_H */
