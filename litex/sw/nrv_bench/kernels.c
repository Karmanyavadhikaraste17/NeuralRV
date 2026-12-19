// =============================================================================
// kernels.c -- INT8 matrix-vector kernels, four couplings of the same math.
//
//   acc[i] = bias[i] + sum_k (x[k] - x_zp) * W[i][k]          (CONTRACTS.md s.1)
//
//   nrv_mv_sw    : pure software RV32IM (baseline)
//   nrv_mv_mmio  : loose coupling, nrv_dot4 Wishbone peripheral (2 stores / 4 MAC)
//   nrv_mv_cfu   : tight coupling, CFU custom instruction (1 instr / 4 MAC)
//   nrv_mv_npu   : coarse-grained loose coupling, student's 4x4 AXI4 NPU tile engine
//
// Compiled at -O2 (Makefile) so the baseline is not handicapped by -Os.
// W rows and x must be 4-byte aligned, K % 4 == 0 (M % 4 == 0 for the NPU path).
// =============================================================================
#include <stdint.h>
#include <generated/soc.h>
#include "kernels.h"

// ---------------------------------------------------------------------------
// (a) pure software
// ---------------------------------------------------------------------------
void nrv_mv_sw(const int8_t *W, const int8_t *x, const int32_t *bias,
               int32_t x_zp, int M, int K, int32_t *acc)
{
    for (int i = 0; i < M; i++) {
        const int8_t *w = W + i * K;
        int32_t a = bias[i];
        for (int k = 0; k < K; k++)
            a += ((int32_t)x[k] - x_zp) * (int32_t)w[k];
        acc[i] = a;
    }
}

// (a') software, 4x unrolled, the best plain-C RV32IM version we could write
void nrv_mv_sw_u4(const int8_t *W, const int8_t *x, const int32_t *bias,
                  int32_t x_zp, int M, int K, int32_t *acc)
{
    for (int i = 0; i < M; i++) {
        const int8_t *w = W + i * K;
        int32_t a0 = bias[i], a1 = 0, a2 = 0, a3 = 0;
        for (int k = 0; k < K; k += 4) {
            a0 += ((int32_t)x[k + 0] - x_zp) * (int32_t)w[k + 0];
            a1 += ((int32_t)x[k + 1] - x_zp) * (int32_t)w[k + 1];
            a2 += ((int32_t)x[k + 2] - x_zp) * (int32_t)w[k + 2];
            a3 += ((int32_t)x[k + 3] - x_zp) * (int32_t)w[k + 3];
        }
        acc[i] = a0 + a1 + a2 + a3;
    }
}

// ---------------------------------------------------------------------------
// (b) loose coupling: memory-mapped dot4 peripheral (same datapath as the CFU)
// ---------------------------------------------------------------------------
#ifdef NRV_DOT4_BASE
#define DOT4_REG(off) (*(volatile uint32_t *)(NRV_DOT4_BASE + (off)))
#define DOT4_X     DOT4_REG(0x00)
#define DOT4_WMAC  DOT4_REG(0x04)
#define DOT4_WCLR  DOT4_REG(0x08)
#define DOT4_ACC   DOT4_REG(0x0C)
#define DOT4_OFF   DOT4_REG(0x10)
#define DOT4_ID    DOT4_REG(0x18)

uint32_t nrv_dot4_id(void) { return DOT4_ID; }

void nrv_mv_mmio(const int8_t *W, const int8_t *x, const int32_t *bias,
                 int32_t x_zp, int M, int K, int32_t *acc)
{
    const uint32_t *xw = (const uint32_t *)x;
    int K4 = K >> 2;
    DOT4_OFF = (uint32_t)(-x_zp);
    for (int i = 0; i < M; i++) {
        const uint32_t *ww = (const uint32_t *)(W + i * K);
        DOT4_ACC = (uint32_t)bias[i];
        for (int k = 0; k < K4; k++) {
            DOT4_X    = xw[k];
            DOT4_WMAC = ww[k];
        }
        acc[i] = (int32_t)DOT4_ACC;
    }
}

// 4x unrolled, all loads hoisted ahead of the uncached stores
void nrv_mv_mmio_u4(const int8_t *W, const int8_t *x, const int32_t *bias,
                    int32_t x_zp, int M, int K, int32_t *acc)
{
    const uint32_t *xw = (const uint32_t *)x;
    int K4 = K >> 2;
    DOT4_OFF = (uint32_t)(-x_zp);
    for (int i = 0; i < M; i++) {
        const uint32_t *ww = (const uint32_t *)(W + i * K);
        DOT4_ACC = (uint32_t)bias[i];
        volatile uint32_t *base = (volatile uint32_t *)NRV_DOT4_BASE;
        for (int k = 0; k < K4; k += 4) {
            uint32_t x0, x1, x2, x3, w0, w1, w2, w3;
            __asm__ volatile (
                "lw %[x0],  0(%[xp])\n\t" "lw %[w0],  0(%[wp])\n\t"
                "lw %[x1],  4(%[xp])\n\t" "lw %[w1],  4(%[wp])\n\t"
                "lw %[x2],  8(%[xp])\n\t" "lw %[w2],  8(%[wp])\n\t"
                "lw %[x3], 12(%[xp])\n\t" "lw %[w3], 12(%[wp])\n\t"
                "sw %[x0], 0(%[b])\n\t" "sw %[w0], 4(%[b])\n\t"
                "sw %[x1], 0(%[b])\n\t" "sw %[w1], 4(%[b])\n\t"
                "sw %[x2], 0(%[b])\n\t" "sw %[w2], 4(%[b])\n\t"
                "sw %[x3], 0(%[b])\n\t" "sw %[w3], 4(%[b])\n\t"
                : [x0] "=&r"(x0), [x1] "=&r"(x1), [x2] "=&r"(x2), [x3] "=&r"(x3),
                  [w0] "=&r"(w0), [w1] "=&r"(w1), [w2] "=&r"(w2), [w3] "=&r"(w3)
                : [xp] "r"(xw + k), [wp] "r"(ww + k), [b] "r"(base)
                : "memory");
        }
        acc[i] = (int32_t)DOT4_ACC;
    }
}
#endif

// ---------------------------------------------------------------------------
// (c) tight coupling: CFU custom instruction (opcode custom-0, funct3 = op)
// ---------------------------------------------------------------------------
#ifdef NRV_HAS_CFU
#define CFU_OP(f3, a, b) ({ uint32_t _r;                                        \
    __asm__ volatile (".insn r 0x0B, " #f3 ", 0, %0, %1, %2"                   \
                      : "=r"(_r) : "r"((uint32_t)(a)), "r"((uint32_t)(b)));     \
    _r; })
#define CFU_MAC(a, b)    CFU_OP(0, a, b)
#define CFU_CLRMAC(a, b) CFU_OP(1, a, b)
#define CFU_READ()       CFU_OP(2, 0, 0)
#define CFU_SETACC(v)    CFU_OP(3, v, 0)
#define CFU_SETOFF(v)    CFU_OP(4, v, 0)

void nrv_mv_cfu(const int8_t *W, const int8_t *x, const int32_t *bias,
                int32_t x_zp, int M, int K, int32_t *acc)
{
    const uint32_t *xw = (const uint32_t *)x;
    int K4 = K >> 2;
    (void)CFU_SETOFF(-x_zp);
    for (int i = 0; i < M; i++) {
        const uint32_t *ww = (const uint32_t *)(W + i * K);
        uint32_t r = CFU_SETACC(bias[i]);
        for (int k = 0; k < K4; k++)
            r = CFU_MAC(xw[k], ww[k]);
        acc[i] = (int32_t)r;
    }
}

// 4x unrolled, loads hoisted so no CFU op waits on a just-issued load
void nrv_mv_cfu_u4(const int8_t *W, const int8_t *x, const int32_t *bias,
                   int32_t x_zp, int M, int K, int32_t *acc)
{
    const uint32_t *xw = (const uint32_t *)x;
    int K4 = K >> 2;
    (void)CFU_SETOFF(-x_zp);
    for (int i = 0; i < M; i++) {
        const uint32_t *ww = (const uint32_t *)(W + i * K);
        uint32_t r = CFU_SETACC(bias[i]);
        for (int k = 0; k < K4; k += 4) {
            // One asm block so GCC cannot re-interleave each load with its use
            // (VexRiscv has a load-use bubble; GCC's default RV32 tuning ignores it).
            uint32_t x0, x1, x2, x3, w0, w1, w2, w3;
            __asm__ volatile (
                "lw %[x0],  0(%[xp])\n\t" "lw %[w0],  0(%[wp])\n\t"
                "lw %[x1],  4(%[xp])\n\t" "lw %[w1],  4(%[wp])\n\t"
                "lw %[x2],  8(%[xp])\n\t" "lw %[w2],  8(%[wp])\n\t"
                "lw %[x3], 12(%[xp])\n\t" "lw %[w3], 12(%[wp])\n\t"
                ".insn r 0x0B, 0, 0, %[r], %[x0], %[w0]\n\t"
                ".insn r 0x0B, 0, 0, %[r], %[x1], %[w1]\n\t"
                ".insn r 0x0B, 0, 0, %[r], %[x2], %[w2]\n\t"
                ".insn r 0x0B, 0, 0, %[r], %[x3], %[w3]\n\t"
                : [r] "=&r"(r), [x0] "=&r"(x0), [x1] "=&r"(x1), [x2] "=&r"(x2), [x3] "=&r"(x3),
                  [w0] "=&r"(w0), [w1] "=&r"(w1), [w2] "=&r"(w2), [w3] "=&r"(w3)
                : [xp] "r"(xw + k), [wp] "r"(ww + k)
                : "memory");
        }
        acc[i] = (int32_t)r;
    }
}
#endif

// ---------------------------------------------------------------------------
// (d) student's own NPU: rtl/axi4_npu_slave.v (4x4 INT8 tile, AXI4, via
//     LiteX Wishbone->AXI bridge). Coarse-grained: one command = one 4x4 GEMV.
//     No zero-point support in that RTL, so the x_zp term is folded into a
//     weight-static row-sum correction (gemmlowp style): rowcorr[i] =
//     -x_zp * sum_k W[i][k], computed once at model load (not timed).
// ---------------------------------------------------------------------------
#ifdef NRV_NPU_BASE
#define NPU_REG(off) (*(volatile uint32_t *)(NRV_NPU_BASE + (off)))
#define NPU_CTRL   NPU_REG(0x800)
#define NPU_STATUS NPU_REG(0x804)

void nrv_npu_rowcorr(const int8_t *W, int32_t x_zp, int M, int K, int32_t *rowcorr)
{
    for (int i = 0; i < M; i++) {
        int32_t s = 0;
        for (int k = 0; k < K; k++) s += W[i * K + k];
        rowcorr[i] = -x_zp * s;
    }
}

void nrv_mv_npu(const int8_t *W, const int8_t *x, const int32_t *bias,
                const int32_t *rowcorr, int M, int K, int32_t *acc)
{
    const uint32_t *xw = (const uint32_t *)x;
    for (int i0 = 0; i0 < M; i0 += 4) {
        int32_t a0 = bias[i0 + 0] + rowcorr[i0 + 0];
        int32_t a1 = bias[i0 + 1] + rowcorr[i0 + 1];
        int32_t a2 = bias[i0 + 2] + rowcorr[i0 + 2];
        int32_t a3 = bias[i0 + 3] + rowcorr[i0 + 3];
        for (int k0 = 0; k0 < K; k0 += 4) {
            // weights tile: row r -> word r (bytes = W[i0+r][k0..k0+3])
            NPU_REG(0x00) = *(const uint32_t *)(W + (i0 + 0) * K + k0);
            NPU_REG(0x04) = *(const uint32_t *)(W + (i0 + 1) * K + k0);
            NPU_REG(0x08) = *(const uint32_t *)(W + (i0 + 2) * K + k0);
            NPU_REG(0x0C) = *(const uint32_t *)(W + (i0 + 3) * K + k0);
            NPU_REG(0x10) = xw[k0 >> 2];
            NPU_CTRL = 0x1;                       // buffer A, no bias, no act, start
            while (NPU_STATUS & 0x1) ;            // wait queue empty
            a0 += (int32_t)NPU_REG(0x24);
            a1 += (int32_t)NPU_REG(0x28);
            a2 += (int32_t)NPU_REG(0x2C);
            a3 += (int32_t)NPU_REG(0x30);
        }
        acc[i0 + 0] = a0; acc[i0 + 1] = a1; acc[i0 + 2] = a2; acc[i0 + 3] = a3;
    }
}
#endif
