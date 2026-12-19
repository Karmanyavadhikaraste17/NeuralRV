/**
 * npu_matvec_selftest - runs INT8 matrix-vector products on the 4x4 systolic NPU
 * and compares every result with the bit-exact CPU reference, then checks the
 * AXI DMA engine with a 300-word memcpy (two bursts).
 *
 * Prints PASS/FAIL per test, the cycle counts for NPU and CPU paths, and exits
 * with the number of failing tests (0 = all good).
 */
#include <stdio.h>
#include <string.h>
#include <neuralrv.h>

#define M 8
#define K 12

static int8_t  g_W[M * K];
static int8_t  g_x[K];
static int32_t g_bias[M];

static uint32_t g_dma_src[300];
static uint32_t g_dma_dst[300];   /* never read by the CPU before the DMA writes it */

static uint32_t lcg(void)
{
    static uint32_t s = 12345u;
    s = s * 1664525u + 1013904223u;
    return s >> 8;
}

static int check(const char *name, const int32_t *npu, const int32_t *ref, int n)
{
    int bad = memcmp(npu, ref, (size_t)n * sizeof(int32_t)) != 0;
    printf("%-22s %s\n", name, bad ? "FAIL" : "PASS");
    if (bad) {
        for (int i = 0; i < n; i++)
            printf("   y[%d] npu=%ld ref=%ld%s\n", i, (long)npu[i], (long)ref[i],
                   npu[i] == ref[i] ? "" : "  <--");
    }
    return bad;
}

int main(void)
{
    int fails = 0;
    int32_t y_npu[M], y_ref[M];
    nrv_npu_init();
    printf("NPU self-test: 4x4 INT8 systolic array vs CPU reference\n");

    /* 1) identity tile: y must equal x */
    static const int8_t I4[4][4] = {{1, 0, 0, 0}, {0, 1, 0, 0}, {0, 0, 1, 0}, {0, 0, 0, 1}};
    static const int8_t xi[4] = {5, -7, 11, 13};
    int32_t yi[4] = {0, 0, 0, 0}, ri[4];
    nrv_npu_status_t st = nrv_npu_tile4(I4, xi, NULL, yi);
    nrv_npu_matvec_ref(&I4[0][0], xi, NULL, ri, 4, 4);
    if (st != NRV_NPU_OK)
        printf("tile4 status %d\n", (int)st);
    fails += check("identity 4x4", yi, ri, 4);

    /* 2) random 8x12 with bias (tiled 2x3 NPU jobs) */
    for (int i = 0; i < M * K; i++)
        g_W[i] = (int8_t)((int)(lcg() % 255u) - 127);
    for (int i = 0; i < K; i++)
        g_x[i] = (int8_t)((int)(lcg() % 255u) - 127);
    for (int i = 0; i < M; i++)
        g_bias[i] = (int32_t)(lcg() % 2001u) - 1000;

    uint32_t t0 = nrv_timer_now32();
    st = nrv_npu_matvec(g_W, g_x, g_bias, y_npu, M, K);
    uint32_t t_npu = nrv_timer_now32() - t0;
    t0 = nrv_timer_now32();
    nrv_npu_matvec_ref(g_W, g_x, g_bias, y_ref, M, K);
    uint32_t t_cpu = nrv_timer_now32() - t0;
    if (st != NRV_NPU_OK)
        printf("matvec status %d\n", (int)st);
    fails += check("random 8x12 + bias", y_npu, y_ref, M);

    printf("cycles: npu path %lu, cpu path %lu, npu active %lu, npu load %lu\n",
           (unsigned long)t_npu, (unsigned long)t_cpu,
           (unsigned long)nrv_npu_perf_active(), (unsigned long)nrv_npu_perf_load());
    /* 3) DMA memcpy */
    for (int i = 0; i < 300; i++)
        g_dma_src[i] = 0xA5000000u + (uint32_t)i * 2654435761u;
    t0 = nrv_timer_now32();
    int rc = nrv_dma_copy(g_dma_dst, g_dma_src, 300);
    uint32_t t_dma = nrv_timer_now32() - t0;
    int dma_bad = rc != 0 || memcmp(g_dma_dst, g_dma_src, sizeof(g_dma_src)) != 0;
    printf("%-22s %s (%lu cycles for 1200 bytes)\n", "DMA memcpy 300 words", dma_bad ? "FAIL" : "PASS",
           (unsigned long)t_dma);
    fails += dma_bad;

    printf("NPU/DMA self-test %s (%d failing)\n", fails ? "FAILED" : "PASSED", fails);
    return fails;
}
