/*
 * nrv_hw.c - built-in hardware access for libnrv: NeuralRV SoC (NPU v2 + DMA), LiteX/VexRiscv
 * (NPU v2 on the bus + CFU), or nothing (PC, or a SoC without an accelerator). The rest of the
 * library contains no register address and no #ifdef on the platform.
 */
#include "nrv_core.h"

#if defined(__riscv)
static uint32_t hw_cycles(void) { uint32_t c; __asm__ volatile("csrr %0, mcycle" : "=r"(c)); return c; }
#endif

/* ===================================================== NeuralRV own SoC == */
#if defined(__riscv) && !defined(NRV_TARGET_LITEX)
#include "neuralrv_regs.h"
#include "nrv_vmm_regs.h"
#define HAVE_VMM 1
#define VMM_MEMWIN NRV_VMM_MEMWIN

/* n rows of `run` words, destination advancing by `step` words per row. The caches are
 * write-through, so the source in memory is always up to date. */
static int hw_dma(volatile uint32_t *dst, uint32_t step, const uint32_t *src, uint32_t run, uint32_t n)
{
    uint32_t t = 0;
    while (NRV_DMA_STATUS & NRV_DMA_STATUS_BUSY_Msk)    /* a transfer of the program itself: registers are locked */
        if (++t > 2000000u)
            return -1;
    t = 0;
    NRV_DMA_SRC = (uint32_t)(uintptr_t)src;
    NRV_DMA_DST = (uint32_t)(uintptr_t)dst;
    NRV_DMA_LENGTH = run;
    NRV_DMA_CONFIG = run;
    NRV_DMA_SRC_STRIDE = 4u * run;
    NRV_DMA_DST_STRIDE = 4u * step;
    NRV_DMA_ROW_COUNT = n;
    NRV_DMA_CTRL = NRV_DMA_CTRL_START_Msk;
    while (!(NRV_DMA_STATUS & NRV_DMA_STATUS_DONE_Msk))
        if (++t > 200000u)
            return -1;
    return NRV_DMA_STATUS & (NRV_DMA_STATUS_RD_ERR_Msk | NRV_DMA_STATUS_WR_ERR_Msk) ? -1 : 0;
}

/* ======================================================== LiteX SoC ====== */
#elif defined(__riscv) && defined(NRV_TARGET_LITEX)
#include <generated/soc.h>
#include <generated/mem.h>
#include <generated/csr.h>
#ifdef VMM_BASE
#define NRV_VMM_BASE ((uint32_t)VMM_BASE)
#define HAVE_VMM 1
#define VMM_MEMWIN ((uint32_t)NRV_SOC_VMM_MEMWIN)
#endif
#include "nrv_vmm_regs.h"
#endif

#if defined(HAVE_VMM)
static int vmm_probe(nrv_hw_t *h)
{
    if (NRV_VMM_REG(NRV_ID) != 0x4E525632u)            /* "NRV2" */
        return 0;
    uint32_t info = NRV_VMM_REG(NRV_INFO), n = info >> 24;
    h->has_array = 1;
    h->n = (uint8_t)n;
    h->w_bytes = ((info >> 12) & 0xFFFu) * n;
    h->x_bytes = (info & 0xFFFu) * n;
    h->w = (volatile uint32_t *)(NRV_VMM_BASE + 1u * VMM_MEMWIN);
    h->x = (volatile uint32_t *)(NRV_VMM_BASE + 2u * VMM_MEMWIN);
    return 0;
}

static void vmm_open(int u8) { NRV_VMM_REG(NRV_XZP) = u8 ? 0x80u : 0u; }

/* Kept small on purpose: the job loop has to stay inside a 512-byte instruction cache. Results of
 * a full 4-row job are stored while the next job already runs. */
static __attribute__((noinline, optimize("O2"))) int vmm_run(const nrv_run_t *r)
{
    volatile uint32_t *v = (volatile uint32_t *)NRV_VMM_BASE;
    const uint32_t ctrl = NRV_CTRL_START | NRV_CTRL_ZSKIP | (r->clear ? NRV_CTRL_CLEAR_ACC : 0u) | (r->w4 ? NRV_CTRL_MODE_W4 : 0u);
    const uint32_t n = r->n_out, step = r->wstep ? r->wstep : r->xstep;
    /* the one register that changes from job to job */
    volatile uint32_t *reg = r->wstep ? &v[NRV_WBASE_A / 4] : &v[NRV_XBASE / 4];
    uint32_t c = r->count, reps = r->reps, x0 = r->wstep ? r->w : r->x, pos = x0, patience = 40000000u;
    const int32_t ys = r->ys, gy = r->gy;
    nrv_y32_t *y0 = r->y, *y = y0;
    v[NRV_KT / 4] = r->kt;
    v[NRV_ROWEN_A / 4] = r->rows;
    v[NRV_WBASE_A / 4] = r->w;
    v[NRV_XBASE / 4] = r->x;
    v[NRV_CTRL / 4] = ctrl;
    for (;;) {
        nrv_y32_t *p = y;
        while (!(v[NRV_STATUS / 4] & NRV_ST_DONE))
            if (!--patience) return -1;
        /* where the next job goes */
        if (--c) { pos += step; y += gy; }
        else if (--reps) { c = r->count; pos = x0 += r->xrep; y = y0 += r->yrep; }
        if (n == 4 && !r->add) {
            uint32_t a = v[NRV_ACC(0) / 4], b = v[NRV_ACC(1) / 4], d = v[NRV_ACC(2) / 4], e = v[NRV_ACC(3) / 4];
            if (c) { *reg = pos; v[NRV_CTRL / 4] = ctrl; }
            *p = (int32_t)a; p += ys; *p = (int32_t)b; p += ys; *p = (int32_t)d; p += ys; *p = (int32_t)e;
        } else {
            for (uint32_t i = 0; i < n; i++, p += ys) {
                uint32_t a = v[NRV_ACC(0) / 4 + i];
                *p = (int32_t)(r->add ? (uint32_t)*p + a : a);
            }
            if (c) { *reg = pos; v[NRV_CTRL / 4] = ctrl; }
        }
        if (!c)
            return 0;
    }
}
#endif

#if defined(__riscv) && !defined(NRV_TARGET_LITEX)
const nrv_hal_t nrv_builtin_hal = { vmm_probe, vmm_open, vmm_run, hw_dma, 0, hw_cycles };
#elif defined(__riscv) && defined(NRV_TARGET_LITEX)
#if defined(NRV_HAS_CFU)
static int32_t hw_cfu_dot(const uint32_t *w, const uint32_t *x, uint32_t n)
{
    uint32_t s = 0;
    (void)cfu_set_acc(0, 0);
    for (; n >= 4; n -= 4, w += 4, x += 4) {
        (void)cfu_mac4(x[0], w[0]); (void)cfu_mac4(x[1], w[1]);
        (void)cfu_mac4(x[2], w[2]); s = cfu_mac4(x[3], w[3]);
    }
    while (n--)
        s = cfu_mac4(*x++, *w++);
    return (int32_t)s;
}
#endif
static void lx_open(int u8)
{
#if defined(HAVE_VMM)
    vmm_open(u8);
#endif
#if defined(NRV_HAS_CFU)
    (void)cfu_set_xzp(u8 ? 0xFFFFFF80u : 0u);
#endif
    (void)u8;
}
static int lx_probe(nrv_hw_t *h)
{
#if defined(NRV_HAS_CFU)
    h->has_cfu = cfu_id() == 0x4E524346u;
#endif
#if defined(HAVE_VMM)
    return vmm_probe(h);
#else
    (void)h;
    return 0;
#endif
}
const nrv_hal_t nrv_builtin_hal = {
    lx_probe, lx_open,
#if defined(HAVE_VMM)
    vmm_run,
#else
    0,
#endif
    0,
#if defined(NRV_HAS_CFU)
    hw_cfu_dot,
#else
    0,
#endif
    hw_cycles
};
#else
/* ======================================================= PC / anything else */
const nrv_hal_t nrv_builtin_hal = { 0, 0, 0, 0, 0, 0 };
#endif

/* Cost tables in 1/16 cycle, measured on the RTL with sdk/examples/nrv_bench. */
#if defined(NRV_TARGET_LITEX)
const nrv_cost_t nrv_builtin_cost = {
    .cpu_mac = 165, .cpu_mac_slow = 190, .cpu_out = 640, .word = 160, .pack = 260, .seg = 500, .byte = 300, .strided = 120, .miss = 3,
    .trans = 380, .dma = 0, .dma_row = 0, .row = 600, .job = 900, .out = 250, .sum = 400, .load = 1200, .general = 350, .call = 2500, .slab = 1000, .plan = 6000,
    .cfu_op = 125, .cfu_row = 1500 };
#else
const nrv_cost_t nrv_builtin_cost = {
    .cpu_mac = 185, .cpu_mac_slow = 200, .cpu_out = 320, .word = 240, .pack = 400, .seg = 800, .byte = 420, .strided = 120, .miss = 32, .trans = 620, .dma = 92, .dma_row = 2600,
    .row = 1000, .job = 1000, .out = 320, .sum = 1000, .load = 1600, .general = 900, .call = 4500, .slab = 1500, .plan = 9000, .cfu_op = 0, .cfu_row = 0 };
#endif
