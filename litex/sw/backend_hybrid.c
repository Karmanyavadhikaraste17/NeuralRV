/*
 * backend_hybrid.c -- HYBRID coupling policy: choose, per layer, between the tight (CFU) and
 * loose (bus VMM) attachments of the same npu_v2 datapath, from the layer shape alone.
 *
 * The rule is calibrated on the measured crossover (litex/RESULTS_v2.md, section 3):
 *   - a weight matrix that is re-used across calls (conv / im2col, calls_same_w > 1) and fits
 *     the CFU weight buffer (rows*ceil(cols/4) <= 256 words)  -> TIGHT_BUF
 *   - re-used, too big for WBUF but fits the VMM WMEM (4 KB) and the matvec is wide enough
 *     to hide the per-pass bus overhead                          -> LOOSE (resident, DMA upload)
 *   - large single-use matrices (>= 16 K weights) with a pre-packed copy -> LOOSE (DMA stream)
 *   - otherwise (small FC layers called once)                    -> TIGHT (stream from D$)
 * LOOSE_DMA needs the compiler-emitted tile-layout copy (nrv_vmm_prepack); without it the
 * VMM backend falls back to CPU stores (PIO), which never wins -- see RESULTS_v2.md.
 * With -DNRV_BACKEND_HYBRID this file provides the CONTRACTS.md section 6 hooks. The layer
 * code tells the policy how often W will be re-used with nrv_hybrid_set_hint(calls); the
 * default (1) is the conservative FC assumption.
 */
#include <stdint.h>
#include "nrv_backend.h"

#ifndef NRV_HYB_LOOSE_MIN_COLS
#define NRV_HYB_LOOSE_MIN_COLS 32    /* calibrated: below this the 4-row bus pass overhead dominates */
#endif
#ifndef NRV_HYB_DMA_MIN_WEIGHTS
#define NRV_HYB_DMA_MIN_WEIGHTS 16384 /* calibrated: single-use matrices this large stream faster by DMA */
#endif
#ifndef NRV_HYB_WMEM_WORDS
#define NRV_HYB_WMEM_WORDS 1024      /* 4 KB WMEM */
#endif
#ifndef NRV_HYB_WBUF_WORDS
#define NRV_HYB_WBUF_WORDS 256       /* 1 KB CFU WBUF */
#endif

const char *const nrv_cpl_name[NRV_CPL_N] = { "SW", "TIGHT", "TIGHT_BUF", "LOOSE_PIO", "LOOSE_RES", "LOOSE_DMA" };

static int hint_calls = 1;
void nrv_hybrid_set_hint(int calls_same_w) { hint_calls = calls_same_w > 0 ? calls_same_w : 1; }

int nrv_hybrid_choose(int rows, int cols, int calls_same_w)
{
    int kt = (cols + 3) >> 2;
    int tile_words = ((rows + 3) >> 2) * kt * 4;
    if (calls_same_w > 1 && rows * kt <= NRV_HYB_WBUF_WORDS)
        return NRV_CPL_TIGHT_BUF;
    if (calls_same_w > 1 && tile_words <= NRV_HYB_WMEM_WORDS && cols >= NRV_HYB_LOOSE_MIN_COLS)
        return NRV_CPL_LOOSE_DMA;
    if (rows * cols >= NRV_HYB_DMA_MIN_WEIGHTS)   /* big single-use GEMV: DMA streaming wins */
        return NRV_CPL_LOOSE_DMA;
    return NRV_CPL_TIGHT;
}

/* Bit-plane / packed-int4 weights: the CFU has no nibble-packed weight buffer, so its path streams
 * from the D$ on every call, while the VMM keeps the packed planes resident. Any re-used matrix that
 * fits WMEM therefore goes loose (litex/RESULTS_v2.md, finding 4). */
int nrv_hybrid_choose_bp(int rows, int cols, int calls_same_w)
{
    int tile_words = ((rows + 3) >> 2) * ((cols + 3) >> 2) * 4;
    if (calls_same_w > 1 && tile_words <= NRV_HYB_WMEM_WORDS)
        return NRV_CPL_LOOSE_DMA;
    return nrv_hybrid_choose(rows, cols, calls_same_w);
}

/* 1-entry memo: a conv layer calls the hook once per output position with the same W */
static const void *memo_w;
static int memo_rows, memo_cols, memo_calls, memo_choice;

static inline int choose_memo(const void *W, int rows, int cols)
{
    if (W != memo_w || rows != memo_rows || cols != memo_cols || hint_calls != memo_calls) {
        memo_choice = nrv_hybrid_choose(rows, cols, hint_calls);
        memo_w = W; memo_rows = rows; memo_cols = cols; memo_calls = hint_calls;
    }
    return memo_choice;
}

void nrv_hybrid_matvec_s8(const int8_t *W, const int8_t *x, int32_t *acc, int rows, int cols)
{
    switch (choose_memo(W, rows, cols)) {
    case NRV_CPL_TIGHT_BUF: nrv_cfu_matvec_s8_buf(W, x, acc, rows, cols); break;
    case NRV_CPL_LOOSE_DMA:
    case NRV_CPL_LOOSE_RES: nrv_vmm_matvec_s8(W, x, acc, rows, cols); break;
    default:                nrv_cfu_matvec_s8(W, x, acc, rows, cols); break;
    }
}

#ifdef NRV_BACKEND_HYBRID
void nrv_backend_matvec_s8(const int8_t *W, const int8_t *x, int32_t *acc, int rows, int cols)
{
    nrv_hybrid_matvec_s8(W, x, acc, rows, cols);
}
/* bit-plane: see nrv_hybrid_choose_bp(). */
void nrv_backend_matvec_bp(const uint8_t *Whi, const uint8_t *Wlo, const int8_t *x,
                           int32_t *acc_hi, int32_t *acc_lo, int rows, int cols, int do_lo)
{
    int c = nrv_hybrid_choose_bp(rows, cols, hint_calls);
    if (c == NRV_CPL_LOOSE_DMA || c == NRV_CPL_LOOSE_RES)
        nrv_vmm_matvec_bp(Whi, Wlo, x, acc_hi, acc_lo, rows, cols, do_lo);
    else
        nrv_cfu_matvec_bp(Whi, Wlo, x, acc_hi, acc_lo, rows, cols, do_lo);
}
#endif
