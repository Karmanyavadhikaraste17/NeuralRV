/*
 * energy_bench - one workload, repeated between idle gaps, with a marker pin for an external power meter.
 *
 *   make -C sdk APP=examples/energy_bench NRVCC=0 APP_CFLAGS=-DJOB=1 flash-jtag    plain C
 *   make -C sdk APP=examples/energy_bench NRVCC=1 APP_CFLAGS=-DJOB=1 flash-jtag    the array
 *
 * JOB=1 matrix product, 2 equaliser (FIR), 3 CNN layer (the same loops as examples/nrv_pragma).
 * NRV_NPU_V2=1 builds for the chip with the array.
 *
 * The meter is a second, 3.3 V microcontroller (tools/energy/ina226_meter), so measuring does not keep
 * the measured CPU awake. Marker: GPIO16 (PIN_AB22 with NRV_BOARD_I2C in the Quartus project) is
 * released (high, through the meter's pull-up) while the work runs and pulled low while idle. Four pulses of
 * SYNC_MS first tell the meter that a measurement starts: during FPGA configuration the pin floats high.
 * No LED changes, because its power would count as energy of the work.
 * Each event is REPS runs of the job: divide the event energy by REPS.
 */
#include <neuralrv.h>
#include <nrv_print.h>

#ifndef JOB
#define JOB 1
#endif
#ifndef REPS
#define REPS 40
#endif
#ifndef NEVENTS
#define NEVENTS 10
#endif
#ifndef IDLE_MS
#define IDLE_MS 500
#endif
#ifndef SYNC_MS
#define SYNC_MS 10
#endif
#define MARK_PIN 16
#define SIM_PIN  5                                  /* not connected on the board; shows the marker in simulation logs */

static int8_t  A[24][48], B[48][24], w[16][3][3][4], h8[48], tilt[16];
static uint8_t image[12][12][4];
static int16_t audio[448], h[48];

#if JOB == 1
static int32_t C[24][24];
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
#elif JOB == 2
static int16_t saturate(int v) { return (int16_t)(v > 32767 ? 32767 : v < -32768 ? -32768 : v); }

static int16_t y[400];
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
#else
static int8_t  maps[10][10][16];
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
#endif

static uint32_t cycles(void) { uint32_t c; __asm__ volatile("fence\n csrr %0, mcycle" : "=r"(c) :: "memory"); return c; }

#if JOB == 1
#define WORK product
#define OUT  C
#elif JOB == 2
#define WORK equaliser
#define OUT  y
#else
#define WORK features
#define OUT  maps
#endif

static volatile uint32_t tick;
static void tick_isr(void) { tick = 1; }

static void idle(void)                              /* WFI, woken by a 1 ms timer */
{
    uint32_t end = nrv_micros() + IDLE_MS * 1000u;
    while ((int32_t)(nrv_micros() - end) < 0) { tick = 0; nrv_sleep_until(&tick); }
}

static void mark(int busy)
{
    nrv_gpio_mode(MARK_PIN, busy ? NRV_GPIO_INPUT : NRV_GPIO_OUTPUT);
    nrv_gpio_write(SIM_PIN, busy);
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

    nrv_gpio_mode(SIM_PIN, NRV_GPIO_OUTPUT);
    nrv_gpio_write(MARK_PIN, 0);                    /* open drain: the pin only ever pulls low */
    mark(0);
    WORK();                                         /* first call plans the loops; not measured */
    nrv_print("NRVBENCH job="); nrv_print_u32(JOB, 1); nrv_print(" reps="); nrv_print_u32(REPS, 1);
    nrv_print(" events="); nrv_print_u32(NEVENTS, 1); nrv_print("\n");
    nrv_uart_flush();
    for (int i = 0; i < 8; i++) { mark(!(i & 1)); nrv_delay_us(SYNC_MS * 1000u); }
    nrv_timer_periodic(1000, tick_isr);
    uint32_t t = 0;
    for (int e = 0; e < NEVENTS; e++) {
        idle();
        mark(1);
        t = cycles();
        for (int r = 0; r < REPS; r++) WORK();
        t = cycles() - t;
        mark(0);
    }
    idle();
    nrv_timer_periodic(0, 0);
    uint32_t s = 1;
    for (const uint8_t *b = (const uint8_t *)OUT; b < (const uint8_t *)OUT + sizeof OUT; b++) s = s * 31 + *b;
    nrv_print("cycles per event "); nrv_print_u32(t, 1); nrv_print(", checksum "); nrv_print_u32(s, 1);
    nrv_print("\nNRVBENCH DONE\n");
    return 0;
}
