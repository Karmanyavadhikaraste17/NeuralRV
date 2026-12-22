/**
 * @file nrv_sys_nn_bridge.c
 * @brief Strong CONTRACTS.md section 6 backend hooks wired through sw/nrv_sys.
 *
 * Uses explicit MUTABLE plans (preserving Contract G5 zero pointer-identity aliasing
 * hazard), automatic hardware probing, and strict XMEM/WMEM tiling.
 */
#include "nrv_sys.h"
#include "nrv_nn.h"
#include <stddef.h>

void nrv_backend_matvec_s8(const int8_t *W, const int8_t *x, int32_t *acc, int rows, int cols)
{
    (void)nrv_sys_caps();
    (void)nrv_gemv_i8(W, rows, cols, cols, x, acc);
}

static void run_packed4(const uint8_t *P, const int8_t *x, int32_t *acc, int rows, int cols)
{
    nrv_plan_t plan;
    nrv_gemm_desc_t d = { P, rows, cols, cols, 1, NRV_W_MUTABLE, NRV_PREC_PACKED4, NRV_BE_AUTO };
    if (nrv_gemm_plan(&plan, &d) == NRV_OK) {
        (void)nrv_gemm_run(&plan, x, cols, 1, acc, rows);
        nrv_plan_release(&plan);
    }
}

void nrv_backend_matvec_bp(const uint8_t *Whi_packed, const uint8_t *Wlo_packed, const int8_t *x,
                           int32_t *acc_hi, int32_t *acc_lo, int rows, int cols, int do_lo)
{
    (void)nrv_sys_caps();
    run_packed4(Whi_packed, x, acc_hi, rows, cols);
    if (do_lo)
        run_packed4(Wlo_packed, x, acc_lo, rows, cols);
}
