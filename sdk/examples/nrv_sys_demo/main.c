/**
 * nrv_sys_demo - Zero-RTL pure-C systolic demo across workloads and contracts G1-G6.
 *
 * No RTL headers, no MMIO maps, no manual tile packing, no hardware #ifdefs.
 */
#include <stdio.h>
#include <stdint.h>
#include <string.h>
#include "nrv_sys.h"
#include "nrv_nn.h"

static uint32_t lcg = 0xCAFEBABEu;
static int8_t rnd8(int lo, int hi)
{
    lcg = lcg * 1664525u + 1013904223u;
    return (int8_t)(lo + (int)((lcg >> 16) % (uint32_t)(hi - lo + 1)));
}

static uint32_t rd_cycle(void)
{
#ifdef __riscv
    uint32_t c;
    __asm__ volatile("csrr %0, mcycle" : "=r"(c));
    return c;
#else
    return 0u;
#endif
}

/* Shared buffers sized safely inside 32 KB DMEM */
static int8_t  g_big_w[12 * 300];
static int8_t  g_big_x[300];
static int32_t g_big_y[12];
static int32_t g_big_ref[12];

static int8_t  g_gemm_a[11 * 27];
static int8_t  g_gemm_b[27 * 9];
static int32_t g_gemm_c[11 * 9];
static int32_t g_gemm_ref[11 * 9];

static int8_t  g_sig[96];
static int8_t  g_taps[3 * 9 * 2];
static int32_t g_corr_y[3 * 45];
static int32_t g_fir_y[3 * 45];

static int8_t  g_img[10 * 10 * 2];
static int8_t  g_k2d[4 * 3 * 3 * 2];
static int32_t g_out2d[10 * 10 * 4];
static int32_t g_ref2d[10 * 10 * 4];

static int check_i32(const char *tag, const int32_t *got, const int32_t *ref, int n)
{
    for (int i = 0; i < n; i++) {
        if (got[i] != ref[i]) {
            printf("FAIL %-20s idx=%d got=%ld ref=%ld\n", tag, i, (long)got[i], (long)ref[i]);
            return 1;
        }
    }
    return 0;
}

int main(void)
{
    int fails = 0;
    nrv_cfg_t cfg = { NULL, 0u, NRV_F_CALIBRATE | NRV_F_TRACE, rd_cycle };
    if (nrv_sys_init(&cfg) != NRV_OK) {
        printf("FAIL nrv_sys_init\n");
        return 1;
    }

    const nrv_caps_t *caps = nrv_sys_caps();
    printf("nrv_sys_demo: hw=%s vmm=%d cfu=%d leg=%d dma=%d bp=%d wmem=%u xmem=%u pd=%u\n",
           caps->has_vmm ? (caps->has_bp ? "NPU_V2_1" : "NPU_V2")
                         : (caps->has_cfu ? "CFU" : (caps->has_legacy_npu ? "LEGACY_NPU" : "CPU")),
           (int)caps->has_vmm, (int)caps->has_cfu, (int)caps->has_legacy_npu,
           (int)caps->has_dma, (int)caps->has_bp,
           (unsigned)caps->vmm_wmem_words, (unsigned)caps->vmm_xmem_words, (unsigned)caps->bp_pd);

    /* 1. Tiny matrix (2x16 once): planner routes to CPU on bus-only VMM (avoids overhead) */
    {
        int8_t W2[2 * 16], X2[16];
        int32_t Y2[2];
        for (int i = 0; i < 32; i++) W2[i] = rnd8(-50, 50);
        for (int i = 0; i < 16; i++) X2[i] = rnd8(-50, 50);
        nrv_plan_t p_tiny;
        nrv_plan_info_t info;
        nrv_gemm_desc_t dt = { W2, 2, 16, 16, 1, NRV_W_MUTABLE, NRV_PREC_EXACT, NRV_BE_AUTO };
        nrv_gemm_plan(&p_tiny, &dt);
        nrv_plan_info(&p_tiny, &info);
        printf("policy 2x16x1 -> %s\n", nrv_sys_backend_name(info.backend));
        if (!caps->has_cfu && info.backend != NRV_BE_CPU) {
            printf("FAIL policy 2x16 expected CPU when bus-only\n");
            fails++;
        }
        nrv_gemm_run(&p_tiny, X2, 16, 1, Y2, 2);
        nrv_plan_release(&p_tiny);
    }

    /* 2. Oversized + ragged matvec (12x300 exceeds 1 KB WMEM/XMEM -> equalized K-slabs) */
    for (int i = 0; i < 12 * 300; i++) g_big_w[i] = rnd8(-60, 60);
    for (int i = 0; i < 300; i++)      g_big_x[i] = rnd8(-60, 60);

    {
        nrv_plan_t p_cpu, p_auto;
        nrv_plan_info_t ia;
        nrv_gemm_desc_t dc = { g_big_w, 12, 300, 300, 1, NRV_W_MUTABLE, NRV_PREC_EXACT, NRV_BE_CPU };
        nrv_gemm_desc_t da = { g_big_w, 12, 300, 300, 1, NRV_W_CONST,   NRV_PREC_ALLOW_BP, NRV_BE_AUTO };
        nrv_gemm_plan(&p_cpu, &dc);
        if (nrv_gemm_plan(&p_auto, &da) == NRV_E_NOMEM) {
            da.wflags = NRV_W_MUTABLE;
            nrv_gemm_plan(&p_auto, &da);
        }
        nrv_plan_info(&p_auto, &ia);

        uint32_t t0 = rd_cycle();
        nrv_gemm_run(&p_cpu, g_big_x, 300, 1, g_big_ref, 12);
        uint32_t cyc_cpu = rd_cycle() - t0;

        t0 = rd_cycle();
        nrv_gemm_run(&p_auto, g_big_x, 300, 1, g_big_y, 12);
        uint32_t cyc_auto = rd_cycle() - t0;

        fails += check_i32("matvec_12x300", g_big_y, g_big_ref, 12);
        printf("matvec_12x300: be=%s slabs=%u cb=%u w_stat=%u bp=%u auto_cyc=%lu cpu_cyc=%lu\n",
               nrv_sys_backend_name(ia.backend), (unsigned)ia.k_slabs, (unsigned)ia.cols_per_chunk,
               (unsigned)ia.loop_order_w_stat, (unsigned)ia.bp_exact,
               (unsigned long)cyc_auto, (unsigned long)cyc_cpu);
        nrv_plan_release(&p_auto);
        nrv_plan_release(&p_cpu);
    }

    /* 3. Textbook GEMM C = A * B (11x27 * 27x9) with multi-column XMEM packing */
    for (int i = 0; i < 11 * 27; i++) g_gemm_a[i] = rnd8(-40, 40);
    for (int i = 0; i < 27 * 9; i++)  g_gemm_b[i] = rnd8(-40, 40);
    for (int m = 0; m < 11; m++) {
        for (int n = 0; n < 9; n++) {
            int32_t s = 0;
            for (int k = 0; k < 27; k++)
                s += (int32_t)g_gemm_a[m * 27 + k] * (int32_t)g_gemm_b[k * 9 + n];
            g_gemm_ref[m * 9 + n] = s;
        }
    }
    nrv_gemm_i8(g_gemm_a, g_gemm_b, g_gemm_c, 11, 9, 27, 27, 9, 9);
    fails += check_i32("gemm_11x9x27", g_gemm_c, g_gemm_ref, 11 * 9);

    /* 4. Banded-Toeplitz 1D Cross-Correlation & FIR (F=3 filters, T=9, C=2, L=48, stride=2) */
    for (int i = 0; i < 48 * 2; i++)    g_sig[i] = rnd8(-30, 30);
    for (int i = 0; i < 3 * 9 * 2; i++) g_taps[i] = rnd8(-20, 20);
    int32_t lout = (48 - 9) / 2 + 1; /* 20 */
    nrv_corr1d_i8(g_taps, 3, 9, 2, g_sig, 48, 2, g_corr_y, 45);
    nrv_fir_i8(g_taps, 3, 9, 2, g_sig, 48, 2, g_fir_y, 45);
    for (int f = 0; f < 3; f++) {
        for (int n = 0; n < lout; n++) {
            int32_t rc = 0, rf = 0;
            for (int t = 0; t < 9; t++) {
                for (int c = 0; c < 2; c++) {
                    int8_t xv = g_sig[(n * 2 + t) * 2 + c];
                    rc += (int32_t)g_taps[(f * 9 + t) * 2 + c] * (int32_t)xv;
                    rf += (int32_t)g_taps[(f * 9 + (8 - t)) * 2 + c] * (int32_t)xv;
                }
            }
            if (g_corr_y[f * 45 + n] != rc || g_fir_y[f * 45 + n] != rf) {
                printf("FAIL toeplitz f=%d n=%d\n", f, n);
                fails++;
                f = 3;
                break;
            }
        }
    }

    /* 5. General NHWC 2D Convolution with pad_val != 0 */
    for (int i = 0; i < 10 * 10 * 2; i++)    g_img[i] = rnd8(-50, 50);
    for (int i = 0; i < 4 * 3 * 3 * 2; i++)  g_k2d[i] = rnd8(-8, 8);
    nrv_conv2d_geo_t geo = { 10, 10, 2, 4, 3, 3, 1, 1, 1, 1, 1, 1, -3 };
    nrv_conv2d_raw_i8(&geo, g_img, g_k2d, g_out2d);
    for (int oy = 0; oy < 10; oy++) {
        for (int ox = 0; ox < 10; ox++) {
            for (int oc = 0; oc < 4; oc++) {
                int32_t s = 0;
                for (int ky = 0; ky < 3; ky++) {
                    int iy = oy - 1 + ky;
                    for (int kx = 0; kx < 3; kx++) {
                        int ix = ox - 1 + kx;
                        for (int ic = 0; ic < 2; ic++) {
                            int8_t xv = (iy >= 0 && iy < 10 && ix >= 0 && ix < 10)
                                ? g_img[(iy * 10 + ix) * 2 + ic] : -3;
                            int8_t wv = g_k2d[((oc * 3 + ky) * 3 + kx) * 2 + ic];
                            s += (int32_t)xv * (int32_t)wv;
                        }
                    }
                }
                g_ref2d[(oy * 10 + ox) * 4 + oc] = s;
            }
        }
    }
    fails += check_i32("conv2d_10x10x4", g_out2d, g_ref2d, 10 * 10 * 4);

    /* 6. nrv_nn bridge check */
    {
        static const int32_t m0[8] = {
            0x40000000, 0x40000000, 0x40000000, 0x40000000,
            0x40000000, 0x40000000, 0x40000000, 0x40000000
        };
        static const int8_t sh[8] = { -4, -4, -4, -4, -4, -4, -4, -4 };
        static int8_t nn_w[8 * 16], nn_x[16], nn_y[8], nn_ref[8];
        static int32_t nn_b[8];
        for (int i = 0; i < 8 * 16; i++) nn_w[i] = rnd8(-60, 60);
        for (int i = 0; i < 16; i++)     nn_x[i] = rnd8(-60, 60);
        for (int i = 0; i < 8; i++)      nn_b[i] = i * 5;
        nrv_qp_t qp = { .in_zp = 0, .out_zp = 0, .act_min = -128, .act_max = 127, .M0 = m0, .shift = sh };

        nrv_fc_s8(nn_x, 16, nn_w, 8, nn_b, 8, &qp, nn_y);
        nrv_stats_t total_stats = *nrv_sys_stats();

        nrv_cfg_t cpu_cfg = { NULL, 0u, NRV_F_CPU_ONLY, NULL };
        nrv_sys_init(&cpu_cfg);
        nrv_fc_s8(nn_x, 16, nn_w, 8, nn_b, 8, &qp, nn_ref);
        if (memcmp(nn_y, nn_ref, 8) != 0) {
            printf("FAIL nrv_nn bridge fc_s8\n");
            fails++;
        }

        printf("stats: runs=[cpu:%lu tight:%lu loose:%lu] w=%lu x=%lu jobs=%lu acc_r=%lu fallbacks=%lu\n",
               (unsigned long)total_stats.runs[NRV_BE_CPU],
               (unsigned long)total_stats.runs[NRV_BE_TIGHT],
               (unsigned long)total_stats.runs[NRV_BE_LOOSE],
               (unsigned long)total_stats.w_words,
               (unsigned long)total_stats.x_words,
               (unsigned long)total_stats.jobs,
               (unsigned long)total_stats.acc_reads,
               (unsigned long)total_stats.cpu_fallbacks);
    }
    printf("NRV_SYS DEMO %s (%d failing)\n", fails ? "FAILED" : "PASSED", fails);
    return fails;
}
