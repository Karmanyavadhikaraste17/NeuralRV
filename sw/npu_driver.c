/**
 * @file npu_driver.c
 * @brief Legacy npu_dense_layer() on top of the SDK NPU driver.
 *
 * The previous version assumed a 16x16 array and a DMA at an address that did
 * not exist; the hardware is a 4x4 INT8 array, which nrv_npu_matvec() tiles.
 */
#include <neuralrv.h>
#include "npu_driver.h"

#define MAX_DIM 64

void npu_init(void)
{
    nrv_npu_init();
}

void npu_dense_layer(const int8_t *X, const int8_t *W, const int32_t *B, int32_t *Y,
                     int in_features, int out_features, int apply_relu)
{
    static int8_t wt[MAX_DIM * MAX_DIM];      /* [out][in] for the SDK */
    if (in_features > MAX_DIM || out_features > MAX_DIM)
        return;
    for (int o = 0; o < out_features; o++)
        for (int i = 0; i < in_features; i++)
            wt[o * in_features + i] = W[i * out_features + o];
    if (nrv_npu_matvec(wt, X, B, Y, out_features, in_features) != NRV_NPU_OK)
        nrv_npu_matvec_ref(wt, X, B, Y, out_features, in_features);
    if (apply_relu)
        for (int o = 0; o < out_features; o++)
            if (Y[o] < 0)
                Y[o] = 0;
}
