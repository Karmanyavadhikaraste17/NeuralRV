/**
 * @file vmm.c
 * @brief NPU v2 adaptive VMM driver (see nrv_vmm.h).
 */
#include "nrv_vmm.h"

#define VMM_TIMEOUT 1000000u

int nrv_vmm_present(void)
{
    return NRV_VMM_REG(NRV_ID) == NRV_VMM_ID_VALUE;
}

void nrv_vmm_write_wmem(uint32_t base, const uint32_t *src, size_t words)
{
    volatile uint32_t *d = (volatile uint32_t *)NRV_VMM_WMEM + base;
    for (size_t i = 0; i < words; i++)
        d[i] = src[i];
}

void nrv_vmm_write_xmem(uint32_t base, const uint32_t *src, size_t words)
{
    volatile uint32_t *d = (volatile uint32_t *)NRV_VMM_XMEM + base;
    for (size_t i = 0; i < words; i++)
        d[i] = src[i];
}

void nrv_vmm_pack_w8(uint32_t *dst, const int8_t *W, int rows, int K)
{
    for (int kt = 0; kt < K / 4; kt++)
        for (int r = 0; r < rows; r++) {
            uint32_t w = 0;
            for (int j = 0; j < 4; j++)
                w |= (uint32_t)(uint8_t)W[r * K + 4 * kt + j] << (8 * j);
            dst[kt * 4 + r] = w;   /* N = 4 rows per k-tile */
        }
}

void nrv_vmm_pack_w4(uint32_t *dst, const int8_t *W, int rows, int K)
{
    for (int kt = 0; kt < K / 4; kt++)
        for (int r = 0; r < rows; r++) {
            uint32_t w = 0;
            for (int j = 0; j < 4; j++) {
                uint32_t lo = (uint32_t)W[(2 * r) * K + 4 * kt + j] & 0xFu;
                uint32_t hi = (uint32_t)W[(2 * r + 1) * K + 4 * kt + j] & 0xFu;
                w |= ((hi << 4) | lo) << (8 * j);
            }
            dst[kt * 4 + r] = w;
        }
}

void nrv_vmm_pack_x(uint32_t *dst, const int8_t *x, int K)
{
    for (int kt = 0; kt < K / 4; kt++) {
        uint32_t w = 0;
        for (int j = 0; j < 4; j++)
            w |= (uint32_t)(uint8_t)x[4 * kt + j] << (8 * j);
        dst[kt] = w;
    }
}

void nrv_vmm_set_requant(int c, int32_t bias, int32_t m0, int shift)
{
    NRV_VMM_REG(NRV_BIAS(c)) = (uint32_t)bias;
    NRV_VMM_REG(NRV_M0(c)) = (uint32_t)m0;
    NRV_VMM_REG(NRV_SHIFT(c)) = (uint32_t)shift & 0x3Fu;
}

void nrv_vmm_set_output(int32_t y_zp, int32_t act_min, int32_t act_max)
{
    NRV_VMM_REG(NRV_YZP) = (uint32_t)y_zp;
    NRV_VMM_REG(NRV_ACT_MIN) = (uint32_t)act_min;
    NRV_VMM_REG(NRV_ACT_MAX) = (uint32_t)act_max;
}

void nrv_vmm_set_policy(const nrv_vmm_policy_t *p)
{
    NRV_VMM_REG(NRV_THRESH) = p->threshold;
    NRV_VMM_REG(NRV_BUDGET) = p->budget;
    NRV_VMM_REG(NRV_MIN_LEVEL) = p->min_level;
    NRV_VMM_REG(NRV_ESC_COST) = p->esc_cost;
}

uint32_t nrv_vmm_budget(void) { return NRV_VMM_REG(NRV_BUDGET); }
void nrv_vmm_set_budget(uint32_t b) { NRV_VMM_REG(NRV_BUDGET) = b; }

void nrv_vmm_start(const nrv_vmm_job_t *job)
{
    NRV_VMM_REG(NRV_STATUS) = NRV_ST_DONE;                 /* W1C */
    NRV_VMM_REG(NRV_KT) = job->kt;
    NRV_VMM_REG(NRV_XBASE) = job->xbase;
    NRV_VMM_REG(NRV_XZP) = (uint32_t)(uint8_t)job->x_zp;
    NRV_VMM_REG(NRV_WBASE_A) = job->wbase_a;
    NRV_VMM_REG(NRV_ROWEN_A) = job->rows_a;
    NRV_VMM_REG(NRV_NOUT_A) = job->nout_a;
    NRV_VMM_REG(NRV_POFF_A) = job->poff_a;
    NRV_VMM_REG(NRV_WBASE_B) = job->wbase_b;
    NRV_VMM_REG(NRV_ROWEN_B) = job->rows_b;
    NRV_VMM_REG(NRV_NOUT_B) = job->nout_b;
    NRV_VMM_REG(NRV_POFF_B) = job->poff_b;
    uint32_t ctrl = NRV_CTRL_START | NRV_CTRL_CLEAR_ACC | NRV_CTRL_POST;
    if (job->w4_a)       ctrl |= NRV_CTRL_MODE_W4;
    if (job->zskip)      ctrl |= NRV_CTRL_ZSKIP;
    if (job->auto_esc)   ctrl |= NRV_CTRL_AUTO_ESC;
    if (job->conf_acc32) ctrl |= NRV_CTRL_SRC_ACC32;
    NRV_VMM_REG(NRV_CTRL) = ctrl;
}

int nrv_vmm_run(const nrv_vmm_job_t *job, nrv_vmm_result_t *res)
{
    uint32_t c0 = NRV_VMM_REG(NRV_CNT_SEQ_CYC);
    nrv_vmm_start(job);
    uint32_t n = 0;
    while (!nrv_vmm_done())
        if (++n > VMM_TIMEOUT)
            return -1;
    uint32_t st = NRV_VMM_REG(NRV_STATUS);
    if (res) {
        res->status = st;
        res->top1 = NRV_VMM_REG(NRV_TOP1_IDX);
        res->margin = NRV_VMM_REG(NRV_MARGIN);
        res->escalated = (st & NRV_ST_ESCALATED) ? 1 : 0;
        res->exited = !res->escalated && (st & NRV_ST_EXIT);
        res->seq_cycles = NRV_VMM_REG(NRV_CNT_SEQ_CYC) - c0;
    }
    NRV_VMM_REG(NRV_STATUS) = NRV_ST_DONE;
    return 0;
}

void nrv_vmm_read_counters(nrv_vmm_counters_t *c)
{
    c->seq_cycles = NRV_VMM_REG(NRV_CNT_SEQ_CYC);
    c->core_cycles = NRV_VMM_REG(NRV_CNT_CORE_CYC);
    c->lane_ops = NRV_VMM_REG(NRV_CNT_MACS);
    c->gated_zero = NRV_VMM_REG(NRV_CNT_GZERO);
    c->gated_row = NRV_VMM_REG(NRV_CNT_GROW);
    c->mode_switches = NRV_VMM_REG(NRV_CNT_MODESW);
    c->wmem_reads = NRV_VMM_REG(NRV_CNT_WREADS);
    c->xmem_reads = NRV_VMM_REG(NRV_CNT_XREADS);
    c->tiles_skipped = NRV_VMM_REG(NRV_CNT_TSKIP);
    c->escalations = NRV_VMM_REG(NRV_CNT_ESCAL);
    c->decisions = NRV_VMM_REG(NRV_CNT_DEC);
}

void nrv_vmm_clear_counters(void)
{
    NRV_VMM_REG(NRV_CTRL) = NRV_CTRL_CNT_CLEAR;
}
