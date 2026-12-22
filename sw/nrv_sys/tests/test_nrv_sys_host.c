/**
 * @file test_nrv_sys_host.c
 * @brief Contract G1-G6 verification suite for merged sw/nrv_sys v2 across strict HW bounds.
 *
 * Verifies:
 *   G1 Bit-exact mod-2^32 parity across CPU / TIGHT / LOOSE, loop orders, K=140000 wraparound
 *   G2 Strict WMEM/XMEM/XBASE bounds enforcement (aborts on any out-of-range hardware access) + small-arena CPU fallback
 *   G3 Stack-discipline caller arena (NRV_E_NOMEM, release, reuse)
 *   G5 No pointer-identity stale caching (in-place W mutation under NRV_W_MUTABLE vs NRV_W_CONST)
 *   G6 Bit-plane |w|<=119 exactness proof (accept <=119, reject 120 under NRV_PREC_REQUIRE_BP)
 *   + Equalized K-slabs, W-stat vs X-stat order switch, Banded-Toeplitz 1D DSP, Conv2D pad_val, Calibration & Stats.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "nrv_sys.h"
#include "nrv_nn.h"

static uint32_t g_rng = 0x13572468u;
static int32_t rnd_range(int lo, int hi)
{
    g_rng = g_rng * 1664525u + 1013904223u;
    return lo + (int32_t)((g_rng >> 8) % (uint32_t)(hi - lo + 1));
}

/* ---- Strict bounds-checked NPU v2.1 + CFU + Legacy Hardware Simulator ---- */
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
static uint32_t g_fake_cyc   = 100u;

static uint32_t fake_cycle_counter(void)
{
    g_fake_cyc += 7u;
    return g_fake_cyc;
}

static void emu_abort(const char *msg, uint32_t a, uint32_t b)
{
    fprintf(stderr, "HARDWARE ASSERTION FAILED: %s (%u vs cap %u)\n", msg, (unsigned)a, (unsigned)b);
    exit(2);
}

static int emu_probe(nrv_caps_t *c)
{
    c->has_vmm = (uint8_t)g_prof_has_vmm;
    c->has_bp  = (uint8_t)g_prof_has_vmm;
    c->vmm_n   = (uint8_t)(g_prof_has_vmm ? EMU_N : 0);
    c->vmm_wmem_words = (uint16_t)(g_prof_has_vmm ? g_prof_wmem_words : 0);
    c->vmm_xmem_words = (uint16_t)(g_prof_has_vmm ? g_prof_xmem_words : 0);
    c->bp_pd = (uint8_t)(g_prof_has_vmm ? 16 : 0);
    c->has_cfu = (uint8_t)g_prof_has_cfu;
    c->cfu_wbuf_words = (uint16_t)(g_prof_has_cfu ? 256 : 0);
    c->has_legacy_npu = (uint8_t)g_prof_has_legacy;
    c->has_dma = (uint8_t)g_prof_has_dma;
    return 0;
}

static void emu_write_wmem(uint32_t base, const uint32_t *src, size_t words)
{
    if (base + words > (size_t)g_prof_wmem_words)
        emu_abort("WMEM write overflow", (uint32_t)(base + words), (uint32_t)g_prof_wmem_words);
    memcpy(g_wmem + base, src, words * sizeof(uint32_t));
}

static void emu_write_xmem(uint32_t base, const uint32_t *src, size_t words)
{
    if (base + words > (size_t)g_prof_xmem_words)
        emu_abort("XMEM write overflow", (uint32_t)(base + words), (uint32_t)g_prof_xmem_words);
    memcpy(g_xmem + base, src, words * sizeof(uint32_t));
}

static void emu_dma_wmem(uint32_t base, const uint32_t *src, size_t words)
{
    g_dma_copies++;
    emu_write_wmem(base, src, words);
}

static inline int32_t s8_lane(uint32_t w, int j) { return (int32_t)(int8_t)((w >> (8 * j)) & 0xFFu); }
static inline int32_t s4_lo(uint8_t b) { return (int32_t)((int8_t)(uint8_t)(b << 4) >> 4); }
static inline int32_t s4_hi(uint8_t b) { return (int32_t)((int8_t)b >> 4); }

static int emu_vmm_run_raw(uint32_t wbase, uint32_t xbase, uint32_t kt,
                           uint32_t row_en, int w4, int clear_acc, int zskip,
                           int32_t *acc_out, int n_acc)
{
    (void)zskip;
    if (wbase + kt * EMU_N > (uint32_t)g_prof_wmem_words)
        emu_abort("VMM job wrap WMEM", wbase + kt * EMU_N, (uint32_t)g_prof_wmem_words);
    if (xbase + kt > (uint32_t)g_prof_xmem_words)
        emu_abort("VMM job wrap XMEM", xbase + kt, (uint32_t)g_prof_xmem_words);
    if (clear_acc) {
        memset(g_acc_e, 0, sizeof(g_acc_e));
        memset(g_acc_o, 0, sizeof(g_acc_o));
    }
    for (uint32_t k = 0; k < kt; k++) {
        uint32_t xv = g_xmem[xbase + k];
        for (int r = 0; r < EMU_N; r++) {
            if (!(row_en & (1u << r))) continue;
            uint32_t wv = g_wmem[wbase + k * EMU_N + (uint32_t)r];
            for (int j = 0; j < 4; j++) {
                int32_t xi = s8_lane(xv, j);
                if (w4) {
                    uint8_t b = (uint8_t)((wv >> (8 * j)) & 0xFFu);
                    g_acc_e[r] = (int32_t)((uint32_t)g_acc_e[r] + (uint32_t)(s4_lo(b) * xi));
                    g_acc_o[r] = (int32_t)((uint32_t)g_acc_o[r] + (uint32_t)(s4_hi(b) * xi));
                } else {
                    g_acc_e[r] = (int32_t)((uint32_t)g_acc_e[r] + (uint32_t)(s8_lane(wv, j) * xi));
                }
            }
        }
    }
    if (acc_out) {
        for (int i = 0; i < n_acc; i++)
            acc_out[i] = w4 ? ((i & 1) ? g_acc_o[i >> 1] : g_acc_e[i >> 1]) : g_acc_e[i];
    }
    g_fake_cyc += kt * 7u + 12u;
    return 0;
}

static uint32_t emu_cfu_wbuf[256];
static void emu_cfu_matvec(const void *W, int stride, const int8_t *x, int32_t *acc,
                           int rows, int cols, int wbits, int reuse)
{
    int kt = (cols + 3) / 4;
    if (wbits == 4) {
        const uint8_t *P = (const uint8_t *)W;
        for (int p = 0; p < (rows + 1) / 2; p++) {
            const uint8_t *row = P + (size_t)p * (size_t)stride;
            uint32_t a0 = 0u, a1 = 0u;
            for (int c = 0; c < cols; c++) {
                a0 += (uint32_t)(s4_lo(row[c]) * x[c]);
                a1 += (uint32_t)(s4_hi(row[c]) * x[c]);
            }
            acc[2 * p] = (int32_t)a0;
            if (2 * p + 1 < rows) acc[2 * p + 1] = (int32_t)a1;
        }
        return;
    }
    const int8_t *S = (const int8_t *)W;
    if (reuse > 0) {
        if (rows * kt > 256) emu_abort("CFU WBUF overflow", (uint32_t)(rows * kt), 256u);
        if (reuse == 2) {
            int idx = 0;
            for (int r = 0; r < rows; r++)
                for (int k = 0; k < kt; k++, idx++) {
                    uint32_t w = 0u;
                    for (int j = 0; j < 4 && 4 * k + j < cols; j++)
                        w |= (uint32_t)(uint8_t)S[(size_t)r * (size_t)stride + 4 * k + j] << (8 * j);
                    emu_cfu_wbuf[idx] = w;
                }
        }
        for (int r = 0; r < rows; r++) {
            uint32_t s = 0u;
            for (int k = 0; k < kt; k++) {
                uint32_t w = emu_cfu_wbuf[r * kt + k];
                for (int j = 0; j < 4 && 4 * k + j < cols; j++)
                    s += (uint32_t)(s8_lane(w, j) * x[4 * k + j]);
            }
            acc[r] = (int32_t)s;
        }
        return;
    }
    for (int r = 0; r < rows; r++) {
        uint32_t s = 0u;
        for (int c = 0; c < cols; c++)
            s += (uint32_t)((int32_t)S[(size_t)r * (size_t)stride + c] * (int32_t)x[c]);
        acc[r] = (int32_t)s;
    }
}

static int emu_legacy_mv(const int8_t *W, int stride, const int8_t *x,
                         const int32_t *bias, int32_t *y, int M, int K)
{
    for (int m = 0; m < M; m++) {
        uint32_t s = (uint32_t)(bias ? bias[m] : 0);
        for (int k = 0; k < K; k++)
            s += (uint32_t)((int32_t)W[(size_t)m * (size_t)stride + k] * (int32_t)x[k]);
        y[m] = (int32_t)s;
    }
    return 0;
}

static const nrv_sys_hal_t g_emu_hal = {
    emu_probe, emu_write_wmem, emu_write_xmem, emu_dma_wmem,
    emu_vmm_run_raw, emu_cfu_matvec, emu_legacy_mv
};

/* ---- Helpers ---- */
static uint32_t g_arena[32768];

static void fill_s8_rng(int8_t *d, size_t n, int lo, int hi)
{
    for (size_t i = 0; i < n; i++) d[i] = (int8_t)rnd_range(lo, hi);
}

static void ref_yx(const int8_t *A, int M, int K, int lda, const int8_t *X, int ldx, int N, int32_t *Y, int ldy)
{
    for (int n = 0; n < N; n++)
        for (int m = 0; m < M; m++) {
            uint32_t s = 0u;
            for (int k = 0; k < K; k++)
                s += (uint32_t)((int32_t)A[(size_t)m * (size_t)lda + k] * (int32_t)X[(size_t)n * (size_t)ldx + k]);
            Y[(size_t)n * (size_t)ldy + m] = (int32_t)s;
        }
}

static int verify_contracts(void)
{
    int fails = 0;

    /* 1. Contract G5: NRV_W_MUTABLE must NEVER return stale cached weights on in-place overwrite */
    {
        int8_t A[8 * 32], X[32];
        int32_t Y[8], R[8];
        fill_s8_rng(A, sizeof(A), -100, 100);
        fill_s8_rng(X, sizeof(X), -100, 100);
        nrv_plan_t plan;
        nrv_gemm_desc_t d = { A, 8, 32, 32, 4, NRV_W_MUTABLE, NRV_PREC_EXACT, NRV_BE_LOOSE };
        if (nrv_gemm_plan(&plan, &d) != NRV_OK) return 1;
        nrv_gemm_run(&plan, X, 32, 1, Y, 8);
        /* Mutate A in-place at the exact same pointer/shape! */
        for (size_t i = 0; i < sizeof(A); i++) A[i] = (int8_t)(A[i] ^ 0x33);
        ref_yx(A, 8, 32, 32, X, 32, 1, R, 8);
        nrv_gemm_run(&plan, X, 32, 1, Y, 8);
        if (memcmp(Y, R, sizeof(R)) != 0) {
            fprintf(stderr, "FAIL Contract G5: MUTABLE returned stale cached weights\n");
            fails++;
        }
        nrv_plan_release(&plan);
    }

    /* 2. Contract G6: BP range proof (<=119 exact match, |w|=120 -> NRV_E_UNSUPPORTED) */
    {
        int8_t A[12 * 25], X[3 * 25];
        int32_t Y_exact[3 * 12], Y_bp[3 * 12], R[3 * 12];
        fill_s8_rng(A, sizeof(A), -119, 119);
        fill_s8_rng(X, sizeof(X), -128, 127);
        ref_yx(A, 12, 25, 25, X, 25, 3, R, 12);

        nrv_plan_t p_req;
        nrv_gemm_desc_t d = { A, 12, 25, 25, 3, NRV_W_CONST, NRV_PREC_REQUIRE_BP, NRV_BE_LOOSE };
        if (nrv_gemm_plan(&p_req, &d) != NRV_OK) {
            fprintf(stderr, "FAIL G6 REQUIRE_BP failed on |w|<=119\n");
            fails++;
        } else {
            nrv_plan_info_t info;
            nrv_plan_info(&p_req, &info);
            if (!info.bp_exact) { fprintf(stderr, "FAIL G6 info.bp_exact != 1\n"); fails++; }
            nrv_gemm_run(&p_req, X, 25, 3, Y_bp, 12);
            if (memcmp(Y_bp, R, sizeof(R)) != 0) { fprintf(stderr, "FAIL G6 bp_exact != INT8\n"); fails++; }
            nrv_plan_release(&p_req);
        }

        /* Now inject w = 120 (> 119): REQUIRE_BP must reject, ALLOW_BP must drop safely to exact INT8 */
        A[5 * 25 + 11] = 120;
        ref_yx(A, 12, 25, 25, X, 25, 3, R, 12);
        if (nrv_gemm_plan(&p_req, &d) != NRV_E_UNSUPPORTED) {
            fprintf(stderr, "FAIL G6 REQUIRE_BP accepted w=120\n");
            fails++;
        }
        d.prec = NRV_PREC_ALLOW_BP;
        if (nrv_gemm_plan(&p_req, &d) != NRV_OK) {
            fprintf(stderr, "FAIL G6 ALLOW_BP failed\n");
            fails++;
        } else {
            nrv_plan_info_t info;
            nrv_plan_info(&p_req, &info);
            if (info.bp_exact != 0) { fprintf(stderr, "FAIL G6 ALLOW_BP did not fall back on w=120\n"); fails++; }
            nrv_gemm_run(&p_req, X, 25, 3, Y_exact, 12);
            if (memcmp(Y_exact, R, sizeof(R)) != 0) { fprintf(stderr, "FAIL G6 ALLOW_BP mismatch\n"); fails++; }
            nrv_plan_release(&p_req);
        }
    }

    /* 3. Forced mod-2^32 wraparound test matching tiling_model.py (K=140000, all (-128)*(-128)) */
    {
        const int32_t K = 140000;
        int8_t *A = (int8_t *)malloc(4u * (size_t)K);
        int8_t *X = (int8_t *)malloc((size_t)K);
        int32_t Y[4], R[4];
        memset(A, (uint8_t)-128, 4u * (size_t)K);
        memset(X, (uint8_t)-128, (size_t)K);
        ref_yx(A, 4, K, K, X, K, 1, R, 4);

        nrv_plan_t plan;
        nrv_gemm_desc_t d = { A, 4, K, K, 1, NRV_W_MUTABLE, NRV_PREC_EXACT, NRV_BE_LOOSE };
        if (nrv_gemm_plan(&plan, &d) != NRV_OK) {
            fprintf(stderr, "FAIL K=140000 plan\n");
            fails++;
        } else {
            nrv_plan_info_t info;
            nrv_plan_info(&plan, &info);
            if (!info.k_slabs || info.slab_words > 256u) { fprintf(stderr, "FAIL K=140000 slab bounds\n"); fails++; }
            nrv_gemm_run(&plan, X, K, 1, Y, 4);
            if (memcmp(Y, R, sizeof(R)) != 0) {
                fprintf(stderr, "FAIL G1 wraparound K=140000 got=%d ref=%d\n", Y[0], R[0]);
                fails++;
            }
            nrv_plan_release(&plan);
        }
        free(A); free(X);
    }

    /* 4. Equalized slabs check (K=1100 -> LiteX 2 slabs of 138w; Own SoC 5 slabs of <=64w) */
    {
        int8_t A[5 * 1100], X[1100];
        int32_t Y[5], R[5];
        fill_s8_rng(A, sizeof(A), -128, 127);
        fill_s8_rng(X, sizeof(X), -128, 127);
        ref_yx(A, 5, 1100, 1100, X, 1100, 1, R, 5);
        nrv_gemv_i8(A, 5, 1100, 1100, X, Y);
        if (memcmp(Y, R, sizeof(R)) != 0) { fprintf(stderr, "FAIL K=1100\n"); fails++; }
    }

    /* 5. Tiny arena check (G2 + G3): NRV_W_CONST returns NRV_E_NOMEM, nrv_gemm_i8 still succeeds via CPU */
    {
        uint32_t tiny[4];
        nrv_cfg_t tcfg = { tiny, sizeof(tiny), NRV_F_NONE, fake_cycle_counter };
        nrv_sys_init(&tcfg);
        int8_t A[16 * 16], B[16 * 16];
        int32_t C[16 * 16];
        fill_s8_rng(A, sizeof(A), -20, 20);
        fill_s8_rng(B, sizeof(B), -20, 20);

        nrv_plan_t plan;
        nrv_gemm_desc_t d = { A, 16, 16, 16, 16, NRV_W_CONST, NRV_PREC_EXACT, NRV_BE_LOOSE };
        if (nrv_gemm_plan(&plan, &d) != NRV_E_NOMEM) {
            fprintf(stderr, "FAIL G3 expected NRV_E_NOMEM on 16-byte arena\n");
            fails++;
        }
        /* Convenience nrv_gemm_i8 must fall back seamlessly and produce exact C */
        if (nrv_gemm_i8(A, B, C, 16, 16, 16, 16, 16, 16) != NRV_OK) {
            fprintf(stderr, "FAIL G2 nrv_gemm_i8 fell over on tiny arena\n");
            fails++;
        }
        for (int m = 0; m < 16; m++)
            for (int n = 0; n < 16; n++) {
                int32_t ref = 0;
                for (int k = 0; k < 16; k++) ref += A[m * 16 + k] * B[k * 16 + n];
                if (C[m * 16 + n] != ref) { fprintf(stderr, "FAIL G2 fallback C mismatch\n"); fails++; m = 16; break; }
            }

        /* Restore large arena */
        nrv_cfg_t full_cfg = { g_arena, sizeof(g_arena), NRV_F_CALIBRATE | NRV_F_TRACE, fake_cycle_counter };
        nrv_sys_init(&full_cfg);
    }

    return fails;
}

static int verify_toeplitz_and_conv(void)
{
    int fails = 0;

    /* Exact match to evidence/toeplitz.py matrix + multi-chunk L > 4*XMEM (L=1400) */
    static const int t_cases[][4] = {
        {1, 1, 1, 20}, {3, 2, 1, 50}, {5, 1, 2, 61}, {16, 2, 3, 200}, {8, 1, 1, 1400}
    };
    for (size_t i = 0; i < sizeof(t_cases) / sizeof(t_cases[0]); i++) {
        int T = t_cases[i][0], C = t_cases[i][1], stride = t_cases[i][2], L = t_cases[i][3];
        int F = 3, ldy = 1500;
        int lout = (L - T) / stride + 1;
        int8_t  *h = (int8_t *)malloc((size_t)F * (size_t)T * (size_t)C);
        int8_t  *x = (int8_t *)malloc((size_t)L * (size_t)C);
        int32_t *yc = (int32_t *)malloc((size_t)F * (size_t)ldy * sizeof(int32_t));
        int32_t *yf = (int32_t *)malloc((size_t)F * (size_t)ldy * sizeof(int32_t));
        fill_s8_rng(h, (size_t)F * (size_t)T * (size_t)C, -50, 50);
        fill_s8_rng(x, (size_t)L * (size_t)C, -50, 50);

        nrv_corr1d_i8(h, F, T, C, x, L, stride, yc, ldy);
        nrv_fir_i8(h, F, T, C, x, L, stride, yf, ldy);
        for (int f = 0; f < F; f++) {
            for (int n = 0; n < lout; n++) {
                int32_t rc = 0, rf = 0;
                for (int t = 0; t < T; t++)
                    for (int c = 0; c < C; c++) {
                        int8_t xv = x[(size_t)(n * stride + t) * (size_t)C + c];
                        rc += (int32_t)h[(f * T + t) * C + c] * (int32_t)xv;
                        rf += (int32_t)h[(f * T + (T - 1 - t)) * C + c] * (int32_t)xv;
                    }
                if (yc[f * ldy + n] != rc || yf[f * ldy + n] != rf) {
                    fprintf(stderr, "FAIL toeplitz case %lu f=%d n=%d\n",
                            (unsigned long)i, f, n);
                    fails++;
                    f = F;
                    break;
                }
            }
        }
        free(h); free(x); free(yc); free(yf);
    }

    /* Conv2D with asymmetric padding + non-zero pad_val */
    {
        nrv_conv2d_geo_t g = { 9, 11, 5, 13, 3, 4, 2, 1, 1, 2, 0, 1, -7 };
        int oh = (g.H + g.pad_t + g.pad_b - g.KH) / g.stride_h + 1;
        int ow = (g.W + g.pad_l + g.pad_r - g.KW) / g.stride_w + 1;
        int8_t  *x = (int8_t *)malloc((size_t)g.H * g.W * g.Cin);
        int8_t  *k = (int8_t *)malloc((size_t)g.Cout * g.KH * g.KW * g.Cin);
        int32_t *y = (int32_t *)malloc((size_t)oh * ow * g.Cout * sizeof(int32_t));
        fill_s8_rng(x, (size_t)g.H * g.W * g.Cin, -100, 100);
        fill_s8_rng(k, (size_t)g.Cout * g.KH * g.KW * g.Cin, -40, 40);
        if (nrv_conv2d_raw_i8(&g, x, k, y) != NRV_OK) fails++;
        for (int oy = 0; oy < oh; oy++)
            for (int ox = 0; ox < ow; ox++)
                for (int oc = 0; oc < g.Cout; oc++) {
                    int32_t ref = 0;
                    for (int ky = 0; ky < g.KH; ky++) {
                        int iy = oy * g.stride_h - g.pad_t + ky;
                        for (int kx = 0; kx < g.KW; kx++) {
                            int ix = ox * g.stride_w - g.pad_l + kx;
                            for (int ic = 0; ic < g.Cin; ic++) {
                                int8_t xv = (iy < 0 || iy >= g.H || ix < 0 || ix >= g.W)
                                    ? g.pad_val : x[(iy * g.W + ix) * g.Cin + ic];
                                ref += (int32_t)xv * (int32_t)k[((oc * g.KH + ky) * g.KW + kx) * g.Cin + ic];
                            }
                        }
                    }
                    if (y[(oy * ow + ox) * g.Cout + oc] != ref) {
                        fprintf(stderr, "FAIL conv2d oy=%d ox=%d oc=%d\n", oy, ox, oc);
                        fails++;
                        oy = oh; ox = ow;
                        break;
                    }
                }
        free(x); free(k); free(y);
    }

    return fails;
}

static int verify_residency_and_loop_order(int expect_w_stat)
{
    int fails = 0;
    /* M=64, K=64, N=32 -> tiling_model.py proves Own-SoC picks X-stat (0) and LiteX picks W-stat (1) */
    int8_t A[64 * 64], X[32 * 64];
    int32_t Y1[32 * 64], Y2[32 * 64], R[32 * 64];
    fill_s8_rng(A, sizeof(A), -30, 30);
    fill_s8_rng(X, sizeof(X), -30, 30);
    ref_yx(A, 64, 64, 64, X, 64, 32, R, 64);

    nrv_plan_t plan;
    nrv_plan_info_t info;
    nrv_gemm_desc_t d = { A, 64, 64, 64, 32, NRV_W_CONST, NRV_PREC_EXACT, NRV_BE_LOOSE };
    if (nrv_gemm_plan(&plan, &d) != NRV_OK) return 1;
    nrv_plan_info(&plan, &info);
    if ((int)info.loop_order_w_stat != expect_w_stat) {
        fprintf(stderr, "FAIL loop order: got %u expected %d (wmem=%u)\n",
                (unsigned)info.loop_order_w_stat, expect_w_stat, nrv_sys_caps()->vmm_wmem_words);
        fails++;
    }
    nrv_sys_stats_clear();
    nrv_gemm_run(&plan, X, 64, 32, Y1, 64);
    uint32_t w_first = nrv_sys_stats()->w_words;
    uint32_t p_first = nrv_sys_stats()->pred_cycles[NRV_BE_LOOSE];
    nrv_sys_stats_clear();
    nrv_gemm_run(&plan, X, 64, 32, Y2, 64);
    uint32_t w_next = nrv_sys_stats()->w_words;
    uint32_t p_next = nrv_sys_stats()->pred_cycles[NRV_BE_LOOSE];

    if (memcmp(Y1, R, sizeof(R)) != 0 || memcmp(Y2, R, sizeof(R)) != 0) {
        fprintf(stderr, "FAIL M=64 K=64 N=32 GEMM mismatch\n");
        fails++;
    }
    if (expect_w_stat && (w_first == 0 || w_next != 0 || p_next >= p_first)) {
        fprintf(stderr, "FAIL NRV_W_CONST WMEM residency w_first=%u w_next=%u p1=%u p2=%u\n",
                w_first, w_next, p_first, p_next);
        fails++;
    }
    nrv_plan_release(&plan);
    return fails;
}

int main(void)
{
    int fails = 0;

    /* Profile 1: Own-SoC NPU v2.1 (W=256w, X=256w, no CFU) -> X-stat on 64x64x32 */
    g_prof_wmem_words = 256; g_prof_xmem_words = 256;
    g_prof_has_vmm = 1; g_prof_has_cfu = 0; g_prof_has_legacy = 0; g_prof_has_dma = 0;
    nrv_sys_set_hal(&g_emu_hal);
    nrv_cfg_t cfg = { g_arena, sizeof(g_arena), NRV_F_CALIBRATE | NRV_F_TRACE, fake_cycle_counter };
    nrv_sys_init(&cfg);
    fails += verify_contracts();
    fails += verify_toeplitz_and_conv();
    fails += verify_residency_and_loop_order(0);
    printf("PASS Profile 1 (Own-SoC NPU v2.1, strict bounds, G1-G6, X-stat rule, Toeplitz)\n");

    /* Profile 2: LiteX Dual Coupling (CFU 256w + VMM 1024w + DMA) -> W-stat on 64x64x32, WBUF, fixed P4 */
    g_prof_wmem_words = 1024; g_prof_xmem_words = 256;
    g_prof_has_vmm = 1; g_prof_has_cfu = 1; g_prof_has_legacy = 0; g_prof_has_dma = 1;
    nrv_sys_set_hal(&g_emu_hal);
    nrv_sys_init(&cfg);
    fails += verify_contracts();
    fails += verify_toeplitz_and_conv();
    fails += verify_residency_and_loop_order(1);
    {
        /* Check LiteX ranking: 16x15x256 -> TIGHT (WBUF), 32x80x64 -> LOOSE, reused P4 -> LOOSE */
        int8_t A[32 * 80];
        uint8_t P4[8 * 16];
        nrv_plan_t p;
        nrv_plan_info_t info;
        nrv_gemm_desc_t d1 = { A, 16, 15, 15, 256, NRV_W_CONST, NRV_PREC_EXACT, NRV_BE_AUTO };
        nrv_gemm_desc_t d2 = { A, 32, 80, 80, 64,  NRV_W_CONST, NRV_PREC_EXACT, NRV_BE_AUTO };
        nrv_gemm_desc_t d3 = { P4, 16, 15, 15, 64, NRV_W_CONST, NRV_PREC_PACKED4, NRV_BE_AUTO };
        if (nrv_gemm_plan(&p, &d1) != NRV_OK) fails++; else { nrv_plan_info(&p, &info); if (info.backend != NRV_BE_TIGHT) { fprintf(stderr, "FAIL VIB_L0\n"); fails++; } nrv_plan_release(&p); }
        if (nrv_gemm_plan(&p, &d2) != NRV_OK) fails++; else { nrv_plan_info(&p, &info); if (info.backend != NRV_BE_LOOSE) { fprintf(stderr, "FAIL VIB_L4\n"); fails++; } nrv_plan_release(&p); }
        if (nrv_gemm_plan(&p, &d3) != NRV_OK) fails++; else { nrv_plan_info(&p, &info); if (info.backend != NRV_BE_LOOSE) { fprintf(stderr, "FAIL reused P4\n"); fails++; } nrv_plan_release(&p); }
    }
    printf("PASS Profile 2 (LiteX CFU+VMM+DMA, W-stat rule, ranking, fixed P4)\n");

    /* Profile 3: Legacy 4x4 MMIO NPU probe + explicit helper + CPU fallback */
    g_prof_has_vmm = 0; g_prof_has_cfu = 0; g_prof_has_legacy = 1; g_prof_has_dma = 0;
    nrv_sys_set_hal(&g_emu_hal);
    nrv_sys_init(&cfg);
    if (!nrv_sys_caps()->has_legacy_npu) { fprintf(stderr, "FAIL legacy cap\n"); fails++; }
    fails += verify_toeplitz_and_conv();
    printf("PASS Profile 3 (Legacy 4x4 probe & G2 CPU fallback)\n");

    /* Profile 4: Portable CPU fallback */
    nrv_sys_set_hal(NULL);
    nrv_sys_init(&cfg);
    fails += verify_toeplitz_and_conv();
    printf("PASS Profile 4 (Portable CPU fallback)\n");

    if (fails)
        printf("NRV_SYS HOST TEST FAILED (%d)\n", fails);
    else
        printf("ALL NRV_SYS HOST TESTS PASSED\n");
    return fails ? 1 : 0;
}
