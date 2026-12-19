#ifndef NRV_KERNELS_H
#define NRV_KERNELS_H
#include <stdint.h>

void nrv_mv_sw  (const int8_t *W, const int8_t *x, const int32_t *bias, int32_t x_zp, int M, int K, int32_t *acc);
void nrv_mv_mmio(const int8_t *W, const int8_t *x, const int32_t *bias, int32_t x_zp, int M, int K, int32_t *acc);
void nrv_mv_cfu (const int8_t *W, const int8_t *x, const int32_t *bias, int32_t x_zp, int M, int K, int32_t *acc);
void nrv_mv_sw_u4  (const int8_t *W, const int8_t *x, const int32_t *bias, int32_t x_zp, int M, int K, int32_t *acc);
void nrv_mv_mmio_u4(const int8_t *W, const int8_t *x, const int32_t *bias, int32_t x_zp, int M, int K, int32_t *acc);
void nrv_mv_cfu_u4 (const int8_t *W, const int8_t *x, const int32_t *bias, int32_t x_zp, int M, int K, int32_t *acc);
void nrv_mv_npu (const int8_t *W, const int8_t *x, const int32_t *bias, const int32_t *rowcorr, int M, int K, int32_t *acc);
void nrv_npu_rowcorr(const int8_t *W, int32_t x_zp, int M, int K, int32_t *rowcorr);
uint32_t nrv_dot4_id(void);

#endif
