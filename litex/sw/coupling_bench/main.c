// =============================================================================
// coupling_bench -- Gap-4 experiment: the SAME npu_v2 datapath coupled loosely (bus) or
// tightly (CFU) to VexRiscv, against software, on the matvec shapes that compiled models
// actually send through the CONTRACTS.md section 6 backend hook.
//
// Output (parsed by litex/sim/run_coupling.py):
//   RES,<workload>,<method>,<cycles>,<instret>,<PASS|FAIL>,<upload_words>,<rows>,<cols>,<calls>
// Each (workload, method) runs twice with all weight caches invalidated before each run
// (cold weights, warm I$); the 2nd run is reported. Bit-exact check vs the SW result.
// =============================================================================
#include <stdio.h>
#include <stdint.h>
#include <string.h>
#include <generated/soc.h>
#include <generated/csr.h>
#include <generated/mem.h>
#include <system.h>
#include "nrv_backend.h"
#include "nrv_vmm_regs.h"
#include "layers_data.h"

static inline uint32_t rd_mcycle(void)   { uint32_t v; __asm__ volatile("csrr %0, mcycle"   : "=r"(v)); return v; }
static inline uint32_t rd_minstret(void) { uint32_t v; __asm__ volatile("csrr %0, minstret" : "=r"(v)); return v; }

typedef struct { const char *name; int rows, cols, calls; const int8_t *W; const char *model; } wl_t;

#define MAXW   (256 * 256)
#define XBUF   (16 * 1024)
#define ABUF   (8 * 1024)
static int8_t   Wrand[MAXW]      __attribute__((aligned(4)));
static int8_t   Xall[XBUF]       __attribute__((aligned(4)));
static int32_t  ref[ABUF];
static int32_t  out[ABUF];
static int32_t  out2[ABUF];
static uint32_t prepacked[MAXW / 4 + 64];
static uint8_t  Phi[MAXW / 2] __attribute__((aligned(4)));
static uint8_t  Plo[MAXW / 2] __attribute__((aligned(4)));
static int8_t   Wclamp[64 * 128] __attribute__((aligned(4)));

static uint32_t lcg = 12345u;
static int8_t rnd8(int lim)
{
    lcg = lcg * 1664525u + 1013904223u;
    return (int8_t)((int32_t)((lcg >> 8) % (uint32_t)(2 * lim + 1)) - lim);
}

enum { M_SW, M_TIGHT, M_TIGHT_BUF, M_LOOSE_PIO, M_LOOSE_RES, M_LOOSE_DMA, M_HYBRID, M_N };
static const char *mname[M_N] = { "SW", "TIGHT", "TIGHT_BUF", "LOOSE_PIO", "LOOSE_RES", "LOOSE_DMA", "HYBRID" };
static int have_vmm, have_cfu, have_dma;
int hybrid_pick[64];
static int hybrid_last;

static void invalidate_all(void)
{
    if (have_cfu) nrv_cfu_invalidate();
    if (have_vmm) nrv_vmm_invalidate();
}

static int xstride(int cols) { return (cols + 3) & ~3; }

static void run_layer(int m, const wl_t *w, int32_t *dst)
{
    int s = xstride(w->cols);
    switch (m) {
    case M_SW:
        for (int i = 0; i < w->calls; i++) nrv_sw_matvec_s8(w->W, Xall + i * s, dst + i * w->rows, w->rows, w->cols);
        break;
    case M_TIGHT:
        for (int i = 0; i < w->calls; i++) nrv_cfu_matvec_s8(w->W, Xall + i * s, dst + i * w->rows, w->rows, w->cols);
        break;
    case M_TIGHT_BUF:
        for (int i = 0; i < w->calls; i++) nrv_cfu_matvec_s8_buf(w->W, Xall + i * s, dst + i * w->rows, w->rows, w->cols);
        break;
    case M_LOOSE_PIO: case M_LOOSE_RES: case M_LOOSE_DMA:
        for (int i = 0; i < w->calls; i++) nrv_vmm_matvec_s8(w->W, Xall + i * s, dst + i * w->rows, w->rows, w->cols);
        break;
    case M_HYBRID:
        nrv_hybrid_set_hint(w->calls);
        for (int i = 0; i < w->calls; i++) nrv_backend_matvec_s8(w->W, Xall + i * s, dst + i * w->rows, w->rows, w->cols);
        hybrid_last = nrv_hybrid_choose(w->rows, w->cols, w->calls);
        break;
    }
}

static int method_ok(int m)
{
    if (m == M_TIGHT || m == M_TIGHT_BUF) return have_cfu;
    if (m == M_LOOSE_PIO || m == M_LOOSE_RES) return have_vmm;
    if (m == M_LOOSE_DMA) return have_vmm && have_dma;
    if (m == M_HYBRID) return have_vmm && have_cfu;
    return 1;
}

static void bench(const wl_t *w)
{
    int n = w->rows * w->calls;
    int s = xstride(w->cols);
    if (n > ABUF || w->calls * s > XBUF) { printf("SKIP,%s,too big\n", w->name); return; }
    for (int i = 0; i < w->calls * s; i++) Xall[i] = rnd8(127);
    if (have_vmm && have_dma) nrv_vmm_prepack(w->W, w->rows, w->cols, prepacked);
    for (int m = 0; m < M_N; m++) {
        if (!method_ok(m)) continue;
        if (m == M_LOOSE_PIO) nrv_vmm_set_mode(NRV_VMM_PIO);
        if (m == M_LOOSE_RES) nrv_vmm_set_mode(NRV_VMM_RESIDENT);
        if (m == M_LOOSE_DMA) nrv_vmm_set_mode(NRV_VMM_DMA);
        if (m == M_HYBRID)    nrv_vmm_set_mode(NRV_VMM_DMA);
        uint32_t c0 = 0, c1 = 0, i0 = 0, i1 = 0, upb = 0;
        int32_t *dst = (m == M_SW) ? ref : out;
        for (int rep = 0; rep < 2; rep++) {
            invalidate_all();
            memset(dst, 0x5A, (size_t)n * 4);
            upb = have_vmm ? nrv_vmm_last_upload_words() : 0;
            i0 = rd_minstret(); c0 = rd_mcycle();
            run_layer(m, w, dst);
            c1 = rd_mcycle(); i1 = rd_minstret();
        }
        int ok = 1;
        if (m != M_SW) for (int i = 0; i < n; i++) if (out[i] != ref[i]) { ok = 0; break; }
        uint32_t up = (m >= M_LOOSE_PIO && have_vmm) ? nrv_vmm_last_upload_words() - upb : 0;
        printf("RES,%s,%s,%lu,%lu,%s,%lu,%d,%d,%d", w->name, mname[m], (unsigned long)(c1 - c0),
               (unsigned long)(i1 - i0), ok ? "PASS" : "FAIL", (unsigned long)up, w->rows, w->cols, w->calls);
        if (m == M_HYBRID) printf(",%s", nrv_cpl_name[hybrid_last]);
        printf("\n");
    }
}

/* ---- bit-plane (CONTRACTS.md 5) cheap pass / escalation on the three couplings ---- */
static void pack_planes(const int8_t *W, int rows, int cols)
{
    int prow = (rows + 1) / 2;
    for (int p = 0; p < prow; p++)
        for (int c = 0; c < cols; c++) {
            int8_t w0 = W[(2 * p) * cols + c];
            int8_t w1 = (2 * p + 1 < rows) ? W[(2 * p + 1) * cols + c] : 0;
            int h0 = (w0 + 8) >> 4, h1 = (w1 + 8) >> 4;
            int l0 = w0 - 16 * h0, l1 = w1 - 16 * h1;
            Phi[p * cols + c] = (uint8_t)(((h1 & 0xF) << 4) | (h0 & 0xF));
            Plo[p * cols + c] = (uint8_t)(((l1 & 0xF) << 4) | (l0 & 0xF));
        }
}

static void bench_bp(const char *name, const int8_t *Wsrc, int rows, int cols, int calls)
{
    int s = xstride(cols);
    if (rows * cols > (int)sizeof(Wclamp) || rows * calls > ABUF) return;
    for (int i = 0; i < rows * cols; i++) {
        int v = Wsrc[i]; if (v > 119) v = 119; if (v < -119) v = -119; Wclamp[i] = (int8_t)v;
    }
    pack_planes(Wclamp, rows, cols);
    for (int i = 0; i < calls * s; i++) Xall[i] = rnd8(127);
    /* golden: W8A8 on the clamped weights */
    for (int i = 0; i < calls; i++) nrv_sw_matvec_s8(Wclamp, Xall + i * s, ref + i * rows, rows, cols);
    static const char *bpm[4] = { "SW", "TIGHT", "LOOSE_PIO", "LOOSE_RES" };
    for (int do_lo = 0; do_lo <= 1; do_lo++) {
        for (int m = 0; m < 4; m++) {
            if ((m == 1 && !have_cfu) || (m >= 2 && !have_vmm)) continue;
            if (m == 2) nrv_vmm_set_mode(NRV_VMM_PIO);
            if (m == 3) nrv_vmm_set_mode(NRV_VMM_RESIDENT);
            uint32_t c0 = 0, c1 = 0, i0 = 0, i1 = 0;
            for (int rep = 0; rep < 2; rep++) {
                invalidate_all();
                i0 = rd_minstret(); c0 = rd_mcycle();
                for (int i = 0; i < calls; i++) {
                    int32_t *h = out + i * rows, *l = out2 + i * rows;
                    const int8_t *x = Xall + i * s;
                    if (m == 0) nrv_sw_matvec_bp(Phi, Plo, x, h, l, rows, cols, do_lo);
                    else if (m == 1) nrv_cfu_matvec_bp(Phi, Plo, x, h, l, rows, cols, do_lo);
                    else nrv_vmm_matvec_bp(Phi, Plo, x, h, l, rows, cols, do_lo);
                }
                c1 = rd_mcycle(); i1 = rd_minstret();
            }
            /* check: cheap pass vs SW bp hi plane; escalation: 16*hi + lo == W8A8 */
            int ok = 1;
            if (do_lo) {
                for (int i = 0; i < rows * calls; i++) if (16 * out[i] + out2[i] != ref[i]) { ok = 0; break; }
            } else {
                static int32_t hi_ref[ABUF];
                if (m == 0) memcpy(hi_ref, out, (size_t)rows * calls * 4);
                else for (int i = 0; i < rows * calls; i++) if (out[i] != hi_ref[i]) { ok = 0; break; }
            }
            printf("RES,%s_bp_%s,%s,%lu,%lu,%s,0,%d,%d,%d\n", name, do_lo ? "full" : "cheap", bpm[m],
                   (unsigned long)(c1 - c0), (unsigned long)(i1 - i0), ok ? "PASS" : "FAIL", rows, cols, calls);
        }
    }
}

/* ---- peripheral self-tests: VMM IRQ through the LiteX EventManager, DMA ---- */
static void selftest(void)
{
#ifdef CSR_VMM_IRQ_EV_PENDING_ADDR
    if (have_vmm) {
        volatile uint32_t *R = (volatile uint32_t *)(uintptr_t)VMM_BASE;
        vmm_irq_ev_enable_write(1);
        R[NRV_KT / 4] = 1; R[NRV_ROWEN_A / 4] = 1; R[NRV_WBASE_A / 4] = 0;
        R[NRV_CTRL / 4] = NRV_CTRL_START | NRV_CTRL_CLEAR_ACC | NRV_CTRL_IRQ_EN;
        while (!(R[NRV_STATUS / 4] & NRV_ST_DONE)) { }
        uint32_t pend = vmm_irq_ev_pending_read();
        R[NRV_STATUS / 4] = NRV_ST_DONE;
        R[NRV_CTRL / 4] = 0;
        uint32_t pend2 = vmm_irq_ev_pending_read();
        vmm_irq_ev_enable_write(0);
        printf("SELFTEST,vmm_irq,pending_after_done=%lu,after_clear=%lu,%s\n", (unsigned long)pend,
               (unsigned long)pend2, (pend == 1 && pend2 == 0) ? "PASS" : "FAIL");
        nrv_vmm_init();
    }
#endif
#ifdef CSR_NRV_DMA_READER_BASE_ADDR
    {
        static uint32_t src[64], dst[64];
        for (int i = 0; i < 64; i++) { src[i] = 0xA5000000u + (uint32_t)i * 2654435761u; dst[i] = 0; }
        nrv_dma_writer_enable_write(0); nrv_dma_reader_enable_write(0);
        nrv_dma_writer_base_write((uint64_t)(uintptr_t)dst); nrv_dma_writer_length_write(256);
        nrv_dma_writer_enable_write(1);
        nrv_dma_reader_base_write((uint64_t)(uintptr_t)src); nrv_dma_reader_length_write(256);
        nrv_dma_reader_enable_write(1);
        while (!nrv_dma_writer_done_read()) { }
        nrv_dma_writer_enable_write(0); nrv_dma_reader_enable_write(0);
        flush_cpu_dcache();
        int ok = 1;
        for (int i = 0; i < 64; i++) if (dst[i] != src[i]) ok = 0;
        printf("SELFTEST,dma_mem2mem,256B,%s\n", ok ? "PASS" : "FAIL");
        have_dma = ok;
    }
#endif
}

int main(void)
{
    printf("\ncoupling_bench: VexRiscv + npu_v2 (CFU = tight, nrv_vmm_axil = loose)\n");
#ifdef NRV_HAS_CFU
    have_cfu = (cfu_id() == 0x4E524346u);
    if (have_cfu) nrv_cfu_init();
#endif
    have_vmm = nrv_vmm_init();
    printf("CFU id ok=%d  VMM id ok=%d  WBUF=%d words\n", have_cfu, have_vmm, nrv_cfu_wbuf_words());
    selftest();
    {
        uint32_t c0 = rd_mcycle(), c1 = rd_mcycle();
        printf("mcycle read overhead = %lu\n", (unsigned long)(c1 - c0));
    }

    /* synthetic GEMV shapes (as in litex/RESULTS.md) */
    for (int i = 0; i < MAXW; i++) Wrand[i] = rnd8(127);
    static const wl_t syn[] = {
        { "MV16x64",   16,  64, 1, Wrand, "SYN" },
        { "MV64x64",   64,  64, 1, Wrand, "SYN" },
        { "MV256x256", 256, 256, 1, Wrand, "SYN" },
    };
    for (unsigned i = 0; i < sizeof(syn) / sizeof(syn[0]); i++) bench(&syn[i]);

    /* real layers of the compiled models (DHT MLP, vibration CNN, KWS DS-CNN) */
    static const wl_t layers[] = { MODEL_LAYERS };
    for (unsigned i = 0; i < sizeof(layers) / sizeof(layers[0]); i++) bench(&layers[i]);

    /* bit-plane cheap pass / escalation */
    bench_bp("MV64x64", Wrand, 64, 64, 1);
    bench_bp("VIB_L4", VIB_L4_W, 32, 80, 64);
    bench_bp("KWS_L2", KWS_L2_W, 64, 64, 125);

    printf("DONE\n");
    sim_finish_finish_write(1);
    return 0;
}
