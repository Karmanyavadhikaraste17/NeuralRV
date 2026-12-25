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

/* libnrv remembers which weights are in the memory; tell it when this driver changes them */
__attribute__((weak)) void nrv_evict(void);

void nrv_vmm_write_wmem(uint32_t base, const uint32_t *src, size_t words)
{
    if (nrv_evict)
        nrv_evict();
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

/* ------------------------------------------------------------------ v2.1 BP jobs */
int nrv_vmm_bp_supported(uint32_t *pd)
{
    uint32_t f = NRV_VMM_REG(NRV_FEATURES);
    if (pd)
        *pd = (f >> 16) & 0x3Fu;
    return ((f >> 24) >= 0x21u) && (f & 1u);
}

static inline uint8_t nib(int v) { return (uint8_t)((uint32_t)v & 0xFu); }

void nrv_vmm_pack_bp(uint32_t *hi, uint32_t *lo, const int8_t *W, int C, int K)
{
    int T = (C + 7) / 8, KT = K / 4;
    for (int t = 0; t < T; t++)
        for (int kt = 0; kt < KT; kt++)
            for (int r = 0; r < 4; r++) {
                uint32_t wh = 0, wl = 0;
                for (int j = 0; j < 4; j++) {
                    int c0 = 8 * t + 2 * r, c1 = c0 + 1, k = 4 * kt + j;
                    int w0 = c0 < C ? W[c0 * K + k] : 0, w1 = c1 < C ? W[c1 * K + k] : 0;
                    int h0 = (w0 + 8) >> 4, h1 = (w1 + 8) >> 4;          /* CONTRACTS.md 5 */
                    int l0 = w0 - 16 * h0, l1 = w1 - 16 * h1;
                    wh |= (uint32_t)((nib(h1) << 4) | nib(h0)) << (8 * j);
                    wl |= (uint32_t)((nib(l1) << 4) | nib(l0)) << (8 * j);
                }
                hi[(t * KT + kt) * 4 + r] = wh;
                lo[(t * KT + kt) * 4 + r] = wl;
            }
}

void nrv_vmm_pack_bp_plane(uint32_t *dst, const uint8_t *P, int C, int K)
{
    int T = (C + 7) / 8, KT = K / 4, pairs = (C + 1) / 2;
    for (int t = 0; t < T; t++)
        for (int kt = 0; kt < KT; kt++)
            for (int r = 0; r < 4; r++) {
                int p = 4 * t + r;                     /* channel pair 2p / 2p+1 */
                uint32_t w = 0;
                if (p < pairs)
                    for (int j = 0; j < 4; j++)
                        w |= (uint32_t)P[p * K + 4 * kt + j] << (8 * j);
                dst[(t * KT + kt) * 4 + r] = w;
            }
}

int nrv_vmm_bp_run(const nrv_vmm_bp_job_t *job, nrv_vmm_bp_result_t *res)
{
    uint32_t c0 = NRV_VMM_REG(NRV_CNT_SEQ_CYC);
    NRV_VMM_REG(NRV_STATUS) = NRV_ST_DONE;
    NRV_VMM_REG(NRV_KT) = job->kt;
    NRV_VMM_REG(NRV_XBASE) = job->xbase;
    NRV_VMM_REG(NRV_XZP) = (uint32_t)(uint8_t)job->x_zp;
    NRV_VMM_REG(NRV_WBASE_A) = job->wbase_hi;
    NRV_VMM_REG(NRV_WBASE_B) = job->wbase_lo;
    NRV_VMM_REG(NRV_NOUT_A) = job->nout;
    NRV_VMM_REG(NRV_POFF_A) = job->poff;
    NRV_VMM_REG(NRV_THRESH) = job->threshold;
    NRV_VMM_REG(NRV_MIN_LEVEL) = job->min_level;
    NRV_VMM_REG(NRV_SKIP_LEVEL) = job->skip_level;
    NRV_VMM_REG(NRV_ENERGY_LEVEL) = job->energy_level;
    uint32_t ctrl = NRV_CTRL_START | NRV_CTRL_BP;
    if (job->auto_esc)   ctrl |= NRV_CTRL_AUTO_ESC;
    if (job->skip_en)    ctrl |= NRV_CTRL_SKIP_EN;
    if (job->full)       ctrl |= NRV_CTRL_BP_FULL;
    if (job->zskip)      ctrl |= NRV_CTRL_ZSKIP;
    if (job->conf_acc32) ctrl |= NRV_CTRL_SRC_ACC32;
    NRV_VMM_REG(NRV_CTRL) = ctrl;
    uint32_t n = 0;
    while (!nrv_vmm_done())
        if (++n > VMM_TIMEOUT)
            return -1;
    uint32_t d = NRV_VMM_REG(NRV_DECISION) & 3u;
    if (res) {
        res->decision = d;
        res->top1 = d == NRV_DEC_SKIP ? -1 : (int)NRV_VMM_REG(NRV_TOP1_IDX);
        res->margin = NRV_VMM_REG(NRV_MARGIN);
        res->seq_cycles = NRV_VMM_REG(NRV_CNT_SEQ_CYC) - c0;
    }
    NRV_VMM_REG(NRV_STATUS) = NRV_ST_DONE;
    return 0;
}

const char *nrv_vmm_decision_name(uint32_t d)
{
    static const char *const n[4] = { "EXIT", "ESCALATE", "ACCEPT_CHEAP", "SKIP" };
    return n[d & 3u];
}
