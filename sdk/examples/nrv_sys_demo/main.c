/**
 * nrv_sys_demo - Pure-C multi-workload systolic demonstration (ZERO RTL knowledge).
 *
 * Notice what is NOT included anywhere in this file: no registers, no NPU/VMM
 * MMIO headers, no tile-layout packing math, and no #ifdefs per accelerator.
 * One binary runs identically on CPU-only, Legacy 4x4 NPU, NPU v2.1 VMM, and
 * LiteX VexRiscv (CFU + Bus VMM), automatically adapting shape, tiling, and coupling.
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

/* ---- Shared static buffers sized safely for 32 KB DMEM ---- */
static int8_t  g_big_w[12 * 300];
static int8_t  g_big_x[300];
static int32_t g_big_b[12];
static int32_t g_big_y[12];
static int32_t g_big_ref[12];

static int8_t  g_gemm_a[11 * 27];
static int8_t  g_gemm_b[27 * 9];
static int32_t g_gemm_bias[11];
static int32_t g_gemm_c[11 * 9];
static int32_t g_gemm_ref[11 * 9];

static int8_t  g_fir_x[48];
static int8_t  g_fir_taps[4 * 19];
static int32_t g_fir_bias[4];
static int32_t g_fir_y32[4 * 48];
static int8_t  g_fir_y8[4 * 48];

static int8_t  g_img[10 * 10 * 2];
static int8_t  g_k2d[4 * 3 * 3 * 2];
static int32_t g_out2d[10 * 10 * 4];
static int32_t g_ref2d[10 * 10 * 4];

static int check_i32(const char *tag, const int32_t *got, const int32_t *ref, int n)
{
    for (int i = 0; i < n; i++) {
        if (got[i] != ref[i]) {
            printf("FAIL %-22s idx=%d got=%ld ref=%ld\n", tag, i, (long)got[i], (long)ref[i]);
            return 1;
        }
    }
    return 0;
}

static int32_t ref_clamp8(int32_t acc, int rshift)
{
    int64_t v = acc;
    if (rshift > 0) {
        v += ((int64_t)1 << (rshift - 1));
        v = (v >= 0) ? (int64_t)((uint64_t)v >> rshift) : (int64_t)(~((~(uint64_t)v) >> rshift));
    }
    if (v < -128) v = -128;
    if (v > 127)  v = 127;
    return (int32_t)v;
}

int main(void)
{
    int fails = 0;
    nrv_sys_caps_t caps;
    nrv_sys_init(&caps);

    printf("nrv_sys_demo: hw=%s vmm=%d cfu=%d leg=%d dma=%d wmem=%u xmem=%u pd=%u\n",
           nrv_sys_hw_name(caps.primary_hw), (int)caps.has_vmm, (int)caps.has_cfu,
           (int)caps.has_legacy_npu, (int)caps.has_dma,
           (unsigned)caps.vmm_wmem_words, (unsigned)caps.vmm_xmem_words, (unsigned)caps.vmm_pd);

    /* 1. Tiny vector bypass check (2x16 once -> AUTO keeps tiny vectors on CPU) */
    {
        nrv_dispatch_t tiny = nrv_sys_choose(2, 16, NRV_REUSE_ONCE, 0);
        printf("policy 2x16x1 -> %s\n", nrv_sys_dispatch_name(tiny));
        if (tiny != NRV_DISPATCH_CPU) {
            printf("FAIL policy 2x16 expected CPU\n");
            fails++;
        }
    }

    /* 2. Oversized + ragged matvec (12x300 exceeds 1 KB WMEM/XMEM on NPU v2.1 -> auto M+K tiling) */
    for (int i = 0; i < 12 * 300; i++) g_big_w[i] = rnd8(-50, 50);
    for (int i = 0; i < 300; i++)      g_big_x[i] = rnd8(-60, 60);
    for (int i = 0; i < 12; i++)       g_big_b[i] = (int32_t)rnd8(-100, 100);

    nrv_sys_set_dispatch(NRV_DISPATCH_CPU);
    uint32_t t0 = rd_cycle();
    nrv_matvec_i8(g_big_w, g_big_x, g_big_b, g_big_ref, 12, 300, NRV_REUSE_ONCE);
    uint32_t cyc_cpu = rd_cycle() - t0;

    nrv_sys_set_dispatch(NRV_DISPATCH_AUTO);
    t0 = rd_cycle();
    nrv_matvec_i8(g_big_w, g_big_x, g_big_b, g_big_y, 12, 300, NRV_REUSE_ONCE);
    uint32_t cyc_auto = rd_cycle() - t0;
    fails += check_i32("matvec_12x300", g_big_y, g_big_ref, 12);
    printf("matvec_12x300: auto_cyc=%lu cpu_cyc=%lu (choice=%s)\n",
           (unsigned long)cyc_auto, (unsigned long)cyc_cpu,
           nrv_sys_dispatch_name(nrv_sys_choose(12, 300, NRV_REUSE_ONCE, 0)));

    /* 3. General Batched GEMM (11x27 * 27x9) with automatic WMEM residency across N=9 columns */
    for (int i = 0; i < 11 * 27; i++) g_gemm_a[i] = rnd8(-40, 40);
    for (int i = 0; i < 27 * 9; i++)  g_gemm_b[i] = rnd8(-40, 40);
    for (int i = 0; i < 11; i++)      g_gemm_bias[i] = (int32_t)rnd8(-50, 50);

    for (int m = 0; m < 11; m++) {
        for (int n = 0; n < 9; n++) {
            int32_t s = g_gemm_bias[m];
            for (int k = 0; k < 27; k++)
                s += (int32_t)g_gemm_a[m * 27 + k] * (int32_t)g_gemm_b[k * 9 + n];
            g_gemm_ref[m * 9 + n] = s;
        }
    }
    nrv_sys_reset_stats();
    nrv_gemm_i8(11, 9, 27, g_gemm_a, 27, g_gemm_b, 9, g_gemm_bias, g_gemm_c, 9);
    fails += check_i32("gemm_11x9x27", g_gemm_c, g_gemm_ref, 11 * 9);

    /* 4. Multi-channel Causal DSP FIR (4 filters x 19 taps x 48 samples) + 1D correlation */
    for (int i = 0; i < 48; i++)     g_fir_x[i] = rnd8(-32, 32);
    for (int i = 0; i < 4 * 19; i++) g_fir_taps[i] = rnd8(-20, 20);
    for (int c = 0; c < 4; c++)      g_fir_bias[c] = (c - 2) * 10;

    nrv_fir_i32(g_fir_x, 48, g_fir_taps, 4, 19, g_fir_bias, g_fir_y32);
    nrv_fir_i8(g_fir_x, 48, g_fir_taps, 4, 19, g_fir_bias, g_fir_y8, 6);
    for (int c = 0; c < 4; c++) {
        for (int t = 0; t < 48; t++) {
            int32_t ref = g_fir_bias[c];
            for (int k = 0; k < 19 && k <= t; k++)
                ref += (int32_t)g_fir_taps[c * 19 + k] * (int32_t)g_fir_x[t - k];
            int idx = c * 48 + t;
            if (g_fir_y32[idx] != ref || g_fir_y8[idx] != (int8_t)ref_clamp8(ref, 6)) {
                printf("FAIL fir ch=%d t=%d\n", c, t);
                fails++;
                c = 4;
                break;
            }
        }
    }

    int32_t corr_out[4 * (48 - 19 + 1)];
    nrv_corr1d_i32(g_fir_x, 48, g_fir_taps, 4, 19, corr_out);
    int out_len = 48 - 19 + 1;
    for (int m = 0; m < 4; m++) {
        for (int s = 0; s < out_len; s++) {
            int32_t ref = 0;
            for (int k = 0; k < 19; k++)
                ref += (int32_t)g_fir_taps[m * 19 + k] * (int32_t)g_fir_x[s + k];
            if (corr_out[m * out_len + s] != ref) {
                printf("FAIL corr1d m=%d s=%d\n", m, s);
                fails++;
                m = 4;
                break;
            }
        }
    }

    /* 5. General 2D Spatial Image Convolution (10x10x2 -> 3x3 -> 10x10x4) */
    for (int i = 0; i < 10 * 10 * 2; i++)    g_img[i] = rnd8(-50, 50);
    for (int i = 0; i < 4 * 3 * 3 * 2; i++)  g_k2d[i] = rnd8(-8, 8);
    nrv_conv2d_spec_t sp = {10, 10, 2, 4, 3, 3, 1, 1, 1, 1};
    nrv_conv2d_raw_i32(g_img, &sp, g_k2d, g_fir_bias, g_out2d);
    for (int oy = 0; oy < 10; oy++) {
        for (int ox = 0; ox < 10; ox++) {
            for (int oc = 0; oc < 4; oc++) {
                int32_t s = g_fir_bias[oc];
                for (int ky = 0; ky < 3; ky++) {
                    int iy = oy - 1 + ky;
                    for (int kx = 0; kx < 3; kx++) {
                        int ix = ox - 1 + kx;
                        if (iy >= 0 && iy < 10 && ix >= 0 && ix < 10) {
                            for (int ic = 0; ic < 2; ic++) {
                                int8_t xv = g_img[(iy * 10 + ix) * 2 + ic];
                                int8_t wv = g_k2d[((oc * 3 + ky) * 3 + kx) * 2 + ic];
                                s += (int32_t)xv * (int32_t)wv;
                            }
                        }
                    }
                }
                g_ref2d[(oy * 10 + ox) * 4 + oc] = s;
            }
        }
    }
    fails += check_i32("conv2d_10x10x4", g_out2d, g_ref2d, 10 * 10 * 4);

    /* 6. Seamless nrv_nn bridge check (nrv_fc_s8 + packed bit-plane hook) */
    {
        static const int32_t m0[8] = {
            0x40000000, 0x40000000, 0x40000000, 0x40000000,
            0x40000000, 0x40000000, 0x40000000, 0x40000000
        };
        static const int8_t sh[8] = {-4, -4, -4, -4, -4, -4, -4, -4};
        static int8_t nn_w[8 * 16];
        static int8_t nn_x[16];
        static int32_t nn_b[8];
        static int8_t nn_y[8], nn_ref[8];
        for (int i = 0; i < 8 * 16; i++) nn_w[i] = rnd8(-60, 60);
        for (int i = 0; i < 16; i++)     nn_x[i] = rnd8(-60, 60);
        for (int i = 0; i < 8; i++)      nn_b[i] = i * 5;
        nrv_qp_t qp = {
            .in_zp = 0, .out_zp = 0, .act_min = -128, .act_max = 127,
            .M0 = m0, .shift = sh
        };
        nrv_sys_set_dispatch(NRV_DISPATCH_CPU);
        nrv_fc_s8(nn_x, 16, nn_w, 8, nn_b, 8, &qp, nn_ref);
        nrv_sys_set_dispatch(NRV_DISPATCH_AUTO);
        nrv_fc_s8(nn_x, 16, nn_w, 8, nn_b, 8, &qp, nn_y);
        if (memcmp(nn_y, nn_ref, 8) != 0) {
            printf("FAIL nrv_nn bridge fc_s8\n");
            fails++;
        }
    }

    const nrv_sys_caps_t *st = nrv_sys_caps();
    printf("stats: vmm=%lu cfu=%lu legacy=%lu cpu=%lu hits=%lu misses=%lu uploads=%lu\n",
           (unsigned long)st->vmm_calls, (unsigned long)st->cfu_calls,
           (unsigned long)st->legacy_calls, (unsigned long)st->cpu_calls,
           (unsigned long)st->cache_hits, (unsigned long)st->cache_misses,
           (unsigned long)st->vmm_uploads);
    printf("NRV_SYS DEMO %s (%d failing)\n", fails ? "FAILED" : "PASSED", fails);
    return fails;
}
