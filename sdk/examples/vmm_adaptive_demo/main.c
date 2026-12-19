/**
 * vmm_adaptive_demo - confidence/energy-adaptive exit layer on the NPU v2.
 *
 * Needs an SoC built with `define NRV_NPU_V2 (sim: NRV_NPU_V2=1 make ... sim;
 * Quartus: add the macro + rtl/npu_v2 files, see docs/BOARD_STEPS_QUARTUS.md).
 *
 * A 4-class linear exit layer (K = 16) is stored twice in the accelerator:
 *   pass A: W4A8, 2 rows (each row yields 2 channels)  -> cheap
 *   pass B: W8A8, 4 rows                                -> accurate
 * For every input the hardware runs pass A, computes the confidence margin
 * (top1 - top2 of the INT32 accumulators) and, when margin < THRESH and the
 * energy BUDGET >= MIN_LEVEL, re-runs pass B by itself (BUDGET -= ESC_COST).
 * The CPU checks every decision against a C golden model and prints the
 * activity counters (lane-ops issued / gated) used for energy accounting.
 * Last line: "VMM DEMO PASSED" or "VMM DEMO FAILED".
 */
#include <stdio.h>
#include <neuralrv.h>
#include <nrv_vmm.h>

#define K       16
#define C       4
#define NIN     8
#define X_ZP    3
#define THRESH  500u   /* in INT32-accumulator units of the W4 pass */
#define BUDGET  3u

static int8_t W8[C][K], W4[C][K];
static int8_t X[NIN][K];

static uint32_t lcg = 12345u;
static int rnd(int lo, int hi)
{
    lcg = lcg * 1103515245u + 12345u;
    return lo + (int)((lcg >> 16) % (uint32_t)(hi - lo + 1));
}

static uint32_t rdcycle(void)
{
    uint32_t v;
    __asm__ volatile("csrr %0, mcycle" : "=r"(v));
    return v;
}

/* golden: acc[c] = sum (x - zp) * W[c][k]; argmax with first index on ties */
static void gemv(const int8_t W[C][K], const int8_t *x, int32_t *acc)
{
    for (int c = 0; c < C; c++) {
        int32_t s = 0;
        for (int k = 0; k < K; k++)
            s += (int32_t)(x[k] - X_ZP) * W[c][k];
        acc[c] = s;
    }
}
static void top2(const int32_t *a, uint32_t *idx, uint32_t *margin)
{
    int b = 0;
    for (int c = 1; c < C; c++)
        if (a[c] > a[b])
            b = c;
    int32_t second = INT32_MIN;
    for (int c = 0; c < C; c++)
        if (c != b && a[c] > second)
            second = a[c];
    *idx = (uint32_t)b;
    *margin = (uint32_t)(a[b] - second);
}

static uint32_t wbuf[C * K / 4];
static uint32_t xbuf[K / 4];

int main(void)
{
    printf("vmm_adaptive_demo\n");
    if (!nrv_vmm_present()) {
        printf("NPU v2 not present (build the SoC with NRV_NPU_V2)\nVMM DEMO FAILED\n");
        return 1;
    }
    printf("ID=0x%08lx INFO=0x%08lx\n", (unsigned long)NRV_VMM_REG(NRV_ID),
           (unsigned long)NRV_VMM_REG(NRV_INFO));

    /* ---- model: random W8, W4 = round(W8 / 16) clamped to [-8, 7] ---- */
    for (int c = 0; c < C; c++)
        for (int k = 0; k < K; k++) {
            W8[c][k] = (int8_t)rnd(-127, 127);
            int q = (W8[c][k] + (W8[c][k] >= 0 ? 8 : -8)) / 16;
            W4[c][k] = (int8_t)(q > 7 ? 7 : q < -8 ? -8 : q);
        }
    /* ---- inputs: class prototypes (sign of W8 row) + noise, some blends ---- */
    for (int i = 0; i < NIN; i++) {
        int a = i % C, b = (i + 1) % C;
        int blend = (i >= 4);                      /* last 4 inputs are ambiguous */
        for (int k = 0; k < K; k++) {
            int v = (W8[a][k] > 0 ? 40 : -40);
            if (blend)
                v = (v + (W8[b][k] > 0 ? 40 : -40)) / 2;
            v += rnd(-12, 12) + X_ZP;
            if (k % 5 == 4)
                v = X_ZP;                          /* real zero -> zero-skip */
            X[i][k] = (int8_t)(v > 127 ? 127 : v < -128 ? -128 : v);
        }
    }

    /* ---- load weights: W4 pass A at word 0, W8 pass B at word 64 ---- */
    nrv_vmm_pack_w4(wbuf, &W4[0][0], C / 2, K);
    nrv_vmm_write_wmem(0, wbuf, 4 * (K / 4));   /* kt-major, 4 words (rows) per kt */
    nrv_vmm_pack_w8(wbuf, &W8[0][0], C, K);
    nrv_vmm_write_wmem(64, wbuf, 4 * (K / 4));

    nrv_vmm_policy_t pol = {.threshold = THRESH, .budget = BUDGET, .min_level = 1, .esc_cost = 1};
    nrv_vmm_set_policy(&pol);
    nrv_vmm_clear_counters();

    nrv_vmm_job_t job = {
        .kt = K / 4, .xbase = 0, .x_zp = X_ZP,
        .wbase_a = 0, .rows_a = 0x3, .nout_a = C, .poff_a = 0, .w4_a = 1,
        .wbase_b = 64, .rows_b = 0xF, .nout_b = C, .poff_b = 4,
        .auto_esc = 1, .zskip = 1, .conf_acc32 = 1,
    };

    int errors = 0, n_exit = 0, n_esc = 0;
    uint32_t budget = BUDGET, hw_cyc_total = 0, cpu_cyc_total = 0;
    for (int i = 0; i < NIN; i++) {
        nrv_vmm_pack_x(xbuf, X[i], K);
        nrv_vmm_write_xmem(0, xbuf, K / 4);
        nrv_vmm_result_t r;
        uint32_t t0 = rdcycle();
        if (nrv_vmm_run(&job, &r)) {
            printf("timeout\n");
            errors++;
            break;
        }
        uint32_t t_hw = rdcycle() - t0;

        /* golden decision */
        int32_t a4[C], a8[C];
        uint32_t t1 = rdcycle();
        gemv(W8, X[i], a8);                        /* what a CPU-only W8 layer costs */
        uint32_t t_cpu = rdcycle() - t1;
        gemv(W4, X[i], a4);
        uint32_t i4, m4, i8, m8;
        top2(a4, &i4, &m4);
        top2(a8, &i8, &m8);
        int esc = (m4 < THRESH) && (budget >= 1);
        if (esc)
            budget -= 1;
        uint32_t exp_top1 = esc ? i8 : i4, exp_margin = esc ? m8 : m4;
        int ok = (r.top1 == exp_top1) && (r.margin == exp_margin) && (r.escalated == esc);
        for (int c = 0; c < C; c++)                /* accumulators of the final pass */
            if (nrv_vmm_acc(c) != (esc ? a8[c] : a4[c]))
                ok = 0;
        if (!ok)
            errors++;
        n_esc += r.escalated;
        n_exit += !r.escalated;
        hw_cyc_total += t_hw;
        cpu_cyc_total += t_cpu;
        printf("in%d: W4 margin=%lu -> %s  class=%lu (W8 class=%lu) budget=%lu  acc=[%ld %ld %ld %ld]  "
               "npu_cyc=%lu cpu_w8_cyc=%lu %s\n",
               i, (unsigned long)m4, r.escalated ? "ESCALATE->W8A8" : "exit@W4A8",
               (unsigned long)r.top1, (unsigned long)i8, (unsigned long)nrv_vmm_budget(),
               (long)nrv_vmm_acc(0), (long)nrv_vmm_acc(1), (long)nrv_vmm_acc(2), (long)nrv_vmm_acc(3),
               (unsigned long)r.seq_cycles, (unsigned long)t_cpu, ok ? "ok" : "MISMATCH");
    }

    nrv_vmm_counters_t cn;
    nrv_vmm_read_counters(&cn);
    printf("counters: seq_cyc=%lu core_cyc=%lu lane_ops=%lu gated_zero=%lu gated_row=%lu "
           "tiles_skipped=%lu wmem_reads=%lu escalations=%lu decisions=%lu modesw=%lu\n",
           (unsigned long)cn.seq_cycles, (unsigned long)cn.core_cycles, (unsigned long)cn.lane_ops,
           (unsigned long)cn.gated_zero, (unsigned long)cn.gated_row, (unsigned long)cn.tiles_skipped,
           (unsigned long)cn.wmem_reads, (unsigned long)cn.escalations, (unsigned long)cn.decisions,
           (unsigned long)cn.mode_switches);
    printf("summary: %d inputs, %d exited at W4A8, %d escalated to W8A8, budget left %lu\n",
           NIN, n_exit, n_esc, (unsigned long)nrv_vmm_budget());
    printf("cycles (CPU view, incl. MMIO): npu job avg %lu, CPU-only W8 GEMV avg %lu\n",
           (unsigned long)(hw_cyc_total / NIN), (unsigned long)(cpu_cyc_total / NIN));
    printf(errors ? "VMM DEMO FAILED (%d mismatches)\n" : "VMM DEMO PASSED\n", errors);
    return errors;
}
