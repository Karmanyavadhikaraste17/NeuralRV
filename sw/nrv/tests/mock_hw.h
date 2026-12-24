/* Bounds-checked software model of the NPU v2 array (any N = 4/8/16, any memory size), the DMA
 * and the CFU, following rtl/npu_v2/nrv_vmm_axil.v. Any access outside the local memories, a
 * read of memory that was never written, or a write while the model forbids it aborts the test. */
#ifndef MOCK_HW_H
#define MOCK_HW_H
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "../nrv_core.h"

static struct {
    uint32_t n, wb, xb;
    int array, cfu, fail_after;         /* fail_after: run number that times out (0 = never) */
    uint8_t *w, *x;                     /* exactly sized heap blocks: AddressSanitizer guards the edges */
    int32_t acc[32];
    int xzp;
    unsigned long runs, jobs, dma_rows, opens;
    uint32_t cyc;
} hw;

static void die(const char *m, uint32_t a) { fprintf(stderr, "HARDWARE RULE BROKEN: %s (%u)\n", m, a); abort(); }
static int m_probe(nrv_hw_t *h)
{
    h->has_array = (uint8_t)hw.array; h->has_cfu = (uint8_t)hw.cfu;
    h->n = (uint8_t)hw.n; h->w_bytes = hw.wb; h->x_bytes = hw.xb;
    h->w = (volatile uint32_t *)(void *)hw.w; h->x = (volatile uint32_t *)(void *)hw.x;
    return 0;
}
static void m_open(int u8) { hw.xzp = u8 ? -128 : 0; hw.opens++; }
static int m_dma(volatile uint32_t *d, uint32_t step, const uint32_t *s, uint32_t run, uint32_t n)
{
    if ((uintptr_t)s & 3) die("DMA source not word aligned", 0);
    if (!run || run > 255) die("DMA burst length", run);
    for (uint32_t i = 0; i < n; i++, d += step)
        for (uint32_t k = 0; k < run; k++) d[k] = *s++;
    hw.dma_rows += n; hw.cyc += 200 + 5 * n * run;
    return 0;
}
static int m_run(const nrv_run_t *r)
{
    uint32_t N = hw.n;
    hw.runs++;
    if (hw.fail_after && hw.runs >= (unsigned long)hw.fail_after) return -1;
    if (r->xstep && r->wstep && r->count > 1) die("two steps at once", r->wstep);
    if (!r->kt || !r->count || !r->reps || (r->w + (r->count - 1) * r->wstep + r->kt * N) * N > hw.wb) die("job reads past weight memory", r->w);
    if ((r->x + (r->reps - 1) * r->xrep + (r->count - 1) * r->xstep + r->kt) * N > hw.xb) die("job reads past data memory", r->x);
    if (!r->rows || r->rows >> N) die("row mask", r->rows);
    if (r->n_out > (r->w4 ? 2 * N : N)) die("results", r->n_out);
    for (uint32_t rep = 0; rep < r->reps; rep++) for (uint32_t c = 0; c < r->count; c++) {
        uint32_t x0 = r->x + rep * r->xrep + c * r->xstep, w0 = r->w + c * r->wstep;
        if (r->clear) memset(hw.acc, 0, sizeof hw.acc);
        for (uint32_t k = 0; k < r->kt; k++)
            for (uint32_t row = 0; row < N; row++) {
                if (!(r->rows >> row & 1)) continue;
                for (uint32_t b = 0; b < N; b++) {
                    int32_t x = (int8_t)hw.x[(x0 + k) * N + b] - hw.xzp;
                    uint8_t w = hw.w[(w0 + k * N + row) * N + b];
                    if (r->w4) {
                        hw.acc[2 * row] = (int32_t)((uint32_t)hw.acc[2 * row] + (uint32_t)(((int8_t)(uint8_t)(w << 4) >> 4) * x));
                        hw.acc[2 * row + 1] = (int32_t)((uint32_t)hw.acc[2 * row + 1] + (uint32_t)(((int8_t)w >> 4) * x));
                    } else
                        hw.acc[row] = (int32_t)((uint32_t)hw.acc[row] + (uint32_t)((int8_t)w * x));
                }
            }
        for (uint32_t i = 0; i < r->n_out; i++) {
            nrv_y32_t *y = r->y + (int32_t)rep * r->yrep + (int32_t)c * r->gy + (int32_t)i * r->ys;
            *y = (int32_t)((r->add ? (uint32_t)*y : 0u) + (uint32_t)hw.acc[i]);
        }
        hw.jobs++; hw.cyc += 7 * r->kt + 100;
    }
    return 0;
}
static int32_t m_cfu(const uint32_t *w, const uint32_t *x, uint32_t n)
{
    uint32_t s = 0;
    for (uint32_t i = 0; i < n; i++)
        for (int b = 0; b < 4; b++)
            s += (uint32_t)((int32_t)(int8_t)(w[i] >> (8 * b)) * ((int32_t)(int8_t)(x[i] >> (8 * b)) - hw.xzp));
    return (int32_t)s;
}
static uint32_t m_cyc(void) { return hw.cyc += 3; }

static void mock_setup(uint32_t n, uint32_t wb, uint32_t xb, int array, int cfu, int dma)
{
    static nrv_hal_t hal = { m_probe, m_open, m_run, m_dma, m_cfu, m_cyc };
    free(hw.w); free(hw.x);
    memset(&hw, 0, sizeof hw);
    hw.n = n; hw.wb = wb; hw.xb = xb; hw.array = array; hw.cfu = cfu;
    hw.w = (uint8_t *)malloc(wb + !wb); hw.x = (uint8_t *)malloc(xb + !xb);
    for (uint32_t i = 0; i < wb; i++) hw.w[i] = (uint8_t)(i * 37 + 11);   /* garbage: a forgotten upload must show */
    for (uint32_t i = 0; i < xb; i++) hw.x[i] = (uint8_t)(i * 91 + 5);
    hal.dma = dma ? m_dma : 0;
    nrv_set_hal(&hal);
}
#endif
