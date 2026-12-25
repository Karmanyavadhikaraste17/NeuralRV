/**
 * @file npu.c
 * @brief 4x4 systolic NPU driver (see nrv_npu.h for the programming model).
 *
 * Slot 4 holds either the legacy array or the NPU v2 (RTL macro NRV_NPU_V2). Their registers have nothing in common, so the
 * driver looks which one is there and runs the same 4x4 job on it.
 */
#include <stddef.h>
#include "nrv_npu.h"
#include "nrv_vmm.h"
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

enum { ARRAY_UNKNOWN, ARRAY_LEGACY, ARRAY_V2, ARRAY_V2_OTHER_SIZE };

/* Offset 0 is a weight word of the legacy array and the read-only ID of v2. It is cleared for the test, so that a weight that looks
 * like the ID cannot be mistaken for it. */
static int which_array(void)
{
    static uint8_t kind;
    if (kind == ARRAY_UNKNOWN) {
        uint32_t weight = NPU_WORD(0);
        NPU_WORD(0) = 0;
        if (nrv_vmm_present()) {
            kind = (NRV_VMM_REG(NRV_INFO) >> 24) == NRV_NPU_DIM ? ARRAY_V2 : ARRAY_V2_OTHER_SIZE;
        } else {
            kind = ARRAY_LEGACY;
            NPU_WORD(0) = weight;
        }
    }
    return kind;
}

static nrv_npu_status_t tile4_v2(const int8_t W[NRV_NPU_DIM][NRV_NPU_DIM], const int8_t x[NRV_NPU_DIM],
                                 const int32_t *bias, int32_t y[NRV_NPU_DIM])
{
    uint32_t w[NRV_NPU_DIM], xw = pack4(x);
    for (uint32_t r = 0; r < NRV_NPU_DIM; r++)
        w[r] = pack4(W[r]);
    nrv_vmm_write_wmem(0, w, NRV_NPU_DIM);
    nrv_vmm_write_xmem(0, &xw, 1);
    const nrv_vmm_job_t job = {.kt = 1, .rows_a = 0xF, .nout_a = NRV_NPU_DIM};
    if (nrv_vmm_run(&job, NULL))
        return NRV_NPU_ERR_TIMEOUT;
    for (int r = 0; r < NRV_NPU_DIM; r++)
        y[r] = nrv_vmm_acc(r) + (bias ? bias[r] : 0);
    return NRV_NPU_OK;
}

void nrv_npu_init(void)
{
    if (which_array() == ARRAY_LEGACY)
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
    switch (which_array()) {
    case ARRAY_V2: return tile4_v2(W, x, bias, y);
    case ARRAY_V2_OTHER_SIZE: return NRV_NPU_ERR_SIZE;
    default: break;
    }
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
    if (which_array() != ARRAY_LEGACY)
        return NRV_VMM_REG(NRV_CNT_SEQ_CYC);
    return ((uint64_t)NRV_NPU_PERF_ACTIVE_HI << 32) | NRV_NPU_PERF_ACTIVE_LO;
}

uint64_t nrv_npu_perf_load(void)
{
    if (which_array() != ARRAY_LEGACY)
        return 0;                                       /* included in the active cycles */
    return ((uint64_t)NRV_NPU_PERF_LOAD_HI << 32) | NRV_NPU_PERF_LOAD_LO;
}
