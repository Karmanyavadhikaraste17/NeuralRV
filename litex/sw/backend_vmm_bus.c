/*
 * backend_vmm_bus.c -- LOOSE coupling: the student's npu_v2 accelerator nrv_vmm_axil as an
 * AXI4-Lite slave on the LiteX bus (litex/nrv_soc.py, VMM_BASE = 0x8400_0000, N = 4 lanes,
 * 4 KB WMEM, 1 KB XMEM). Raw accumulators are read back from ACC[c] (no POST), XZP = 0.
 *
 * Implements CONTRACTS.md section 6 (strong definitions with -DNRV_BACKEND_VMM_BUS):
 *   nrv_backend_matvec_s8 -> W8A8 passes of 4 output rows (ROW_EN masks the ragged tail)
 *   nrv_backend_matvec_bp -> W4A8 passes: each tile row holds a packed nibble pair, so one pass
 *                            gives 8 output rows; the packed plane format of CONTRACTS.md 5 is
 *                            exactly the VMM's W4A8 WMEM format, so no repacking is needed.
 * Weight residency: a small table of matrices living in WMEM (bump allocator, evict-all on
 * overflow). Mode PIO disables it (upload every call), RESIDENT keeps W between calls,
 * DMA = RESIDENT + LiteX DMA upload from a pre-packed tile-layout copy.
 */
#include <stdint.h>
#include <generated/soc.h>
#include <generated/mem.h>
#include <generated/csr.h>
#include "nrv_backend.h"

#ifndef VMM_BASE
#error "SoC has no 'vmm' region (build with litex/nrv_soc.py)"
#endif
#define NRV_VMM_BASE ((uint32_t)VMM_BASE)
#include "nrv_vmm_regs.h"

#define MEMWIN     ((uint32_t)NRV_SOC_VMM_MEMWIN)
#define WWORDS     ((int)(NRV_SOC_VMM_WMEM_BYTES / 4))
#define XWORDS     ((int)(NRV_SOC_VMM_XMEM_BYTES / 4))
#define VREG(off)  (*(volatile uint32_t *)(NRV_VMM_BASE + (off)))
#define WMEMP      ((volatile uint32_t *)(NRV_VMM_BASE + 1u * MEMWIN))
#define XMEMP      ((volatile uint32_t *)(NRV_VMM_BASE + 2u * MEMWIN))
#define TN 4      /* rows per tile (N) */

static int vmm_mode = NRV_VMM_RESIDENT;
static uint32_t sh_kt = 0xFFFFFFFFu, sh_rowen = 0xFFFFFFFFu;
static uint32_t last_upload;

/* residency table */
#define NENT 6
typedef struct { const void *p; int mrows, cols, base, words; } ent_t;
static ent_t ent[NENT];
static int nent, wtop;

/* DMA pre-packed copies */
#define NPRE 16
static struct { const void *w; int rows, cols; const uint32_t *pk; } pre[NPRE];
static int npre;

void nrv_vmm_invalidate(void) { nent = 0; wtop = 0; }
void nrv_vmm_set_mode(int m) { vmm_mode = m; nrv_vmm_invalidate(); }
uint32_t nrv_vmm_last_upload_words(void) { return last_upload; }

int nrv_vmm_init(void)
{
    if (VREG(NRV_ID) != 0x4E525632u)
        return 0;
    VREG(NRV_XZP)   = 0;
    VREG(NRV_XBASE) = 0;
    VREG(NRV_CTRL)  = NRV_CTRL_CNT_CLEAR;
    VREG(NRV_STATUS) = NRV_ST_DONE;
    sh_kt = sh_rowen = 0xFFFFFFFFu;
    nrv_vmm_invalidate();
    return 1;
}

static inline uint32_t mword(const uint8_t *row, int c, int cols, int aligned)
{
    if (aligned)
        return *(const uint32_t *)(row + c);
    uint32_t v = 0;
    for (int j = 0; j < 4; j++)
        if (c + j < cols) v |= (uint32_t)row[c + j] << (8 * j);
    return v;
}

/* tile layout of block b: word (k*TN + r) = M[4b+r][4k..4k+3] */
static void upload_blocks(const uint8_t *M, int mrows, int cols, int b0, int nb, int wbase)
{
    int kt = (cols + 3) >> 2;
    int aligned = ((((uintptr_t)M) & 3u) == 0) && ((cols & 3) == 0);
    volatile uint32_t *d = WMEMP + wbase;
    for (int b = b0; b < b0 + nb; b++) {
        const uint8_t *rp[TN];
        for (int r = 0; r < TN; r++)
            rp[r] = (TN * b + r < mrows) ? M + (long)(TN * b + r) * cols : 0;
        for (int k = 0; k < kt; k++)
            for (int r = 0; r < TN; r++)
                *d++ = rp[r] ? mword(rp[r], 4 * k, cols, aligned) : 0u;
    }
    last_upload += (uint32_t)(nb * kt * TN);
}

int nrv_vmm_prepack_words(int rows, int cols)
{
    return ((rows + TN - 1) / TN) * ((cols + 3) >> 2) * TN;
}

void nrv_vmm_prepack(const int8_t *W, int rows, int cols, uint32_t *dst)
{
    int kt = (cols + 3) >> 2, nb = (rows + TN - 1) / TN;
    const uint8_t *M = (const uint8_t *)W;
    uint32_t *d = dst;
    for (int b = 0; b < nb; b++)
        for (int k = 0; k < kt; k++)
            for (int r = 0; r < TN; r++)
                *d++ = (TN * b + r < rows) ? mword(M + (long)(TN * b + r) * cols, 4 * k, cols, 0) : 0u;
    if (npre < NPRE) {
        pre[npre].w = W; pre[npre].rows = rows; pre[npre].cols = cols; pre[npre].pk = dst; npre++;
    }
}

static const uint32_t *find_pre(const void *M, int mrows, int cols)
{
    for (int i = 0; i < npre; i++)
        if (pre[i].w == M && pre[i].rows == mrows && pre[i].cols == cols) return pre[i].pk;
    return 0;
}

#ifdef CSR_NRV_DMA_READER_BASE_ADDR
static void dma_copy(const uint32_t *src, int wbase, int words)
{
    nrv_dma_writer_enable_write(0);
    nrv_dma_reader_enable_write(0);
    nrv_dma_writer_base_write((uint64_t)(NRV_VMM_BASE + MEMWIN + 4u * (uint32_t)wbase));
    nrv_dma_writer_length_write((uint32_t)words * 4u);
    nrv_dma_writer_enable_write(1);
    nrv_dma_reader_base_write((uint64_t)(uintptr_t)src);
    nrv_dma_reader_length_write((uint32_t)words * 4u);
    nrv_dma_reader_enable_write(1);
    while (!nrv_dma_writer_done_read()) { }
    nrv_dma_writer_enable_write(0);
    nrv_dma_reader_enable_write(0);
    last_upload += (uint32_t)words;
}
#endif

/* upload blocks [b0, b0+nb) of M to wbase, by DMA when a pre-packed copy exists */
static void load_blocks(const uint8_t *M, int mrows, int cols, int b0, int nb, int wbase)
{
#ifdef CSR_NRV_DMA_READER_BASE_ADDR
    if (vmm_mode == NRV_VMM_DMA) {
        const uint32_t *pk = find_pre(M, mrows, cols);
        if (pk) {
            int wpb = ((cols + 3) >> 2) * TN;
            dma_copy(pk + (long)b0 * wpb, wbase, nb * wpb);
            return;
        }
    }
#endif
    upload_blocks(M, mrows, cols, b0, nb, wbase);
}

static int resident_base(const uint8_t *M, int mrows, int cols, int words)
{
    for (int i = 0; i < nent; i++)
        if (ent[i].p == M && ent[i].mrows == mrows && ent[i].cols == cols) return ent[i].base;
    if (words > WWORDS) return -1;
    if (wtop + words > WWORDS || nent == NENT) nrv_vmm_invalidate();
    int base = wtop;
    load_blocks(M, mrows, cols, 0, (mrows + TN - 1) / TN, base);
    ent[nent].p = M; ent[nent].mrows = mrows; ent[nent].cols = cols;
    ent[nent].base = base; ent[nent].words = words; nent++;
    wtop += words;
    return base;
}

static void put_x(const int8_t *x, int cols)
{
    int kt = (cols + 3) >> 2;
    volatile uint32_t *d = XMEMP;
    if ((((uintptr_t)x) & 3u) == 0 && (cols & 3) == 0) {
        const uint32_t *s = (const uint32_t *)x;
        for (int k = 0; k < kt; k++) d[k] = s[k];
    } else {
        for (int k = 0; k < kt; k++) d[k] = mword((const uint8_t *)x, 4 * k, cols, 0);
    }
    if (sh_kt != (uint32_t)kt) { VREG(NRV_KT) = (uint32_t)kt; sh_kt = (uint32_t)kt; }
}

/* run all tiles of matrix M (mrows tile rows). w4: each tile row = 2 outputs. */
static void run_matrix(const uint8_t *M, int mrows, int cols, int w4, int32_t *out, int nout)
{
    int kt = (cols + 3) >> 2;
    int wpb = kt * TN;
    int nb = (mrows + TN - 1) / TN;
    int words = nb * wpb;
    int base = (vmm_mode == NRV_VMM_PIO) ? -1 : resident_base(M, mrows, cols, words);
    int bpb = WWORDS / wpb;           /* blocks per WMEM batch (non-resident path) */
    uint32_t ctrl = NRV_CTRL_START | NRV_CTRL_CLEAR_ACC | (w4 ? NRV_CTRL_MODE_W4 : 0);
    int opt = w4 ? 2 * TN : TN;       /* outputs per tile */
    if (base < 0 && vmm_mode != NRV_VMM_PIO) nrv_vmm_invalidate();   /* streaming evicts */
    for (int b = 0; b < nb; b++) {
        int slot;
        if (base >= 0) {
            slot = base + b * wpb;
        } else {
            int s = b % bpb;
            if (s == 0) load_blocks(M, mrows, cols, b, (nb - b < bpb) ? nb - b : bpb, 0);
            slot = s * wpb;
        }
        int rin = mrows - TN * b; if (rin > TN) rin = TN;
        uint32_t rowen = (1u << rin) - 1u;
        if (rowen != sh_rowen) { VREG(NRV_ROWEN_A) = rowen; sh_rowen = rowen; }
        VREG(NRV_WBASE_A) = (uint32_t)slot;
        VREG(NRV_CTRL) = ctrl;
        while (!(VREG(NRV_STATUS) & NRV_ST_DONE)) { }
        int o0 = b * opt;
        int n = nout - o0; if (n > opt) n = opt;
        for (int i = 0; i < n; i++) out[o0 + i] = (int32_t)VREG(NRV_ACC(i));
        VREG(NRV_STATUS) = NRV_ST_DONE;
    }
}

void nrv_vmm_matvec_s8(const int8_t *W, const int8_t *x, int32_t *acc, int rows, int cols)
{
    put_x(x, cols);
    run_matrix((const uint8_t *)W, rows, cols, 0, acc, rows);
}

void nrv_vmm_matvec_bp(const uint8_t *Whi, const uint8_t *Wlo, const int8_t *x,
                       int32_t *acc_hi, int32_t *acc_lo, int rows, int cols, int do_lo)
{
    int prow = (rows + 1) / 2;
    put_x(x, cols);
    run_matrix(Whi, prow, cols, 1, acc_hi, rows);
    if (do_lo)
        run_matrix(Wlo, prow, cols, 1, acc_lo, rows);
}

#ifdef NRV_BACKEND_VMM_BUS
void nrv_backend_matvec_s8(const int8_t *W, const int8_t *x, int32_t *acc, int rows, int cols)
{
    nrv_vmm_matvec_s8(W, x, acc, rows, cols);
}
void nrv_backend_matvec_bp(const uint8_t *Whi, const uint8_t *Wlo, const int8_t *x,
                           int32_t *acc_hi, int32_t *acc_lo, int rows, int cols, int do_lo)
{
    nrv_vmm_matvec_bp(Whi, Wlo, x, acc_hi, acc_lo, rows, cols, do_lo);
}
#endif
