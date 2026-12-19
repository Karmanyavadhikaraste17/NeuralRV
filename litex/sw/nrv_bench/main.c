// =============================================================================
// main.c -- NeuralRV loose-vs-tight coupling benchmark (VexRiscv + LiteX)
//
// Workloads (all INT8 x INT8 -> INT32, CONTRACTS.md requant for the MLP):
//   MV 16x64, MV 64x64, MV 256x256 (weights > 4 KiB D$), MLP 16->16->2
// Methods: SW (RV32IM), MMIO (nrv_dot4 Wishbone), CFU (custom instr),
//          NPU (student's axi4_npu_slave 4x4 tile engine, if present)
// Output lines (parsed by litex/sim/run_bench.py):
//   RES,<workload>,<method>,<cycles>,<instret>,<PASS|FAIL>
// Each kernel is run twice; the 2nd (warm I$/D$) run is reported.
// =============================================================================
#include <stdio.h>
#include <stdint.h>
#include <string.h>
#include <generated/soc.h>
#include <generated/csr.h>
#include "kernels.h"

static inline uint32_t rd_mcycle(void)   { uint32_t v; __asm__ volatile("csrr %0, mcycle"   : "=r"(v)); return v; }
static inline uint32_t rd_minstret(void) { uint32_t v; __asm__ volatile("csrr %0, minstret" : "=r"(v)); return v; }

// ---------------------------------------------------------------------------
// data (in main_ram; see linker.ld)
// ---------------------------------------------------------------------------
#define MAXM 256
#define MAXK 256
static int8_t  Wbuf[MAXM * MAXK] __attribute__((aligned(4)));
static int8_t  xbuf[MAXK]        __attribute__((aligned(4)));
static int32_t bbuf[MAXM];
static int32_t corr[MAXM];
static int32_t ref[MAXM];
static int32_t out[MAXM];

static int eq32(const int32_t *a, const int32_t *b, int n) {
    for (int i = 0; i < n; i++) if (a[i] != b[i]) return 0;
    return 1;
}

static uint32_t lcg = 12345u;
static int8_t rnd8(int lim) {           // uniform in [-lim, lim]
    lcg = lcg * 1664525u + 1013904223u;
    return (int8_t)((int32_t)((lcg >> 8) % (uint32_t)(2 * lim + 1)) - lim);
}

// ---------------------------------------------------------------------------
// CONTRACTS.md section 1 requantization (bit-exact gemmlowp)
// ---------------------------------------------------------------------------
static int32_t srdhm(int32_t a, int32_t b) {
    if (a == INT32_MIN && b == INT32_MIN) return INT32_MAX;
    int64_t ab = (int64_t)a * b;
    int64_t nudge = ab >= 0 ? (1LL << 30) : (1 - (1LL << 30));
    return (int32_t)((ab + nudge) / (1LL << 31));
}
static int32_t rdbpot(int32_t x, int e) {
    int32_t mask = (int32_t)((1u << e) - 1u);
    int32_t rem = x & mask;
    int32_t thr = (mask >> 1) + (x < 0 ? 1 : 0);
    return (x >> e) + (rem > thr ? 1 : 0);
}
static int32_t mbqm(int32_t x, int32_t M0, int shift) {
    int ls = shift > 0 ? shift : 0, rs = shift > 0 ? 0 : -shift;
    return rdbpot(srdhm((int32_t)((uint32_t)x << ls), M0), rs);
}
static int8_t requant(int32_t acc, int32_t M0, int shift, int32_t y_zp, int32_t amin, int32_t amax) {
    int32_t v = y_zp + mbqm(acc, M0, shift);
    if (v < amin) v = amin;
    if (v > amax) v = amax;
    return (int8_t)v;
}

// ---------------------------------------------------------------------------
enum { M_SW, M_SW_U4, M_MMIO, M_MMIO_U4, M_CFU, M_CFU_U4, M_NPU, M_N };
static const char *mname[M_N] = { "SW", "SW_U4", "MMIO", "MMIO_U4", "CFU", "CFU_U4", "NPU" };

static int method_available(int m) {
    switch (m) {
    case M_SW: case M_SW_U4: return 1;
#ifdef NRV_DOT4_BASE
    case M_MMIO: case M_MMIO_U4: return 1;
#endif
#ifdef NRV_HAS_CFU
    case M_CFU: case M_CFU_U4: return 1;
#endif
#ifdef NRV_NPU_BASE
    case M_NPU:  return 1;
#endif
    default:     return 0;
    }
}

static void mv(int m, const int8_t *W, const int8_t *x, const int32_t *b, const int32_t *rc,
               int32_t x_zp, int M, int K, int32_t *acc)
{
    (void)rc;
    switch (m) {
    case M_SW:      nrv_mv_sw(W, x, b, x_zp, M, K, acc); break;
    case M_SW_U4:   nrv_mv_sw_u4(W, x, b, x_zp, M, K, acc); break;
#ifdef NRV_DOT4_BASE
    case M_MMIO:    nrv_mv_mmio(W, x, b, x_zp, M, K, acc); break;
    case M_MMIO_U4: nrv_mv_mmio_u4(W, x, b, x_zp, M, K, acc); break;
#endif
#ifdef NRV_HAS_CFU
    case M_CFU:     nrv_mv_cfu(W, x, b, x_zp, M, K, acc); break;
    case M_CFU_U4:  nrv_mv_cfu_u4(W, x, b, x_zp, M, K, acc); break;
#endif
#ifdef NRV_NPU_BASE
    case M_NPU:  nrv_mv_npu(W, x, b, rc, M, K, acc); break;
#endif
    default: break;
    }
}

static void bench_mv(const char *name, int M, int K, int32_t x_zp)
{
    for (int i = 0; i < M * K; i++) Wbuf[i] = rnd8(127);
    for (int k = 0; k < K; k++)     xbuf[k] = rnd8(127);
    for (int i = 0; i < M; i++)     bbuf[i] = (int32_t)(lcg = lcg * 1664525u + 1013904223u) >> 18;
#ifdef NRV_NPU_BASE
    nrv_npu_rowcorr(Wbuf, x_zp, M, K, corr);
#endif
    nrv_mv_sw(Wbuf, xbuf, bbuf, x_zp, M, K, ref);   // golden

    for (int m = 0; m < M_N; m++) {
        if (!method_available(m)) continue;
        uint32_t c0 = 0, c1 = 0, i0 = 0, i1 = 0;
        for (int rep = 0; rep < 2; rep++) {
            for (int i = 0; i < M; i++) out[i] = 0;
            i0 = rd_minstret(); c0 = rd_mcycle();
            mv(m, Wbuf, xbuf, bbuf, corr, x_zp, M, K, out);
            c1 = rd_mcycle(); i1 = rd_minstret();
        }
        int ok = eq32(out, ref, M);
        printf("RES,%s,%s,%lu,%lu,%s\n", name, mname[m],
               (unsigned long)(c1 - c0), (unsigned long)(i1 - i0), ok ? "PASS" : "FAIL");
    }
}

// ---------------------------------------------------------------------------
// 2-layer MLP 16 -> 16 (ReLU, requant) -> 2 (logits, argmax + margin)
// like the NeuralRV demo. W2 is padded to 4 rows for the 4x4 NPU tile.
// ---------------------------------------------------------------------------
static int8_t  W1[16 * 16] __attribute__((aligned(4)));
static int8_t  W2[4 * 16]  __attribute__((aligned(4)));
static int32_t B1[16], B2[4], C1[16], C2[4];
static int32_t M0_1[16]; static int SH_1[16];
static int8_t  X0[16] __attribute__((aligned(4)));
#define XZP0   (-5)
#define YZP1   (-128)   // ReLU output zero point -> act_min = -128

static int32_t mlp_run(int m, int32_t *logits, int *top, int32_t *margin)
{
    static int8_t h[16] __attribute__((aligned(4)));
    static int32_t a1[16], a2[4];
    mv(m, W1, X0, B1, C1, XZP0, 16, 16, a1);
    for (int i = 0; i < 16; i++) h[i] = requant(a1[i], M0_1[i], SH_1[i], YZP1, YZP1, 127);
    mv(m, W2, h, B2, C2, YZP1, (m == M_NPU) ? 4 : 2, 16, a2);
    logits[0] = a2[0]; logits[1] = a2[1];
    *top = a2[1] > a2[0];
    *margin = a2[*top] - a2[1 - *top];
    return 0;
}

static void bench_mlp(void)
{
    for (int i = 0; i < 256; i++) W1[i] = rnd8(127);
    for (int i = 0; i < 64; i++) W2[i] = 0;
    for (int i = 0; i < 32; i++) W2[i] = rnd8(127);
    for (int i = 0; i < 16; i++) X0[i] = rnd8(127);
    for (int i = 0; i < 16; i++) { B1[i] = rnd8(127) * 37; M0_1[i] = 0x40000000 + (int32_t)((lcg = lcg * 1664525u + 1013904223u) >> 2) % 0x3FFFFFFF; SH_1[i] = -(7 + (i & 3)); }
    B2[0] = 100; B2[1] = -100; B2[2] = 0; B2[3] = 0;
#ifdef NRV_NPU_BASE
    nrv_npu_rowcorr(W1, XZP0, 16, 16, C1);
    nrv_npu_rowcorr(W2, YZP1, 4, 16, C2);
#endif
    int32_t rlog[2], rmar; int rtop;
    mlp_run(M_SW, rlog, &rtop, &rmar);
    for (int m = 0; m < M_N; m++) {
        if (!method_available(m)) continue;
        int32_t lg[2], mar; int top; uint32_t c0 = 0, c1 = 0, i0 = 0, i1 = 0;
        for (int rep = 0; rep < 2; rep++) {
            i0 = rd_minstret(); c0 = rd_mcycle();
            mlp_run(m, lg, &top, &mar);
            c1 = rd_mcycle(); i1 = rd_minstret();
        }
        int ok = (lg[0] == rlog[0]) && (lg[1] == rlog[1]) && (top == rtop) && (mar == rmar);
        printf("RES,MLP16-16-2,%s,%lu,%lu,%s\n", mname[m],
               (unsigned long)(c1 - c0), (unsigned long)(i1 - i0), ok ? "PASS" : "FAIL");
    }
    printf("MLP logits=[%ld,%ld] class=%d margin=%ld\n", (long)rlog[0], (long)rlog[1], rtop, (long)rmar);
}

int main(void)
{
    printf("\n=== NeuralRV coupling benchmark (%s) ===\n", CONFIG_CPU_HUMAN_NAME);
#ifdef NRV_DOT4_BASE
    printf("nrv_dot4 MMIO id = 0x%08lx\n", (unsigned long)nrv_dot4_id());
#endif
#ifdef NRV_HAS_CFU
    printf("CFU present\n");
#endif
#ifdef NRV_NPU_BASE
    printf("student NPU (axi4_npu_slave) present at 0x%08x\n", NRV_NPU_BASE);
#endif
    // timer overhead
    uint32_t c0 = rd_mcycle(); uint32_t c1 = rd_mcycle();
    printf("mcycle read overhead = %lu\n", (unsigned long)(c1 - c0));

    bench_mv("MV16x64",   16,  64,  -3);
    bench_mv("MV64x64",   64,  64,   7);
    bench_mv("MV256x256", 256, 256, -128);
    bench_mlp();
    printf("BENCH DONE\n");
#ifdef CSR_SIM_FINISH_BASE
    sim_finish_finish_write(1);
#endif
    while (1) ;
    return 0;
}
