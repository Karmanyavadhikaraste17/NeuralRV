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
 *
 * Part 2 (NPU v2.1): a 10-class bit-plane (BP) exit layer, CONTRACTS.md 5.
 * W8 = 16*hi + lo is stored once (two 4-bit planes); the hardware runs the hi
 * plane, decides EXIT / ESCALATE / ACCEPT_CHEAP / SKIP from the margin and the
 * ENERGY_LEVEL / MIN_LEVEL / SKIP_LEVEL registers, and on ESCALATE adds only the
 * lo plane to the kept partial sums -> exact W8A8 accumulators. Every decision,
 * top-1 and accumulator is checked against C.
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
static int bp_demo(void);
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
    errors += bp_demo();
    printf(errors ? "VMM DEMO FAILED (%d mismatches)\n" : "VMM DEMO PASSED\n", errors);
    return errors;
}

/* ------------------------------------------------------------------ part 2: BP job */
#define BC   10           /* classes */
#define BK   16
#define BZP  (-5)
static int8_t BW[BC][BK];
static uint32_t bp_hi[32], bp_lo[32];

static void top2_n(const int32_t *a, int n, int *idx, uint32_t *margin)
{
    int b = 0;
    for (int c = 1; c < n; c++) if (a[c] > a[b]) b = c;
    int32_t s2 = INT32_MIN;
    for (int c = 0; c < n; c++) if (c != b && a[c] > s2) s2 = a[c];
    *idx = b;
    *margin = (uint32_t)(a[b] - s2);
}

static int bp_demo(void)
{
    uint32_t pd = 0;
    if (!nrv_vmm_bp_supported(&pd)) {
        printf("BP: not supported by this NPU v2 (FEATURES=0x%08lx)\n", (unsigned long)NRV_VMM_REG(NRV_FEATURES));
        return 1;
    }
    printf("BP: FEATURES=0x%08lx PD=%lu\n", (unsigned long)NRV_VMM_REG(NRV_FEATURES), (unsigned long)pd);
    for (int c = 0; c < BC; c++)
        for (int k = 0; k < BK; k++)
            BW[c][k] = (int8_t)rnd(-119, 119);
    nrv_vmm_pack_bp(bp_hi, bp_lo, &BW[0][0], BC, BK);
    uint32_t words = nrv_vmm_bp_plane_words(BC, BK);
    nrv_vmm_write_wmem(128, bp_hi, words);
    nrv_vmm_write_wmem(128 + words, bp_lo, words);
    for (uint32_t c = 0; c < pd; c++)
        nrv_vmm_set_requant((int)c, 0, 1 << 30, -4);
    nrv_vmm_set_output(0, -128, 127);
    static const uint32_t level[4] = { 100, 100, 20, 5 };
    const uint32_t thr = 6000, min_level = 30, skip_level = 10;
    int errors = 0, cnt[4] = { 0, 0, 0, 0 };
    for (int i = 0; i < 12; i++) {
        int8_t x[BK];
        int a = i % BC;
        for (int k = 0; k < BK; k++) {
            int v = (BW[a][k] > 0 ? 50 : -50) * ((i % 2) ? 1 : 0) + rnd(-40, 40);
            x[k] = (int8_t)(v > 127 ? 127 : v < -128 ? -128 : v);
        }
        nrv_vmm_pack_x(xbuf, x, BK);
        nrv_vmm_write_xmem(0, xbuf, BK / 4);
        nrv_vmm_bp_job_t job = { .kt = BK / 4, .xbase = 0, .x_zp = BZP, .wbase_hi = 128, .wbase_lo = 128 + words,
                                 .nout = BC, .poff = 0, .threshold = thr, .min_level = min_level,
                                 .skip_level = skip_level, .energy_level = level[i % 4], .auto_esc = 1,
                                 .skip_en = 1, .full = 0, .zskip = 1, .conf_acc32 = 1 };
        nrv_vmm_bp_result_t r;
        if (nrv_vmm_bp_run(&job, &r)) { printf("BP timeout\n"); return errors + 1; }
        /* golden */
        int32_t ach[BC], afull[BC];
        for (int c = 0; c < BC; c++) {
            int32_t h = 0, f = 0;
            for (int k = 0; k < BK; k++) {
                int w = BW[c][k], hi = (w + 8) >> 4;
                h += hi * (x[k] - BZP);
                f += w * (x[k] - BZP);
            }
            ach[c] = 16 * h;
            afull[c] = f;
        }
        int t_c, t_f; uint32_t m_c, m_f;
        top2_n(ach, BC, &t_c, &m_c);
        top2_n(afull, BC, &t_f, &m_f);
        uint32_t lv = level[i % 4], d;
        if (lv < skip_level) d = NRV_DEC_SKIP;
        else if (m_c >= thr) d = NRV_DEC_EXIT;
        else if (lv >= min_level) d = NRV_DEC_ESCALATE;
        else d = NRV_DEC_ACCEPT;
        int ok = r.decision == d;
        if (d != NRV_DEC_SKIP) {
            const int32_t *ref = d == NRV_DEC_ESCALATE ? afull : ach;
            ok &= r.top1 == (d == NRV_DEC_ESCALATE ? t_f : t_c);
            for (int c = 0; c < BC; c++) ok &= nrv_vmm_acc(c) == ref[c];
        }
        cnt[d]++;
        errors += !ok;
        printf("BP in%d level=%lu cheap margin=%lu -> %s top1=%d (INT8 top1=%d) cyc=%lu %s\n", i, (unsigned long)lv,
               (unsigned long)m_c, nrv_vmm_decision_name(r.decision), r.top1, t_f, (unsigned long)r.seq_cycles,
               ok ? "ok" : "MISMATCH");
    }
    printf("BP summary: EXIT %d, ESCALATE %d, ACCEPT_CHEAP %d, SKIP %d; counters MACS_HI=%lu MACS_LO=%lu\n",
           cnt[0], cnt[1], cnt[2], cnt[3], (unsigned long)NRV_VMM_REG(NRV_CNT_MACS_HI),
           (unsigned long)NRV_VMM_REG(NRV_CNT_MACS_LO));
    if (!cnt[0] || !cnt[1] || !cnt[2] || !cnt[3]) { printf("BP: not every decision exercised\n"); errors++; }
    return errors;
}
