// =============================================================================
// cwru_bench -- WHOLE CWRU vibration models (nrvc-generated C + sw/nrv_nn, unmodified) on
// nrv_soc, with the CONTRACTS.md section 6 backend hooks routed to one coupling at a time:
//   SW | TIGHT (CFU stream) | TIGHT_BUF (CFU WBUF) | LOOSE_RES (bus VMM, CPU upload, resident)
//   | LOOSE_DMA (bus VMM, LiteX DMA of a pre-packed copy) | HYBRID (per-call policy by shape)
//
// Models: vibnet_cwru_s (W8A8), vibnet_cwru_s_w4 (packed int4 weights -> nrv_backend_matvec_bp),
//         vibnet_cwru_s_bp (bit-plane cheap pass + margin-gated escalation -> _bp hook).
//
// Output (parsed by litex/sim/run_cwru.py):
//   E2E,<model>,<method>,<cycles>,<instret>,<PASS|FAIL>,<action>
//       whole inference of sample 0 (cold weight caches, warm I$; 2nd of 2 runs);
//       action = nrv_exit_info_t.action (bit-plane cascade: 1 exit, 2 escalate, ...);
//       PASS = int8 logits of ALL CWRU_NS samples bit-exact vs the host golden.
//   LAYER,<model>,<method>,<W-tag>,<rows>,<cols>,<calls>,<hook cycles>,<choice>
//       time spent inside the backend hook per weight matrix (separate profiling run).
// =============================================================================
#include <stdio.h>
#include <stdint.h>
#include <string.h>
#include <generated/soc.h>
#include <generated/csr.h>
#include <system.h>
#include "nrv_backend.h"
#include "nrv_vmm_regs.h"
#include "nrv_nn.h"
#include "vibnet_cwru_s.h"
#include "vibnet_cwru_s_w4.h"
#include "vibnet_cwru_s_bp.h"
#include "cwru_data.h"

static inline uint32_t rd_mcycle(void)   { uint32_t v; __asm__ volatile("csrr %0, mcycle"   : "=r"(v)); return v; }
static inline uint32_t rd_minstret(void) { uint32_t v; __asm__ volatile("csrr %0, minstret" : "=r"(v)); return v; }

enum { M_SW, M_TIGHT, M_TIGHT_BUF, M_LOOSE_RES, M_LOOSE_DMA, M_HYBRID, M_HYBRID_ST, M_N };
static const char *mname[M_N] = { "SW", "TIGHT", "TIGHT_BUF", "LOOSE_RES", "LOOSE_DMA", "HYBRID", "HYBRID_ST" };
/* HYBRID    : run-time policy per call (backend_hybrid.c: hint + memo + nrv_hybrid_matvec_s8)
 * HYBRID_ST : the same policy decided ONCE per weight matrix (as a compiler would emit it) and the
 *             kernel called directly -- separates the policy's choices from its dispatch cost.
 * CWRU_METHODS: bit mask of the methods to run (default all). */
#ifndef CWRU_METHODS
#define CWRU_METHODS 0x7F
#endif
static int g_m = M_SW;
static int have_cfu, have_vmm;

/* ---- per weight-matrix bookkeeping (discovery run: calls per W = the compiler's re-use hint) */
#define NP 24
typedef struct { const void *w; int rows, cols, bp; uint32_t calls, cyc; int choice; } prof_t;
static prof_t prof[NP];
static int nprof, profiling, discovering;

static prof_t *lookup(const void *w, int rows, int cols, int bp)
{
    for (int i = 0; i < nprof; i++)
        if (prof[i].w == w && prof[i].rows == rows && prof[i].cols == cols) return &prof[i];
    if (!discovering || nprof == NP) return 0;
    prof_t *p = &prof[nprof++];
    p->w = w; p->rows = rows; p->cols = cols; p->bp = bp; p->calls = 0; p->cyc = 0; p->choice = 0;
    return p;
}

static int choice_of(const void *w, int rows, int cols)   /* HYBRID_ST: bound once per W */
{
    static const void *mw; static int mr, mc, mch;
    if (w == mw && rows == mr && cols == mc) return mch;
    prof_t *p = lookup(w, rows, cols, 0);
    mw = w; mr = rows; mc = cols; mch = p ? p->choice : NRV_CPL_TIGHT;
    return mch;
}

static int hint_of(const void *w, int rows, int cols)
{
    /* 1-entry memo: a conv layer calls the hook once per output position with the same W */
    static const void *mw; static int mr, mc, mh;
    if (w == mw && rows == mr && cols == mc) return mh;
    prof_t *p = lookup(w, rows, cols, 0);
    mw = w; mr = rows; mc = cols; mh = p ? (int)p->calls : 1;
    return mh;
}

static void s8_dispatch(const int8_t *W, const int8_t *x, int32_t *acc, int rows, int cols)
{
    switch (g_m) {
    case M_TIGHT:     nrv_cfu_matvec_s8(W, x, acc, rows, cols); break;
    case M_TIGHT_BUF: nrv_cfu_matvec_s8_buf(W, x, acc, rows, cols); break;
    case M_LOOSE_RES: case M_LOOSE_DMA: nrv_vmm_matvec_s8(W, x, acc, rows, cols); break;
    case M_HYBRID:
        nrv_hybrid_set_hint(hint_of(W, rows, cols));
        nrv_hybrid_matvec_s8(W, x, acc, rows, cols);
        break;
    case M_HYBRID_ST:
        switch (choice_of(W, rows, cols)) {
        case NRV_CPL_TIGHT_BUF: nrv_cfu_matvec_s8_buf(W, x, acc, rows, cols); break;
        case NRV_CPL_LOOSE_RES: case NRV_CPL_LOOSE_DMA: nrv_vmm_matvec_s8(W, x, acc, rows, cols); break;
        default:                nrv_cfu_matvec_s8(W, x, acc, rows, cols); break;
        }
        break;
    default:          nrv_sw_matvec_s8(W, x, acc, rows, cols); break;
    }
}

static void bp_dispatch(const uint8_t *Wh, const uint8_t *Wl, const int8_t *x,
                        int32_t *ah, int32_t *al, int rows, int cols, int do_lo)
{
    int m = g_m;
    if (m == M_HYBRID || m == M_HYBRID_ST) {
        int c = (m == M_HYBRID) ? nrv_hybrid_choose_bp(rows, cols, hint_of(Wh, rows, cols))
                                : choice_of(Wh, rows, cols);
        m = (c == NRV_CPL_LOOSE_DMA || c == NRV_CPL_LOOSE_RES) ? M_LOOSE_DMA : M_TIGHT;
    }
    switch (m) {
    case M_TIGHT: case M_TIGHT_BUF: nrv_cfu_matvec_bp(Wh, Wl, x, ah, al, rows, cols, do_lo); break;
    case M_LOOSE_RES: case M_LOOSE_DMA: nrv_vmm_matvec_bp(Wh, Wl, x, ah, al, rows, cols, do_lo); break;
    default: nrv_sw_matvec_bp(Wh, Wl, x, ah, al, rows, cols, do_lo); break;
    }
}

/* ---- the CONTRACTS.md section 6 hooks (strong; override the weak nrv_nn defaults) ---- */
void nrv_backend_matvec_s8(const int8_t *W, const int8_t *x, int32_t *acc, int rows, int cols)
{
    if (!(profiling | discovering)) { s8_dispatch(W, x, acc, rows, cols); return; }
    prof_t *p = lookup(W, rows, cols, 0);
    uint32_t c0 = rd_mcycle();
    s8_dispatch(W, x, acc, rows, cols);
    uint32_t c1 = rd_mcycle();
    if (p) { p->cyc += c1 - c0; if (discovering) p->calls++; }
}

void nrv_backend_matvec_bp(const uint8_t *Wh, const uint8_t *Wl, const int8_t *x,
                           int32_t *ah, int32_t *al, int rows, int cols, int do_lo)
{
    if (!(profiling | discovering)) { bp_dispatch(Wh, Wl, x, ah, al, rows, cols, do_lo); return; }
    prof_t *p = lookup(Wh, rows, cols, 1 + do_lo);
    uint32_t c0 = rd_mcycle();
    bp_dispatch(Wh, Wl, x, ah, al, rows, cols, do_lo);
    uint32_t c1 = rd_mcycle();
    if (p) {
        p->cyc += c1 - c0;
        if (discovering) {
            p->calls++;
            if (do_lo && Wl) { prof_t *q = lookup(Wl, rows, cols, 3); if (q) q->calls++; }
        }
    }
}

/* ---- models ---- */
typedef int (*run_fn)(const int8_t *, int8_t *, nrv_exit_info_t *);
typedef struct { const char *name; run_fn run; const int8_t (*gold)[10]; const int *gtop; } model_t;
static const model_t models[] = {
    { "CWRU_S",    vibnet_cwru_s_run,    vibnet_cwru_s_gold,    vibnet_cwru_s_gold_top },
    { "CWRU_S_W4", vibnet_cwru_s_w4_run, vibnet_cwru_s_w4_gold, vibnet_cwru_s_w4_gold_top },
    { "CWRU_S_BP", vibnet_cwru_s_bp_run, vibnet_cwru_s_bp_gold, vibnet_cwru_s_bp_gold_top },
};

static uint32_t prepool[4096];

static int same10(const int8_t *a, const int8_t *b)   /* LiteX libbase has no memcmp */
{
    for (int i = 0; i < 10; i++) if (a[i] != b[i]) return 0;
    return 1;
}

static void invalidate_all(void)
{
    if (have_cfu) nrv_cfu_invalidate();
    if (have_vmm) nrv_vmm_invalidate();
}

static int method_ok(int m)
{
    if (!((CWRU_METHODS >> m) & 1)) return 0;
    if (m == M_TIGHT || m == M_TIGHT_BUF) return have_cfu;
    if (m == M_LOOSE_RES || m == M_LOOSE_DMA) return have_vmm;
    if (m == M_HYBRID || m == M_HYBRID_ST) return have_cfu && have_vmm;
    return 1;
}

static void bench_model(const model_t *md)
{
    int8_t o[10];
    /* discovery (SW): which weight matrices, their shapes and re-use counts */
    nprof = 0; g_m = M_SW; discovering = 1;
    md->run(cwru_x[0], o, 0);
    discovering = 0;
    for (int i = 0; i < nprof; i++)          /* HYBRID_ST: the per-matrix decision, made once */
        prof[i].choice = (prof[i].bp ? nrv_hybrid_choose_bp : nrv_hybrid_choose)(prof[i].rows, prof[i].cols,
                                                                                (int)prof[i].calls);
    /* compiler-emitted tile-layout copies for the DMA path (offline in a real flow; not timed) */
    int used = 0;
    if (have_vmm)
        for (int i = 0; i < nprof; i++) {
            int mrows = prof[i].bp ? (prof[i].rows + 1) / 2 : prof[i].rows;
            int words = nrv_vmm_prepack_words(mrows, prof[i].cols);
            if (used + words > (int)(sizeof(prepool) / 4)) break;
            nrv_vmm_prepack((const int8_t *)prof[i].w, mrows, prof[i].cols, prepool + used);
            used += words;
        }

    for (int m = 0; m < M_N; m++) {
        if (!method_ok(m)) continue;
        g_m = m;
        if (have_vmm) nrv_vmm_set_mode(m == M_LOOSE_RES ? NRV_VMM_RESIDENT : NRV_VMM_DMA);
        /* timed: 2 runs on sample 0, weight caches invalidated before each, report the 2nd */
        uint32_t c0 = 0, c1 = 0, i0 = 0, i1 = 0;
        nrv_exit_info_t info;
        for (int rep = 0; rep < 2; rep++) {
            invalidate_all();
            memset(&info, 0, sizeof(info));
            i0 = rd_minstret(); c0 = rd_mcycle();
            md->run(cwru_x[0], o, &info);
            c1 = rd_mcycle(); i1 = rd_minstret();
        }
        /* bit-exact on all samples */
        int ok = 1;
#ifdef CWRU_QUICK                       /* link-order study: only the output of the timed run */
        ok = same10(o, md->gold[0]);
#else
        for (int s = 0; s < CWRU_NS; s++) {
            invalidate_all();
            int t = md->run(cwru_x[s], o, 0);
            if (t != md->gtop[s] || !same10(o, md->gold[s])) ok = 0;
        }
#endif
        printf("E2E,%s,%s,%lu,%lu,%s,%d\n", md->name, mname[m], (unsigned long)(c1 - c0),
               (unsigned long)(i1 - i0), ok ? "PASS" : "FAIL", info.action);
        /* per-matrix hook cycles */
        for (int i = 0; i < nprof; i++) prof[i].cyc = 0;
        invalidate_all();
        profiling = 1;
        md->run(cwru_x[0], o, 0);
        profiling = 0;
        for (int i = 0; i < nprof; i++) {
            if (prof[i].bp == 3) continue;      /* low plane: accounted with its high plane */
            const char *ch = mname[m];
            if (m == M_HYBRID || m == M_HYBRID_ST) {
                int c = (prof[i].bp ? nrv_hybrid_choose_bp : nrv_hybrid_choose)(prof[i].rows, prof[i].cols, (int)prof[i].calls);
                ch = prof[i].bp ? ((c == NRV_CPL_LOOSE_DMA || c == NRV_CPL_LOOSE_RES) ? "LOOSE_DMA" : "TIGHT")
                                : nrv_cpl_name[c];
            }
            printf("LAYER,%s,%s,W%d%s,%d,%d,%lu,%lu,%s\n", md->name, mname[m], i,
                   prof[i].bp ? "bp" : "", prof[i].rows, prof[i].cols, (unsigned long)prof[i].calls,
                   (unsigned long)prof[i].cyc, ch);
        }
    }
}

int main(void)
{
    printf("\ncwru_bench: whole CWRU vibration models, hooks -> SW / CFU / bus VMM / hybrid\n");
#ifdef NRV_HAS_CFU
    have_cfu = (cfu_id() == 0x4E524346u);
    if (have_cfu) nrv_cfu_init();
#endif
    have_vmm = nrv_vmm_init();
    printf("CFU ok=%d VMM ok=%d samples=%d\n", have_cfu, have_vmm, CWRU_NS);
    for (unsigned i = 0; i < sizeof(models) / sizeof(models[0]); i++) bench_model(&models[i]);
    printf("DONE\n");
    sim_finish_finish_write(1);
    return 0;
}
