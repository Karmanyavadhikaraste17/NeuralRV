/*
 * irq_stress - timer interrupts at several rates during CPU, array and DMA work.
 * Every result is compared with the one computed without interrupts; prints "IRQ STRESS PASSED".
 *
 *   APP_CFLAGS=-DNRV_NO_MRET_PAD   tests the CPU itself: crt0.S then puts an instruction behind MRET that destroys t0
 *
 * Faults of the RTL before 25 Dec 2026 that this program shows:
 *   - the instruction behind MRET was executed after every trap return (docs/RTL_FIXES.md G1)
 *   - the timer access of the handler hung for ever when it met the start of a DMA row (G5): wide(), copies()
 */
#include <neuralrv.h>
#include <nrv_print.h>
#include <nrv.h>

static int8_t  A[24][48], B[48][24], h[32], M[8][256], x[256];
static int16_t audio[256];
static int32_t C[24][24], y[224], z[8];
static uint32_t from[96], to[96];

static void product(void)
{
    #pragma nrv
    for (int i = 0; i < 24; i++)
        for (int j = 0; j < 24; j++) {
            int s = 0;
            for (int k = 0; k < 48; k++) s += A[i][k] * B[k][j];
            C[i][j] = s;
        }
}

static void filter(void)
{
    #pragma nrv
    for (int n = 0; n < 224; n++) {
        int s = 0;
        for (int t = 0; t < 32; t++) s += h[t] * audio[n + t];
        y[n] = s / 7 + s % 5;                       /* the divider, interrupted too */
    }
}

static int copies(void)                             /* the driver polls the timer while the DMA runs */
{
    int bad = 0;
    for (uint32_t words = 1; words <= 8; words += 3)
        for (uint32_t rows = 1; rows <= 12; rows++)
            bad += nrv_dma_copy2d(to, from, words, rows, 4 * words, 4 * words) != 0;
    return bad;
}

static volatile uint32_t irqs;
static void isr(void) { irqs++; }

static uint32_t sum(uint32_t s, const void *p, uint32_t n)
{
    for (const uint8_t *b = p; n; n--) s = s * 31 + *b++;
    return s;
}

static uint32_t once(void)
{
    for (int i = 0; i < 24; i++) for (int j = 0; j < 24; j++) C[i][j] = -1;
    for (int i = 0; i < 224; i++) y[i] = -1;
    for (int i = 0; i < 8; i++) z[i] = -1;
    product();
    filter();
    nrv_matvec(z, M, x, 8, 256);                    /* long rows: weights by DMA */
    return sum(sum(sum(1, C, sizeof C), y, sizeof y), z, sizeof z) + (uint32_t)copies();
}

int main(void)
{
    static const uint16_t period[] = { 997, 211, 101, 53, 31 };       /* microseconds */
    int bad = 0;
    for (int i = 0; i < 24; i++)
        for (int k = 0; k < 48; k++) { A[i][k] = (int8_t)(i * 7 - k * 3); B[k][i] = (int8_t)(k * 11 + i); }
    for (int i = 0; i < 32; i++) h[i] = (int8_t)(90 - 5 * i);
    for (int i = 0; i < 256; i++) { audio[i] = (int16_t)(i * 4663); x[i] = (int8_t)(i * 5 + 1); }
    for (int i = 0; i < 8; i++) for (int k = 0; k < 256; k++) M[i][k] = (int8_t)(i * 7 - k * 3);
    once();
    uint32_t want = once();
    for (unsigned p = 0; p < sizeof period / sizeof period[0]; p++) {
        irqs = 0;
        nrv_timer_periodic(period[p], isr);
        int wrong = 0;
        for (int r = 0; r < 3; r++) wrong += once() != want;
        nrv_timer_periodic(0, 0);
        nrv_print("period "); nrv_print_u32(period[p], 3); nrv_print(" us: "); nrv_print_u32(irqs, 5);
        nrv_print(" interrupts, wrong results "); nrv_print_int(wrong); nrv_print("\n");
        bad += wrong + (irqs == 0);
    }
    nrv_print("checksum "); nrv_print_u32(want, 1);
    nrv_print(bad ? "\nIRQ STRESS FAILED\n" : "\nIRQ STRESS PASSED\n");
    return bad;
}
