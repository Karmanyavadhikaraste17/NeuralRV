/*
 * soc_smoke.c - self-checking SoC regression firmware (simulation only).
 *
 * Runs on hart 0 of soc_top_pipeline. Checks:
 *   T1  RV32IM ALU / MUL / DIV / byte+half loads/stores
 * Slot 4 may hold the legacy array or the NPU v2 (NRV_NPU_V2); T2, T3, T4, T6 run the same sums on the one that is there.
 *   T2  NPU 4x4 GEMV, buffer A, signed non-uniform data, no bias/act
 *   T3  NPU 4x4 GEMV, buffer B, with bias + ReLU
 *   T4  NPU back-to-back commands (A then B), checks both results
 *   T5  DMA engine (MMIO @0x8000_6000): copy 8 words DMEM -> DMEM
 *   T6  Cycle measurement: 16x16 INT8 GEMV, software vs NPU (tiled 4x4)
 *   T7  CSR: mhartid == 0, mcycle/minstret increase
 *   T8  bus map: stub slaves, DECERR (no hang), DMA cfg readback, timer, 7-seg
 *   T9  data-movement cost: 64 MMIO writes/reads, 64 cached DMEM reads, 64-word DMA
 * Results are written to a mailbox at 0x2000_3F00 which the testbench
 * prints; GPIO_OUT = 0xF on pass, 0xA on fail. Finally prints "NRV OK\n"
 * or "NRV FAIL\n" on the UART.
 */
#include <stdint.h>

#define REG32(a) (*(volatile uint32_t *)(uintptr_t)(a))

#define GPIO_BASE   0x80000000u
#define UART_BASE   0x80001000u
#define NPU_BASE    0x80003000u
#define DMA_BASE    0x80006000u

#define GPIO_DIR    REG32(GPIO_BASE + 0x0)
#define GPIO_OUT    REG32(GPIO_BASE + 0x4)
#define UART_TX     REG32(UART_BASE + 0x0)
#define UART_STAT   REG32(UART_BASE + 0x8)

#define NPU_BUF(b)        (NPU_BASE + ((uint32_t)(b) << 10))
#define NPU_W(b, r)       REG32(NPU_BUF(b) + ((uint32_t)(r) << 2))
#define NPU_ACT(b)        REG32(NPU_BUF(b) + 0x10)
#define NPU_BIAS(b, c)    REG32(NPU_BUF(b) + 0x14 + ((uint32_t)(c) << 2))
#define NPU_OUT(b, c)     REG32(NPU_BUF(b) + 0x24 + ((uint32_t)(c) << 2))
#define NPU_CTRL          REG32(NPU_BASE + 0x800)
#define NPU_STATUS        REG32(NPU_BASE + 0x804)
#define NPU_PERF_ACT_LO   REG32(NPU_BASE + 0x810)

/* NPU v2 (sdk/include/nrv_vmm_regs.h). "Buffer" b is word 4*b of its weight memory and word b of its input memory. */
#define V2_ID        0x4E525632u
#define V2_CTRL      REG32(NPU_BASE + 0x008)
#define V2_STATUS    REG32(NPU_BASE + 0x00C)
#define V2_ROWEN     REG32(NPU_BASE + 0x010)
#define V2_KT        REG32(NPU_BASE + 0x014)
#define V2_WBASE     REG32(NPU_BASE + 0x018)
#define V2_XBASE     REG32(NPU_BASE + 0x020)
#define V2_SEQ_CYC   REG32(NPU_BASE + 0x080)
#define V2_ACC(r)    REG32(NPU_BASE + 0x100 + ((uint32_t)(r) << 2))
#define V2_WMEM(i)   REG32(NPU_BASE + 0x400 + ((uint32_t)(i) << 2))
#define V2_XMEM(i)   REG32(NPU_BASE + 0x800 + ((uint32_t)(i) << 2))

#define NPU_START   (1u << 0)
#define NPU_BUFSEL  (1u << 1)
#define NPU_BIAS_EN (1u << 2)
#define NPU_RELU    (1u << 3)   /* act_type[4:3] = 01 */

#define DMA_CTRL    REG32(DMA_BASE + 0x00)
#define DMA_STATUS  REG32(DMA_BASE + 0x04)
#define DMA_SRC     REG32(DMA_BASE + 0x08)
#define DMA_DST     REG32(DMA_BASE + 0x0C)
#define DMA_LEN     REG32(DMA_BASE + 0x10)
#define DMA_CFG     REG32(DMA_BASE + 0x18)

#define MBOX ((volatile uint32_t *)0x20003F00u)
enum { MB_MAGIC, MB_FAILS, MB_FAILMASK, MB_SW_CYC, MB_NPU_CYC, MB_NPU_ACTIVE,
       MB_SW_INSTR, MB_NPU_INSTR, MB_T2_OUT0, MB_HARTID, MB_DMA_STATUS, MB_FIRST_FAIL,
       MB_NCHECKS, MB_MMIO_WR64, MB_MMIO_RD64, MB_DMA64, MB_DMEM_RD64, MB_LAST };

static inline uint32_t rdcycle(void)   { uint32_t v; __asm__ volatile("csrr %0, mcycle"   : "=r"(v)); return v; }
static inline uint32_t rdinstret(void) { uint32_t v; __asm__ volatile("csrr %0, minstret" : "=r"(v)); return v; }
static inline uint32_t rdhartid(void)  { uint32_t v; __asm__ volatile("csrr %0, mhartid"  : "=r"(v)); return v; }

static uint32_t fails, failmask, nchecks, first_fail;
static void check(int test, int cond) {
    nchecks++;
    if (!cond) { fails++; failmask |= 1u << test; if (!first_fail) first_fail = nchecks; }
}

static void uart_puts(const char *s) {
    while (*s) {
        while (UART_STAT & (1u << 3)) { }   /* TX FIFO full */
        UART_TX = (uint8_t)*s++;
    }
}

static uint32_t pack4(int8_t a, int8_t b, int8_t c, int8_t d) {
    return (uint32_t)(uint8_t)a | ((uint32_t)(uint8_t)b << 8) |
           ((uint32_t)(uint8_t)c << 16) | ((uint32_t)(uint8_t)d << 24);
}

static int v2;                 /* 1: slot 4 is the NPU v2 */

static uint32_t npu_active(void) { return v2 ? V2_SEQ_CYC : NPU_PERF_ACT_LO; }

/* Software reference: y[r] = sum_c W[r][c]*x[c] (+bias, ReLU) */
static void ref4(const int8_t W[4][4], const int8_t x[4], const int32_t *b, int relu, int32_t y[4]) {
    for (int r = 0; r < 4; r++) {
        int32_t acc = b ? b[r] : 0;
        for (int c = 0; c < 4; c++) acc += (int32_t)W[r][c] * x[c];
        if (relu && acc < 0) acc = 0;
        y[r] = acc;
    }
}

static void npu_load(int buf, const int8_t W[4][4], const int8_t x[4], const int32_t *b) {
    for (int r = 0; r < 4; r++) {
        uint32_t w = pack4(W[r][0], W[r][1], W[r][2], W[r][3]);
        if (v2) V2_WMEM(4 * buf + r) = w; else NPU_W(buf, r) = w;
    }
    uint32_t xw = pack4(x[0], x[1], x[2], x[3]);
    if (v2) { V2_XMEM(buf) = xw; return; }
    NPU_ACT(buf) = xw;
    for (int c = 0; c < 4; c++) NPU_BIAS(buf, c) = b ? (uint32_t)b[c] : 0u;
}

/* v2 keeps one result: start and read follow each other; bias and ReLU belong to its 8-bit output path, so they are added here */
static void npu_start(int buf, int bias, int relu) {
    if (!v2) {
        NPU_CTRL = NPU_START | (buf ? NPU_BUFSEL : 0) | (bias ? NPU_BIAS_EN : 0) | (relu ? NPU_RELU : 0);
        return;
    }
    V2_STATUS = 2u;                    /* clear DONE */
    V2_ROWEN = 0xF; V2_KT = 1; V2_WBASE = 4u * (uint32_t)buf; V2_XBASE = (uint32_t)buf;
    V2_CTRL = 3u;                      /* START, clear the accumulators, W8A8 */
}

static void npu_result(int buf, const int32_t *b, int relu, int32_t y[4]) {
    if (v2) while (!(V2_STATUS & 2u)) { }
    else    while (NPU_STATUS & 1u) { }
    for (int r = 0; r < 4; r++) {
        int32_t a = (int32_t)(v2 ? V2_ACC(r) : NPU_OUT(buf, r));
        if (v2) { if (b) a += b[r]; if (relu && a < 0) a = 0; }
        y[r] = a;
    }
}

/* volatile so the compiler cannot constant-fold the ALU checks */
static volatile int32_t va = -123457, vb = 789, vc = 7;
static volatile uint8_t bytes[8] = {0x81, 0x7F, 0x00, 0xFF, 0x12, 0x34, 0x56, 0x78};

static int8_t  GW[16][16];
static int8_t  GX[16];
static int32_t GY_sw[16], GY_npu[16];

int main(void) {
    GPIO_DIR = 0xFFFFFFFFu;
    GPIO_OUT = 0x1;

    /* ---------------- T7: CSRs ---------------- */
    MBOX[MB_HARTID] = rdhartid();
    check(7, rdhartid() == 0);
    uint32_t c0 = rdcycle(), i0 = rdinstret();
    check(7, rdcycle() != c0);
    check(7, rdinstret() != i0);

    /* ---------------- T1: RV32IM ---------------- */
    int32_t a = va, b = vb, c = vc;
    check(1, a * b == -97407573);
    check(1, a / c == -17636);
    check(1, a % c == -5);
    check(1, (uint32_t)a / (uint32_t)c == 613549119u);
    check(1, (int32_t)(((int64_t)a * b) >> 32) == -1);           /* mulh */
    check(1, (a >> 3) == -15433 && ((uint32_t)a >> 28) == 0xFu);
    check(1, (int8_t)bytes[0] == -127 && bytes[3] == 0xFF);
    {
        volatile uint16_t *h = (volatile uint16_t *)&bytes[4];
        check(1, h[0] == 0x3412 && h[1] == 0x7856);
        bytes[2] = 0xA5;
        check(1, bytes[2] == 0xA5 && bytes[1] == 0x7F && bytes[3] == 0xFF);
    }
    GPIO_OUT = 0x2;

    /* ---------------- T2: NPU buffer A ---------------- */
    static const int8_t W2[4][4] = {{1, -2, 3, -4}, {5, 6, -7, 8}, {-9, 10, 11, -12}, {127, -128, 64, -1}};
    static const int8_t X2[4] = {3, -1, 2, 7};
    int32_t ref[4], got[4];
    NPU_W(0, 0) = 0;                   /* a weight of the legacy array, the read-only ID of v2 */
    v2 = NPU_W(0, 0) == V2_ID;
    ref4(W2, X2, 0, 0, ref);
    npu_load(0, W2, X2, 0);
    npu_start(0, 0, 0);
    npu_result(0, 0, 0, got);
    for (int i = 0; i < 4; i++) check(2, got[i] == ref[i]);
    MBOX[MB_T2_OUT0] = (uint32_t)got[0];

    /* ---------------- T3: NPU buffer B, bias + ReLU ---------------- */
    static const int8_t W3[4][4] = {{-1, -1, -1, -1}, {2, 0, 0, 0}, {0, 3, 0, 0}, {10, -20, 30, -40}};
    static const int8_t X3[4] = {5, 6, -7, 8};
    static const int32_t B3[4] = {100, -50, 7, -1000};
    ref4(W3, X3, B3, 1, ref);
    npu_load(1, W3, X3, B3);
    npu_start(1, 1, 1);
    npu_result(1, B3, 1, got);
    for (int i = 0; i < 4; i++) check(3, got[i] == ref[i]);

    /* ---------------- T4: queued A then B (v2 has no queue: both loaded, then one after the other) ---------------- */
    {
        int32_t rA[4], rB[4], gA[4], gB[4];
        ref4(W3, X2, 0, 0, rA);
        ref4(W2, X3, B3, 0, rB);
        npu_load(0, W3, X2, 0);
        npu_load(1, W2, X3, B3);
        npu_start(0, 0, 0);
        if (v2) npu_result(0, 0, 0, gA);
        npu_start(1, 1, 0);
        npu_result(1, B3, 0, gB);
        if (!v2) npu_result(0, 0, 0, gA);
        for (int i = 0; i < 4; i++) { check(4, gA[i] == rA[i]); check(4, gB[i] == rB[i]); }
    }
    GPIO_OUT = 0x3;

    /* ---------------- T5: DMA DMEM -> DMEM ---------------- */
    {
        static volatile uint32_t src[8], dst[8];
        for (int i = 0; i < 8; i++) { src[i] = 0xC0DE0000u + (uint32_t)i * 0x1111u; dst[i] = 0; }
        DMA_SRC = (uint32_t)(uintptr_t)src;
        DMA_DST = (uint32_t)(uintptr_t)dst;
        DMA_LEN = 8;
        DMA_CFG = 8;          /* burst length 8, INCR */
        DMA_CTRL = 1;         /* start */
        uint32_t guard = 0;
        while (!(DMA_STATUS & 2u) && ++guard < 100000u) { }
        MBOX[MB_DMA_STATUS] = DMA_STATUS;
        check(5, (DMA_STATUS & 2u) != 0);
        for (int i = 0; i < 8; i++) check(5, dst[i] == src[i]);
        DMA_STATUS = 2u;      /* W1C done */
    }

    /* ---------------- T8: bus map sanity ---------------- */
    {
        check(8, REG32(0x90000000u) == 0xDEADBEEFu);         /* L2 stub (S8)      */
        check(8, REG32(0xD0000000u) == 0xDEADBEEFu);         /* MIPI stub (S12)   */
        check(8, REG32(0x70000000u) == 0u);                  /* unmapped: DECERR, must not hang */
        REG32(0x70000000u) = 0x1234u;                        /* unmapped write: must not hang  */
        DMA_SRC = 0x13572468u;
        check(8, DMA_SRC == 0x13572468u);                    /* DMA cfg reachable @0x8000_6000 */
        uint32_t m0 = REG32(0x80002000u);                    /* mtime lo          */
        for (volatile int d = 0; d < 10; d++) { }
        check(8, REG32(0x80002000u) != m0);
        REG32(0x80004000u) = 0x12345678u;                    /* 7-seg write       */
    }

    /* ---------------- T6: 16x16 GEMV, SW vs NPU ---------------- */
    for (int r = 0; r < 16; r++) {
        GX[r] = (int8_t)((r * 37 + 11) & 0xFF) >> 1;
        for (int k = 0; k < 16; k++) GW[r][k] = (int8_t)(((r * 16 + k) * 73 + 5) & 0xFF);
    }
    uint32_t t0 = rdcycle(), n0 = rdinstret();
    for (int r = 0; r < 16; r++) {
        int32_t acc = 0;
        for (int k = 0; k < 16; k++) acc += (int32_t)GW[r][k] * GX[k];
        GY_sw[r] = acc;
    }
    uint32_t t1 = rdcycle(), n1 = rdinstret();
    MBOX[MB_SW_CYC] = t1 - t0;
    MBOX[MB_SW_INSTR] = n1 - n0;

    uint32_t p0 = npu_active();
    t0 = rdcycle(); n0 = rdinstret();
    for (int rb = 0; !v2 && rb < 4; rb++) {
        int32_t acc[4] = {0, 0, 0, 0};
        for (int cb = 0; cb < 4; cb++) {
            int buf = cb & 1;
            for (int r = 0; r < 4; r++) {
                const int8_t *w = &GW[rb * 4 + r][cb * 4];
                NPU_W(buf, r) = pack4(w[0], w[1], w[2], w[3]);
            }
            NPU_ACT(buf) = pack4(GX[cb * 4], GX[cb * 4 + 1], GX[cb * 4 + 2], GX[cb * 4 + 3]);
            NPU_CTRL = NPU_START | (buf ? NPU_BUFSEL : 0);
            while (NPU_STATUS & 1u) { }
            for (int r = 0; r < 4; r++) acc[r] += (int32_t)NPU_OUT(buf, r);
        }
        for (int r = 0; r < 4; r++) GY_npu[rb * 4 + r] = acc[r];
    }
    if (v2) {                          /* one job of 4 steps per 4 rows, the inputs loaded once */
        V2_ROWEN = 0xF; V2_KT = 4; V2_WBASE = 0; V2_XBASE = 0;
        for (int cb = 0; cb < 4; cb++) V2_XMEM(cb) = pack4(GX[cb * 4], GX[cb * 4 + 1], GX[cb * 4 + 2], GX[cb * 4 + 3]);
        for (int rb = 0; rb < 4; rb++) {
            for (int cb = 0; cb < 4; cb++)
                for (int r = 0; r < 4; r++) {
                    const int8_t *w = &GW[rb * 4 + r][cb * 4];
                    V2_WMEM(4 * cb + r) = pack4(w[0], w[1], w[2], w[3]);
                }
            V2_STATUS = 2u;
            V2_CTRL = 3u;
            npu_result(0, 0, 0, &GY_npu[rb * 4]);
        }
    }
    t1 = rdcycle(); n1 = rdinstret();
    MBOX[MB_NPU_CYC] = t1 - t0;
    MBOX[MB_NPU_INSTR] = n1 - n0;
    MBOX[MB_NPU_ACTIVE] = npu_active() - p0;
    for (int r = 0; r < 16; r++) check(6, GY_npu[r] == GY_sw[r]);

    /* ---------------- T9: data-movement cost measurements ---------------- */
    {
        uint32_t t, acc = 0;
        t = rdcycle();
        for (int i = 0; i < 64; i++) REG32(NPU_BUF(1) + 0x100 + 4u * (uint32_t)i) = (uint32_t)i;
        MBOX[MB_MMIO_WR64] = rdcycle() - t;
        t = rdcycle();
        for (int i = 0; i < 64; i++) acc += REG32(NPU_BUF(1) + 0x100 + 4u * (uint32_t)i);
        MBOX[MB_MMIO_RD64] = rdcycle() - t;
        check(9, acc == 2016u);
        static volatile uint32_t blk[64];
        for (int i = 0; i < 64; i++) blk[i] = 0xB0000000u | (uint32_t)i;
        acc = 0;
        t = rdcycle();
        for (int i = 0; i < 64; i++) acc += blk[i];
        MBOX[MB_DMEM_RD64] = rdcycle() - t;
        /* DMA: 64 words DMEM -> NPU buffer B (+0x100) in one INCR burst */
        DMA_SRC = (uint32_t)(uintptr_t)blk;
        DMA_DST = NPU_BUF(1) + 0x100;
        DMA_LEN = 64;
        DMA_CFG = 64;
        t = rdcycle();
        DMA_CTRL = 1;
        while (!(DMA_STATUS & 2u)) { }
        MBOX[MB_DMA64] = rdcycle() - t;
        DMA_STATUS = 2u;
        check(9, REG32(NPU_BUF(1) + 0x100) == 0xB0000000u && REG32(NPU_BUF(1) + 0x1FC) == 0xB000003Fu);
    }

    /* ---------------- report ---------------- */
    MBOX[MB_FAILS] = fails;
    MBOX[MB_FAILMASK] = failmask;
    MBOX[MB_FIRST_FAIL] = first_fail;
    MBOX[MB_NCHECKS] = nchecks;
    MBOX[MB_MAGIC] = 0x600DCAFEu;
    uart_puts(fails ? "NRV FAIL\n" : "NRV OK\n");
    while (UART_STAT & 1u) { }
    GPIO_OUT = fails ? 0xA : 0xF;
    for (;;) { }
    return 0;
}
