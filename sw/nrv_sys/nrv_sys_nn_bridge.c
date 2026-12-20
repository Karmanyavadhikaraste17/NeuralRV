/**
 * @file nrv_sys_nn_bridge.c
 * @brief Strong CONTRACTS.md section 6 backend hooks wired through sw/nrv_sys.
 *
 * Linking this file alongside sw/nrv_nn/nrv_nn.c lets any nrvc-generated neural
 * network automatically probe the attached systolic hardware (NPU v2/v2.1 VMM,
 * LiteX CFU, Legacy 4x4 NPU, or CPU fallback), handle arbitrary (M, K) sizes
 * without falling back on WMEM/XMEM limits, and accelerate BOTH INT8 and
 * bit-plane / INT4 layers on NPU v2/v2.1.
 */
#include "nrv_sys.h"
#include "nrv_nn.h"

void nrv_backend_matvec_s8(const int8_t *W, const int8_t *x, int32_t *acc, int rows, int cols)
{
    nrv_mat_t mat = nrv_mat_bind(W, rows, cols, NRV_REUSE_HIGH);
    nrv_matvec_mat(&mat, x, NULL, acc);
}

void nrv_backend_matvec_bp(const uint8_t *Whi_packed, const uint8_t *Wlo_packed, const int8_t *x,
                           int32_t *acc_hi, int32_t *acc_lo, int rows, int cols, int do_lo)
{
    nrv_mat_t m_hi = nrv_mat_bind_packed4(Whi_packed, rows, cols, NRV_REUSE_HIGH);
    nrv_matvec_mat(&m_hi, x, NULL, acc_hi);
    if (do_lo) {
        nrv_mat_t m_lo = nrv_mat_bind_packed4(Wlo_packed, rows, cols, NRV_REUSE_HIGH);
        nrv_matvec_mat(&m_lo, x, NULL, acc_lo);
    }
}
