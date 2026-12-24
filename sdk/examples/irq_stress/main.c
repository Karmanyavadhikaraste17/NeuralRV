/*
 * irq_stress - timer interrupts at several rates while C loops run (NRVCC=1: on the array).
 * Every result is compared with the one computed without interrupts; prints "IRQ STRESS PASSED".
 *
 * Found on 25 Dec 2026: the CPU executed the instruction behind MRET after every trap return and so
 * lost t0. Code that keeps a value in t0 (GCC's -msave-restore helpers, for one) then broke at random.
 * Fixed in rtl/cpu_core_pipeline.v; startup/crt0.S also pads MRET, for bitstreams built before that.
 * Build with -DNRV_NO_MRET_PAD to test the hardware fix alone.
 */
#include <neuralrv.h>
#include <nrv_print.h>

static int8_t  A[24][48], B[48][24], h[32];
static int16_t audio[256];
static int32_t C[24][24], y[224];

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

static volatile uint32_t irqs;
static void isr(void) { irqs++; }

static uint32_t sum(uint32_t s, const void *p, uint32_t n)
{
    for (const uint8_t *b = p; n; n--) s = s * 31 + *b++;
    return s;
}

static uint32_t once(void)
{
    for (int i = 0; i < 24 * 24; i++) C[0][i] = -1;
    for (int i = 0; i < 224; i++) y[i] = -1;
    product();
    filter();
    return sum(sum(1, C, sizeof C), y, sizeof y);
}

int main(void)
{
    static const uint16_t period[] = { 997, 211, 101, 53, 31 };       /* microseconds */
    int bad = 0;
    for (int i = 0; i < 24; i++)
        for (int k = 0; k < 48; k++) { A[i][k] = (int8_t)(i * 7 - k * 3); B[k][i] = (int8_t)(k * 11 + i); }
    for (int i = 0; i < 32; i++) h[i] = (int8_t)(90 - 5 * i);
    for (int i = 0; i < 256; i++) audio[i] = (int16_t)(i * 4663);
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
