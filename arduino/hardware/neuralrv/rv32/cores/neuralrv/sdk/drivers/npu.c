/**
 * @file npu.c
 * @brief 4x4 systolic NPU driver (see nrv_npu.h for the programming model).
 */
#include <stddef.h>
#include "nrv_npu.h"
#include "nrv_timer.h"
#include "neuralrv_regs.h"

#define NPU_WORD(off) (*(volatile uint32_t *)(NRV_NPU_BASE + (off)))
#define OFF_W(r)      (0x00u + 4u * (r))
#define OFF_ACT       0x10u
#define OFF_BIAS(c)   (0x14u + 4u * (c))
#define OFF_OUT(c)    (0x24u + 4u * (c))
#define SENTINEL      0x80000000u
#define TIMEOUT_CYC   100000u

static uint32_t pack4(const int8_t v[4])
{
    return (uint32_t)(uint8_t)v[0] | ((uint32_t)(uint8_t)v[1] << 8) |
           ((uint32_t)(uint8_t)v[2] << 16) | ((uint32_t)(uint8_t)v[3] << 24);
}

void nrv_npu_init(void)
{
    NRV_NPU_STATUS = NRV_NPU_STATUS_OVERFLOW_Msk;       /* clear sticky overflow */
}

static int npu_wait_done(uint32_t done_before)
{
    uint32_t t0 = nrv_timer_now32();
    while (NRV_NPU_CMDS_DONE == done_before) {
        if ((uint32_t)(nrv_timer_now32() - t0) > TIMEOUT_CYC)
            return -1;
    }
    return 0;
}

nrv_npu_status_t nrv_npu_tile4(const int8_t W[NRV_NPU_DIM][NRV_NPU_DIM], const int8_t x[NRV_NPU_DIM],
                               const int32_t *bias, int32_t y[NRV_NPU_DIM])
{
    const uint32_t b = 0;                               /* buffer A */
    for (uint32_t r = 0; r < NRV_NPU_DIM; r++) {
        NPU_WORD(b + OFF_W(r)) = pack4(W[r]);
        NPU_WORD(b + OFF_BIAS(r)) = bias ? (uint32_t)bias[r] : 0u;
        NPU_WORD(b + OFF_OUT(r)) = SENTINEL;
    }
    NPU_WORD(b + OFF_ACT) = pack4(x);
    uint32_t done = NRV_NPU_CMDS_DONE;
    NRV_NPU_CTRL = NRV_NPU_CTRL_START_Msk | (bias ? NRV_NPU_CTRL_EN_BIAS_Msk : 0u);
    if (npu_wait_done(done))
        return NRV_NPU_ERR_TIMEOUT;
    int written = 0;
    for (uint32_t r = 0; r < NRV_NPU_DIM; r++) {
        uint32_t v = NPU_WORD(b + OFF_OUT(r));
        written |= (v != SENTINEL);
        y[r] = (int32_t)v;
    }
    return written ? NRV_NPU_OK : NRV_NPU_ERR_NO_RESULT;
}

nrv_npu_status_t nrv_npu_matvec(const int8_t *W, const int8_t *x, const int32_t *bias,
                                int32_t *y, int M, int K)
{
    int8_t tile[NRV_NPU_DIM][NRV_NPU_DIM];
    int8_t xt[NRV_NPU_DIM];
    int32_t part[NRV_NPU_DIM];
    for (int m0 = 0; m0 < M; m0 += NRV_NPU_DIM) {
        int32_t acc[NRV_NPU_DIM] = {0, 0, 0, 0};
        for (int k0 = 0; k0 < K; k0 += NRV_NPU_DIM) {
            for (int r = 0; r < NRV_NPU_DIM; r++) {
                xt[r] = (k0 + r < K) ? x[k0 + r] : 0;
                for (int c = 0; c < NRV_NPU_DIM; c++)
                    tile[r][c] = (m0 + r < M && k0 + c < K) ? W[(m0 + r) * K + k0 + c] : 0;
            }
            nrv_npu_status_t st = nrv_npu_tile4((const int8_t (*)[NRV_NPU_DIM])tile, xt, NULL, part);
            if (st != NRV_NPU_OK)
                return st;
            for (int r = 0; r < NRV_NPU_DIM; r++)
                acc[r] += part[r];
        }
        for (int r = 0; r < NRV_NPU_DIM && m0 + r < M; r++)
            y[m0 + r] = acc[r] + (bias ? bias[m0 + r] : 0);
    }
    return NRV_NPU_OK;
}

void nrv_npu_matvec_ref(const int8_t *W, const int8_t *x, const int32_t *bias,
                        int32_t *y, int M, int K)
{
    for (int m = 0; m < M; m++) {
        int32_t acc = bias ? bias[m] : 0;
        for (int k = 0; k < K; k++)
            acc += (int32_t)W[m * K + k] * (int32_t)x[k];
        y[m] = acc;
    }
}

uint64_t nrv_npu_perf_active(void)
{
    return ((uint64_t)NRV_NPU_PERF_ACTIVE_HI << 32) | NRV_NPU_PERF_ACTIVE_LO;
}

uint64_t nrv_npu_perf_load(void)
{
    return ((uint64_t)NRV_NPU_PERF_LOAD_HI << 32) | NRV_NPU_PERF_LOAD_LO;
}
