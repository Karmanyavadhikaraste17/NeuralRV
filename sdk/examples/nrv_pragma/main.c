/*
 * nrv_pragma - plain C loops on the systolic array, without a single library call.
 *
 *   make -C sdk APP=examples/nrv_pragma NRVCC=0 sim    the loops as they are
 *   make -C sdk APP=examples/nrv_pragma sim            the same file; the marked loops may use the array
 *
 * (NRV_NPU_V2=1 in the environment builds the simulated chip with the array.) Both programs print the
 * same checksums. During the build, nrvcc says for every marked loop what it did, or why it did not.
 */
#include <neuralrv.h>
#include <nrv_print.h>

static int8_t  A[24][48], B[48][24], w[16][3][3][4], h8[48], tilt[16];
static uint8_t image[12][12][4];
static int16_t audio[448], h[48];
static int32_t C[24][24];
static int16_t y[400];
static int8_t  maps[10][10][16];

static void product(void)                           /* matrix product */
{
    #pragma nrv
    for (int i = 0; i < 24; i++)
        for (int j = 0; j < 24; j++) {
            int s = 0;
            for (int k = 0; k < 48; k++)
                s += A[i][k] * B[k][j];
            C[i][j] = s;
        }
}

static int16_t saturate(int v) { return (int16_t)(v > 32767 ? 32767 : v < -32768 ? -32768 : v); }

static void equaliser(void)                         /* FIR filter: 8-bit coefficients, 16-bit audio */
{
    #pragma nrv
    for (int n = 0; n < 400; n++) {
        int acc = 64;
        for (int t = 0; t < 48; t++)
            acc += h8[t] * audio[n + 47 - t];
        y[n] = saturate(acc >> 7);
    }
}

static void features(void)                          /* CNN layer: 16 filters, bias, scaling, clamping */
{
    #pragma nrv
    for (int r = 0; r < 10; r++)
        for (int c = 0; c < 10; c++)
            for (int f = 0; f < 16; f++) {
                int acc = tilt[f] * 16;
                for (int i = 0; i < 3; i++)
                    for (int j = 0; j < 3; j++)
                        for (int k = 0; k < 4; k++)
                            acc += w[f][i][j][k] * image[r + i][c + j][k];
                acc = acc * 45 >> 14;
                maps[r][c][f] = (int8_t)(acc > 127 ? 127 : acc < 0 ? 0 : acc);
            }
}

static int32_t recursive[400];
static void iir(void)                               /* feedback: every output needs the one before */
{
    #pragma nrv
    for (int n = 2; n < 400; n++) {
        int acc = audio[n];
        for (int t = 1; t <= 2; t++)
            acc += h[t] * recursive[n - t];
        recursive[n] = acc >> 15;
    }
}

static uint32_t cycles(void) { uint32_t c; __asm__ volatile("fence\n csrr %0, mcycle" : "=r"(c) :: "memory"); return c; }
static uint32_t checksum(const void *p, uint32_t n)
{
    uint32_t s = 1;
    for (const uint8_t *b = p; n; n--) s = s * 31 + *b++;
    return s;
}
static void measure(const char *name, void (*work)(void), const void *out, uint32_t bytes)
{
    uint32_t t = 0;
    for (int i = 0; i < 2; i++) { t = cycles(); work(); t = cycles() - t; }
    nrv_print(name); nrv_print_u32(t, 9); nrv_print(" cycles, checksum "); nrv_print_u32(checksum(out, bytes), 10); nrv_print("\n");
}

int main(void)
{
    for (int i = 0; i < 24; i++)
        for (int k = 0; k < 48; k++) { A[i][k] = (int8_t)(i * 7 - k * 3); B[k][i] = (int8_t)(k * 11 + i); }
    for (unsigned i = 0; i < sizeof w; i++) ((int8_t *)w)[i] = (int8_t)(i * 29 - 40);
    for (unsigned i = 0; i < sizeof image; i++) ((uint8_t *)image)[i] = (uint8_t)(i * 13);
    for (int i = 0; i < 448; i++) audio[i] = (int16_t)(i * 4663);
    for (int i = 0; i < 48; i++) { h[i] = (int16_t)(3000 - 170 * i); h8[i] = (int8_t)(90 - 4 * i); }
    for (int i = 0; i < 16; i++) tilt[i] = (int8_t)(i * 9 - 60);

    measure("matrix product ", product, C, sizeof C);
    measure("equaliser      ", equaliser, y, sizeof y);
    measure("CNN layer      ", features, maps, sizeof maps);
    measure("IIR filter     ", iir, recursive, sizeof recursive);
    nrv_print("NRV PRAGMA DONE\n");
    return 0;
}
