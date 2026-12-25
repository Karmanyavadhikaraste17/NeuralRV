/*
 * nrv_guards - the program shares the DMA, the array memories and buffers with libnrv, and starts a timer from its
 * own callback. Each case returned "ok" with wrong numbers, or nested handlers without end, before 25 Dec 2026.
 * Two builds because of the 32 KB program memory: PART=1 (default) and -DPART=2 (float matrix).
 */
#include <neuralrv.h>
#include <nrv_print.h>
#include <nrv.h>
#include <nrv_vmm.h>

#ifndef PART
#define PART 1
#endif

static int8_t   x[256];
static int32_t  y[16];
#if PART == 1
static int8_t   A[8][256], K[16][64];
static uint32_t from[256], to[256];
#else
static float    fa[16 * 64], fx[64], fy[16];
static uint32_t scratch[400];
#endif
static int      bad;

static void check(const char *name, int rc, const int8_t *w, int m, int k)
{
    int wrong = rc < 0;
    for (int i = 0; i < m; i++) {
        int32_t s = 0;
        for (int l = 0; l < k; l++) s += w[i * k + l] * x[l];
        wrong += s != y[i];
        y[i] = -1;
    }
    nrv_print(wrong ? "FAIL " : "ok   "); nrv_print(name); nrv_print("\n");
    bad += wrong != 0;
}

#if PART == 1
static volatile uint32_t calls, deepest;
static void again(void)                             /* re-arms itself and runs longer than its period */
{
    if (nrv_irq_nesting > deepest) deepest = nrv_irq_nesting;
    if (++calls < 6) nrv_timer_periodic(20, again); else nrv_timer_periodic(0, 0);
    nrv_delay_us(60);
}
#endif

int main(void)
{
    for (int k = 0; k < 256; k++) x[k] = (int8_t)(k * 5 + 1);

#if PART == 1
    for (int i = 0; i < 8; i++) for (int k = 0; k < 256; k++) A[i][k] = (int8_t)(i * 7 - k * 3);
    for (int i = 0; i < 16; i++) for (int k = 0; k < 64; k++) K[i][k] = (int8_t)(i * 5 + k * 3);
    for (int k = 0; k < 256; k++) from[k] = (uint32_t)k;
    nrv_matvec(y, A, x, 8, 256);
    check("matrix sent by DMA", nrv_matvec(y, A, x, 8, 256), &A[0][0], 8, 256);
    NRV_DMA_SRC_STRIDE = 0; NRV_DMA_DST_STRIDE = 0; NRV_DMA_ROW_COUNT = 40;
    NRV_DMA_START(from, to, NRV_DMA_CFG(255, 0));   /* a long transfer of the program itself */
    check("own DMA transfer still running", nrv_matvec(y, A, x, 8, 256), &A[0][0], 8, 256);
    NRV_DMA_WAIT();                                 /* hung: the transfer of libnrv has no interrupt enable */

    nrv_keep(K, sizeof K);
    for (int i = 0; i < 3; i++) nrv_matvec(y, K, x, 16, 64);
    check("kept matrix", nrv_matvec(y, K, x, 16, 64), &K[0][0], 16, 64);
    nrv_vmm_write_wmem(0, from, 16);
    check("weight memory written by the program", nrv_matvec(y, K, x, 16, 64), &K[0][0], 16, 64);
    nrv_unkeep(K);
#else

    nrv_fmat_t M;
    for (int i = 0; i < 16 * 64; i++) fa[i] = (float)(i % 13) - 6;
    for (int i = 0; i < 64; i++) fx[i] = (float)i;
    nrv_fmat_init(&M, fa, 16, 64, scratch);
    nrv_fmatvec(&M, fy, fx);
    int8_t *w = (int8_t *)scratch + 128;
    for (int f = 0; f < 4; f++) {
        for (int i = 0; i < 12 * 64; i++) w[i] = (int8_t)(i * (3 + f) + f);
        check("buffer of a float matrix used again", nrv_matvec(y, w, x, 12, 64), w, 12, 64);
    }
#endif

#if PART == 1

    /* the UART handler is the only one for UART, NPU and DMA: a finished array job must not interrupt for ever */
    nrv_uart_rx_irq_enable();
    nrv_irq_ext_enable(NRV_IRQ_SRC_UART | NRV_IRQ_SRC_NPU);
    for (int round = 0; round < 2; round++) {
        uint32_t before = nrv_irq_count;
        nrv_irq_ext_unpark();
        NRV_VMM_REG(NRV_KT) = 1;
        NRV_VMM_REG(NRV_CTRL) = NRV_CTRL_START | NRV_CTRL_CLEAR_ACC | NRV_CTRL_IRQ_EN;
        nrv_delay_us(200);
        uint32_t taken = nrv_irq_count - before;
        nrv_print("array interrupts with the UART handler "); nrv_print_u32(taken, 1); nrv_print("\n");
        bad += taken != 1;
        NRV_VMM_REG(NRV_CTRL) = 0;
    }
    /* the same for the DMA: sleep until a copy is done, twice */
    nrv_irq_ext_enable(NRV_IRQ_SRC_UART | NRV_IRQ_SRC_DMA);
    for (int round = 0; round < 2; round++) {
        uint32_t before = nrv_irq_count;
        nrv_irq_ext_unpark();
        NRV_DMA_ROW_COUNT = 1;
        NRV_DMA_START(from, to, NRV_DMA_CFG(200, 0));
        nrv_delay_us(100);
        uint32_t taken = nrv_irq_count - before;
        nrv_print("copy interrupts with the UART handler "); nrv_print_u32(taken, 1); nrv_print("\n");
        bad += taken != 1;
        NRV_DMA_STATUS = NRV_DMA_STATUS_DONE_Msk;
    }
    nrv_uart_rx_irq_disable();

    nrv_timer_periodic(20, again);
    uint32_t t0 = nrv_micros();
    while (calls < 6 && nrv_micros() - t0 < 5000) { }
    nrv_print("timer callback calls "); nrv_print_u32(calls, 1); nrv_print(", nesting "); nrv_print_u32(deepest, 1); nrv_print("\n");
    bad += calls != 6 || deepest != 1;
#endif
    nrv_print(bad ? "NRV GUARDS FAILED\n" : "NRV GUARDS PASSED\n");
    return bad;
}
