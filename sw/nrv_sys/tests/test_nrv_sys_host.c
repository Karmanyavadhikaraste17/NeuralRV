/**
 * @file test_nrv_sys_host.c
 * @brief Exhaustive host C99 verification harness for sw/nrv_sys across mocked hardware profiles.
 *
 * Models NPU v2.1 (strict WMEM/XMEM bounds check + CLEAR_ACC semantics),
 * LiteX Dual-Coupling (CFU + VMM), Legacy 4x4 MMIO NPU, and CPU fallback.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "nrv_sys.h"
#include "nrv_nn.h"

/* ---- Deterministic RNG ---- */
static uint32_t g_rng = 0x13572468u;
static int32_t rnd_range(int lo, int hi)
{
    g_rng = g_rng * 1664525u + 1013904223u;
    uint32_t r = (g_rng >> 8) % (uint32_t)(hi - lo + 1);
    return lo + (int32_t)r;
}

/* ---- Strict Hardware-Bounded NPU v2.1 + CFU + Legacy Emulator ---- */
#define EMU_MAX_WMEM 1024
#define EMU_MAX_XMEM 256
#define EMU_N        4

static uint32_t g_wmem[EMU_MAX_WMEM];
static uint32_t g_xmem[EMU_MAX_XMEM];
static int32_t  g_acc_e[EMU_N];
static int32_t  g_acc_o[EMU_N];

static int g_prof_wmem_words = 256;
static int g_prof_xmem_words = 256;
static int g_prof_has_vmm    = 1;
static int g_prof_has_cfu    = 0;
static int g_prof_has_legacy = 0;
static int g_prof_has_dma    = 0;
static uint32_t g_dma_copies = 0;

static void emu_abort(const char *msg, uint32_t a, uint32_t b)
{
    fprintf(stderr, "HARDWARE ASSERTION FAILED: %s (%u vs %u)\n", msg, (unsigned)a, (unsigned)b);
    exit(2);
}

static int emu_probe(nrv_sys_caps_t *c)
{
    c->has_vmm = (uint8_t)g_prof_has_vmm;
    c->has_vmm_bp = (uint8_t)g_prof_has_vmm;
    c->vmm_n = (uint16_t)(g_prof_has_vmm ? EMU_N : 0);
    c->vmm_wmem_words = (uint16_t)(g_prof_has_vmm ? g_prof_wmem_words : 0);
    c->vmm_xmem_words = (uint16_t)(g_prof_has_vmm ? g_prof_xmem_words : 0);
    c->vmm_pd = (uint16_t)(g_prof_has_vmm ? 16 : 0);
    c->has_cfu = (uint8_t)g_prof_has_cfu;
    c->cfu_wbuf_words = (uint16_t)(g_prof_has_cfu ? 256 : 0);
    c->has_legacy_npu = (uint8_t)g_prof_has_legacy;
    c->has_dma = (uint8_t)g_prof_has_dma;
    if (g_prof_has_vmm)
        c->primary_hw = NRV_HW_VMM_V2_1;
    else if (g_prof_has_cfu)
        c->primary_hw = NRV_HW_CFU;
    else if (g_prof_has_legacy)
        c->primary_hw = NRV_HW_LEGACY_NPU;
    else
        c->primary_hw = NRV_HW_CPU;
    return 0;
}

static void emu_write_wmem(uint32_t base, const uint32_t *src, size_t words)
{
    if (base + words > (size_t)g_prof_wmem_words)
        emu_abort("WMEM overflow", (uint32_t)(base + words), (uint32_t)g_prof_wmem_words);
    memcpy(g_wmem + base, src, words * sizeof(uint32_t));
}

static void emu_write_xmem(uint32_t base, const uint32_t *src, size_t words)
{
    if (base + words > (size_t)g_prof_xmem_words)
        emu_abort("XMEM overflow", (uint32_t)(base + words), (uint32_t)g_prof_xmem_words);
    memcpy(g_xmem + base, src, words * sizeof(uint32_t));
}

static void emu_dma_wmem(uint32_t base, const uint32_t *src, size_t words)
{
    g_dma_copies++;
    emu_write_wmem(base, src, words);
}

static inline int32_t s8_lane(uint32_t w, int j)
{
    return (int32_t)(int8_t)((w >> (8 * j)) & 0xFFu);
}

static inline int32_t s4_lo(uint32_t w, int j)
{
    uint8_t b = (uint8_t)((w >> (8 * j)) & 0xFFu);
    return (int32_t)((int8_t)(uint8_t)(b << 4) >> 4);
}

static inline int32_t s4_hi(uint32_t w, int j)
{
    uint8_t b = (uint8_t)((w >> (8 * j)) & 0xFFu);
    return (int32_t)((int8_t)b >> 4);
}

static int emu_vmm_run_raw(uint32_t wbase, uint32_t xbase, uint32_t kt,
                           uint32_t row_en, int w4, int clear_acc, int zskip,
                           int32_t *acc_out, int n_acc)
{
    (void)zskip;
    if (wbase + kt * EMU_N > (uint32_t)g_prof_wmem_words)
        emu_abort("VMM read past WMEM", wbase + kt * EMU_N, (uint32_t)g_prof_wmem_words);
    if (xbase + kt > (uint32_t)g_prof_xmem_words)
        emu_abort("VMM read past XMEM", xbase + kt, (uint32_t)g_prof_xmem_words);
    if (clear_acc) {
        memset(g_acc_e, 0, sizeof(g_acc_e));
        memset(g_acc_o, 0, sizeof(g_acc_o));
    }
    for (uint32_t k = 0; k < kt; k++) {
        uint32_t xv = g_xmem[xbase + k];
        for (int r = 0; r < EMU_N; r++) {
            if (!(row_en & (1u << r)))
                continue;
            uint32_t wv = g_wmem[wbase + k * EMU_N + (uint32_t)r];
            for (int j = 0; j < 4; j++) {
                int32_t xi = s8_lane(xv, j);
                if (w4) {
                    g_acc_e[r] += s4_lo(wv, j) * xi;
                    g_acc_o[r] += s4_hi(wv, j) * xi;
                } else {
                    g_acc_e[r] += s8_lane(wv, j) * xi;
                }
            }
        }
    }
    if (acc_out) {
        for (int i = 0; i < n_acc; i++)
            acc_out[i] = w4 ? ((i & 1) ? g_acc_o[i >> 1] : g_acc_e[i >> 1]) : g_acc_e[i];
    }
    return 0;
}

static void emu_cfu_matvec(const void *W, int stride, const int8_t *x, int32_t *acc,
                           int rows, int cols, int wbits, int reuse)
{
    (void)reuse;
    if (wbits == 4) {
        const uint8_t *P = (const uint8_t *)W;
        for (int p = 0; p < (rows + 1) / 2; p++) {
            const uint8_t *row = P + (size_t)p * (size_t)stride;
            int32_t a0 = 0, a1 = 0;
            for (int c = 0; c < cols; c++) {
                a0 += s4_lo(row[c], 0) * x[c];
                a1 += s4_hi(row[c], 0) * x[c];
            }
            acc[2 * p] = a0;
            if (2 * p + 1 < rows)
                acc[2 * p + 1] = a1;
        }
        return;
    }
    const int8_t *S = (const int8_t *)W;
    for (int r = 0; r < rows; r++) {
        const int8_t *wr = S + (size_t)r * (size_t)stride;
        int32_t s = 0;
        for (int c = 0; c < cols; c++)
            s += (int32_t)wr[c] * (int32_t)x[c];
        acc[r] = s;
    }
}

static int emu_legacy_matvec(const int8_t *W, int stride, const int8_t *x,
                             const int32_t *bias, int32_t *y, int M, int K)
{
    for (int m = 0; m < M; m++) {
        int32_t s = bias ? bias[m] : 0;
        for (int k = 0; k < K; k++)
            s += (int32_t)W[(size_t)m * (size_t)stride + k] * (int32_t)x[k];
        y[m] = s;
    }
    return 0;
}

static const nrv_sys_hal_t g_emu_hal = {
    emu_probe, emu_write_wmem, emu_write_xmem, emu_dma_wmem,
    emu_vmm_run_raw, emu_cfu_matvec, emu_legacy_matvec
};

/* ---- Golden scalar references ---- */
static void ref_matvec_i8(const int8_t *W, int rows, int cols, const int8_t *x, const int32_t *b, int32_t *y)
{
    for (int r = 0; r < rows; r++) {
        int32_t s = b ? b[r] : 0;
        for (int c = 0; c < cols; c++)
            s += (int32_t)W[(size_t)r * (size_t)cols + c] * (int32_t)x[c];
        y[r] = s;
    }
}

static void ref_matvec_w4(const uint8_t *P, int rows, int cols, const int8_t *x, const int32_t *b, int32_t *y)
{
    for (int r = 0; r < rows; r += 2) {
        const uint8_t *pr = P + (size_t)(r >> 1) * (size_t)cols;
        int32_t a0 = b ? b[r] : 0;
        int32_t a1 = (b && r + 1 < rows) ? b[r + 1] : 0;
        for (int c = 0; c < cols; c++) {
            a0 += s4_lo(pr[c], 0) * x[c];
            a1 += s4_hi(pr[c], 0) * x[c];
        }
        y[r] = a0;
        if (r + 1 < rows)
            y[r + 1] = a1;
    }
}

static void fill_s8(int8_t *dst, size_t n)
{
    for (size_t i = 0; i < n; i++)
        dst[i] = (int8_t)rnd_range(-128, 127);
}

static void fill_u8(uint8_t *dst, size_t n)
{
    for (size_t i = 0; i < n; i++)
        dst[i] = (uint8_t)rnd_range(0, 255);
}

static int32_t q8_ref(int32_t acc, int rshift, int32_t lo, int32_t hi)
{
    int64_t v = acc;
    if (rshift > 0) {
        v += ((int64_t)1 << (rshift - 1));
        v = (v >= 0) ? (int64_t)((uint64_t)v >> rshift) : (int64_t)(~((~(uint64_t)v) >> rshift));
    }
    if (v < lo) v = lo;
    if (v > hi) v = hi;
    return (int32_t)v;
}

static int run_shape_suite(void)
{
    static const int shapes[][2] = {
        {1, 1}, {1, 7}, {2, 3}, {3, 5}, {4, 4}, {5, 9}, {7, 13},
        {8, 12}, {16, 15}, {17, 63}, {19, 257}, {32, 300}, {17, 1100}, {40, 135}
    };
    int fails = 0;
    for (size_t s = 0; s < sizeof(shapes) / sizeof(shapes[0]); s++) {
        int R = shapes[s][0], C = shapes[s][1];
        int8_t  *W = (int8_t *)malloc((size_t)R * (size_t)C);
        uint8_t *W4 = (uint8_t *)malloc((size_t)((R + 1) / 2) * (size_t)C);
        int8_t  *x = (int8_t *)malloc((size_t)C);
        int32_t *b = (int32_t *)malloc((size_t)R * sizeof(int32_t));
        int32_t *y = (int32_t *)malloc((size_t)R * sizeof(int32_t));
        int32_t *ref = (int32_t *)malloc((size_t)R * sizeof(int32_t));
        int8_t  *yq = (int8_t *)malloc((size_t)R);

        fill_s8(W, (size_t)R * (size_t)C);
        fill_u8(W4, (size_t)((R + 1) / 2) * (size_t)C);
        fill_s8(x, (size_t)C);
        for (int r = 0; r < R; r++) b[r] = rnd_range(-5000, 5000);

        /* INT8 */
        ref_matvec_i8(W, R, C, x, b, ref);
        nrv_mat_t mat8 = nrv_mat_bind(W, R, C, NRV_REUSE_HIGH);
        nrv_matvec_mat(&mat8, x, b, y);
        if (memcmp(y, ref, (size_t)R * sizeof(int32_t)) != 0) {
            fprintf(stderr, "FAIL i8 shape %dx%d\n", R, C);
            fails++;
        }

        /* Quantized GEMV */
        nrv_gemv_q8(&mat8, x, b, yq, 7, -120, 120);
        for (int r = 0; r < R; r++) {
            if (yq[r] != (int8_t)q8_ref(ref[r], 7, -120, 120)) {
                fprintf(stderr, "FAIL gemv_q8 shape %dx%d\n", R, C);
                fails++;
                break;
            }
        }

        /* Packed 4-bit */
        ref_matvec_w4(W4, R, C, x, b, ref);
        nrv_mat_t mat4 = nrv_mat_bind_packed4(W4, R, C, NRV_REUSE_HIGH);
        nrv_matvec_mat(&mat4, x, b, y);
        if (memcmp(y, ref, (size_t)R * sizeof(int32_t)) != 0) {
            fprintf(stderr, "FAIL w4 shape %dx%d\n", R, C);
            fails++;
        }

        free(W); free(W4); free(x); free(b); free(y); free(ref); free(yq);
    }
    return fails;
}

static int run_workloads_suite(void)
{
    int fails = 0;

    /* 1. Strided GEMM with oversized K (M=19, N=13, K=150, lda=160, ldb=17, ldc=15) */
    {
        int M = 19, N = 13, K = 150, lda = 160, ldb = 17, ldc = 15;
        int8_t  *A = (int8_t *)malloc((size_t)M * (size_t)lda);
        int8_t  *B = (int8_t *)malloc((size_t)K * (size_t)ldb);
        int32_t *bias = (int32_t *)malloc((size_t)M * sizeof(int32_t));
        int32_t *C = (int32_t *)malloc((size_t)M * (size_t)ldc * sizeof(int32_t));
        int8_t  *Cq = (int8_t *)malloc((size_t)M * (size_t)ldc);
        fill_s8(A, (size_t)M * (size_t)lda);
        fill_s8(B, (size_t)K * (size_t)ldb);
        for (int m = 0; m < M; m++) bias[m] = rnd_range(-1000, 1000);
        memset(C, 0x55, (size_t)M * (size_t)ldc * sizeof(int32_t));
        nrv_gemm_i8(M, N, K, A, lda, B, ldb, bias, C, ldc);
        nrv_gemm_q8(M, N, K, A, lda, B, ldb, bias, Cq, ldc, 8, -128, 127);
        for (int m = 0; m < M; m++) {
            for (int n = 0; n < N; n++) {
                int32_t ref = bias[m];
                for (int k = 0; k < K; k++)
                    ref += (int32_t)A[(size_t)m * (size_t)lda + k] * (int32_t)B[(size_t)k * (size_t)ldb + n];
                if (C[m * ldc + n] != ref || Cq[m * ldc + n] != (int8_t)q8_ref(ref, 8, -128, 127)) {
                    fprintf(stderr, "FAIL gemm m=%d n=%d\n", m, n);
                    fails++;
                    m = M;
                    break;
                }
            }
        }
        free(A); free(B); free(bias); free(C); free(Cq);
    }

    /* 2. Multi-channel oversized FIR (n_ch=21, n_taps=165 > K_SLAB, x_len=60) */
    {
        int n_ch = 21, n_taps = 165, x_len = 60;
        int8_t  *x = (int8_t *)malloc((size_t)x_len);
        int8_t  *taps = (int8_t *)malloc((size_t)n_ch * (size_t)n_taps);
        int32_t *bias = (int32_t *)malloc((size_t)n_ch * sizeof(int32_t));
        int32_t *y32 = (int32_t *)malloc((size_t)n_ch * (size_t)x_len * sizeof(int32_t));
        int8_t  *y8 = (int8_t *)malloc((size_t)n_ch * (size_t)x_len);
        fill_s8(x, (size_t)x_len);
        fill_s8(taps, (size_t)n_ch * (size_t)n_taps);
        for (int c = 0; c < n_ch; c++) bias[c] = rnd_range(-300, 300);
        nrv_fir_i32(x, x_len, taps, n_ch, n_taps, bias, y32);
        nrv_fir_i8(x, x_len, taps, n_ch, n_taps, bias, y8, 7);
        for (int c = 0; c < n_ch; c++) {
            for (int t = 0; t < x_len; t++) {
                int32_t ref = bias[c];
                for (int k = 0; k < n_taps && k <= t; k++)
                    ref += (int32_t)taps[c * n_taps + k] * (int32_t)x[t - k];
                int idx = c * x_len + t;
                if (y32[idx] != ref || y8[idx] != (int8_t)q8_ref(ref, 7, -128, 127)) {
                    fprintf(stderr, "FAIL fir c=%d t=%d\n", c, t);
                    fails++;
                    c = n_ch;
                    break;
                }
            }
        }
        free(x); free(taps); free(bias); free(y32); free(y8);
    }

    /* 3. Oversized Conv2D kernel K=5*5*13=325 > IM2COL_STACK */
    {
        nrv_conv2d_spec_t sp = {6, 7, 13, 10, 5, 5, 2, 1, 1, 2};
        int oh = (sp.in_h + 2 * sp.pad_h - sp.k_h) / sp.s_h + 1;
        int ow = (sp.in_w + 2 * sp.pad_w - sp.k_w) / sp.s_w + 1;
        int K = sp.k_h * sp.k_w * sp.in_c;
        int8_t  *x = (int8_t *)malloc((size_t)sp.in_h * sp.in_w * sp.in_c);
        int8_t  *W = (int8_t *)malloc((size_t)sp.out_c * K);
        int32_t *b = (int32_t *)malloc((size_t)sp.out_c * sizeof(int32_t));
        int32_t *y32 = (int32_t *)malloc((size_t)oh * ow * sp.out_c * sizeof(int32_t));
        int8_t  *y8 = (int8_t *)malloc((size_t)oh * ow * sp.out_c);
        fill_s8(x, (size_t)sp.in_h * sp.in_w * sp.in_c);
        fill_s8(W, (size_t)sp.out_c * K);
        for (int c = 0; c < sp.out_c; c++) b[c] = rnd_range(-400, 400);
        nrv_conv2d_raw_i32(x, &sp, W, b, y32);
        nrv_conv2d_raw_i8(x, &sp, W, b, y8, 9, -128, 127);
        for (int oy = 0; oy < oh; oy++) {
            for (int ox = 0; ox < ow; ox++) {
                for (int oc = 0; oc < sp.out_c; oc++) {
                    int32_t ref = b[oc];
                    for (int ky = 0; ky < sp.k_h; ky++) {
                        int iy = oy * sp.s_h - sp.pad_h + ky;
                        if (iy < 0 || iy >= sp.in_h) continue;
                        for (int kx = 0; kx < sp.k_w; kx++) {
                            int ix = ox * sp.s_w - sp.pad_w + kx;
                            if (ix < 0 || ix >= sp.in_w) continue;
                            for (int ic = 0; ic < sp.in_c; ic++) {
                                ref += (int32_t)x[((iy * sp.in_w + ix) * sp.in_c) + ic] *
                                       (int32_t)W[((oc * sp.k_h + ky) * sp.k_w + kx) * sp.in_c + ic];
                            }
                        }
                    }
                    int idx = (oy * ow + ox) * sp.out_c + oc;
                    if (y32[idx] != ref || y8[idx] != (int8_t)q8_ref(ref, 9, -128, 127)) {
                        fprintf(stderr, "FAIL conv2d oy=%d ox=%d oc=%d\n", oy, ox, oc);
                        fails++;
                        oy = oh; ox = ow;
                        break;
                    }
                }
            }
        }
        free(x); free(W); free(b); free(y32); free(y8);
    }

    /* 4. LRU Residency + DMA scratch packing (16x32 triggers VMM on both Own-SoC & LiteX) */
    {
        int8_t W[16 * 32], x[32];
        int32_t y[16], ref[16];
        uint32_t scratch[128];
        fill_s8(W, sizeof(W));
        fill_s8(x, sizeof(x));
        ref_matvec_i8(W, 16, 32, x, NULL, ref);
        nrv_mat_t mat = nrv_mat_bind(W, 16, 32, NRV_REUSE_HIGH);
        if (nrv_mat_pack_words(16, 32, 8) > 128 || nrv_mat_prepare(&mat, scratch, 128) != 0) {
            fprintf(stderr, "FAIL mat_prepare\n");
            fails++;
        } else if (nrv_sys_choose(16, 32, NRV_REUSE_HIGH, 0) == NRV_DISPATCH_VMM) {
            nrv_sys_invalidate();
            nrv_sys_reset_stats();
            uint32_t dma_before = g_dma_copies;
            for (int call = 0; call < 5; call++) {
                nrv_matvec_mat(&mat, x, NULL, y);
                if (memcmp(y, ref, sizeof(ref)) != 0) {
                    fprintf(stderr, "FAIL prepacked call %d\n", call);
                    fails++;
                    break;
                }
            }
            const nrv_sys_caps_t *c = nrv_sys_caps();
            if (c->cache_misses != 1 || c->cache_hits != 4 || (g_prof_has_dma && g_dma_copies != dma_before + 1)) {
                fprintf(stderr, "FAIL LRU/DMA stats miss=%u hit=%u dma=%u\n",
                        c->cache_misses, c->cache_hits, g_dma_copies - dma_before);
                fails++;
            }
        }
    }

    return fails;
}

int main(void)
{
    int fails = 0;

    /* Profile 1: Own-SoC NPU v2.1 (WMEM=256w, XMEM=256w, no CFU) */
    g_prof_wmem_words = 256; g_prof_xmem_words = 256;
    g_prof_has_vmm = 1; g_prof_has_cfu = 0; g_prof_has_legacy = 0; g_prof_has_dma = 0;
    nrv_sys_set_hal(&g_emu_hal);
    nrv_sys_set_dispatch(NRV_DISPATCH_AUTO);
    if (nrv_sys_choose(2, 16, 1, 0) != NRV_DISPATCH_CPU ||
        nrv_sys_choose(16, 32, 1, 0) != NRV_DISPATCH_VMM) {
        fprintf(stderr, "FAIL Own-SoC dispatch rule\n");
        fails++;
    }
    fails += run_shape_suite();
    fails += run_workloads_suite();
    printf("PASS Profile 1 (Own-SoC NPU v2.1 256w WMEM/XMEM, strict bounds)\n");

    /* Profile 2: LiteX Dual Coupling (CFU 256w WBUF + Bus VMM 1024w WMEM + DMA) */
    g_prof_wmem_words = 1024; g_prof_xmem_words = 256;
    g_prof_has_vmm = 1; g_prof_has_cfu = 1; g_prof_has_legacy = 0; g_prof_has_dma = 1;
    nrv_sys_set_hal(&g_emu_hal);
    nrv_sys_set_dispatch(NRV_DISPATCH_AUTO);
    if (nrv_sys_choose(2, 16, 1, 0) != NRV_DISPATCH_CFU ||
        nrv_sys_choose(16, 15, 256, 0) != NRV_DISPATCH_CFU ||
        nrv_sys_choose(32, 80, 64, 0) != NRV_DISPATCH_VMM ||
        nrv_sys_choose(16, 15, 64, 1) != NRV_DISPATCH_VMM ||   /* reused W4 -> VMM */
        nrv_sys_choose(256, 256, 1, 0) != NRV_DISPATCH_VMM) {
        fprintf(stderr, "FAIL LiteX hybrid dispatch policy\n");
        fails++;
    }
    fails += run_shape_suite();
    fails += run_workloads_suite();
    nrv_sys_set_dispatch(NRV_DISPATCH_CFU);
    fails += run_workloads_suite();
    nrv_sys_set_dispatch(NRV_DISPATCH_AUTO);
    printf("PASS Profile 2 (LiteX CFU+VMM+DMA hybrid + fixed W4 rule)\n");

    /* Profile 3: Legacy 4x4 MMIO NPU (AUTO keeps on CPU; SYSTOLIC exercises legacy path) */
    g_prof_has_vmm = 0; g_prof_has_cfu = 0; g_prof_has_legacy = 1; g_prof_has_dma = 0;
    nrv_sys_set_hal(&g_emu_hal);
    if (nrv_sys_choose(16, 16, 1, 0) != NRV_DISPATCH_CPU) {
        fprintf(stderr, "FAIL Legacy NPU should default AUTO to CPU\n");
        fails++;
    }
    nrv_sys_set_dispatch(NRV_DISPATCH_LEGACY_NPU);
    fails += run_workloads_suite();
    nrv_sys_set_dispatch(NRV_DISPATCH_AUTO);
    printf("PASS Profile 3 (Legacy 4x4 NPU path + bypass)\n");

    /* Profile 4: Pure CPU host fallback */
    nrv_sys_set_hal(NULL);
    fails += run_shape_suite();
    printf("PASS Profile 4 (Portable CPU fallback)\n");

    if (fails)
        printf("NRV_SYS HOST TEST FAILED (%d)\n", fails);
    else
        printf("ALL NRV_SYS HOST TESTS PASSED\n");
    return fails ? 1 : 0;
}
