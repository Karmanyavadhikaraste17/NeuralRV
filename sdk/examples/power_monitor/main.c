/**
 * power_monitor - INA226 power sampling streamed as CSV for tools/energy/ina226_logger.py.
 *
 * Level-2 energy measurement (docs/ENERGY_METHOD.md). The INA226 (0x40, soft I2C on
 * GPIO16/17) sits in series with the supply being measured. A timer interrupt samples
 * SHUNT + BUS every SAMPLE_US into a RAM buffer, so sampling continues while the CPU
 * is busy and nothing is printed during the measurement (UART traffic would distort it).
 *
 * MODE 0 (stream): sample forever, dump every BUF samples (external target, or the
 *        board's idle power).
 * MODE 1 (self, default): NEVENTS times: IDLE_MS of WFI sleep (phase 0), then an
 *        "inference" (phase 1) = WORK_CYCLES of CPU work (stand-in for the model; replace
 *        work() by your model call), with start/end timestamps. The logger subtracts the
 *        idle power from the active power: E_inf = (P_active - P_idle) * t_inf.
 *
 * Output (115200 8N1):
 *   NRVPWR,v1,clk_hz=<f>,shunt_mohm=<R>,sample_us=<T>,mode=<m>
 *   S,<t_us>,<phase>,<bus_mV>,<shunt_uV>,<current_uA>,<power_uW>     one per sample
 *   E,<n>,<t_start_us>,<t_end_us>,<cycles>                           one per inference
 *   END,<samples>,<events>
 */
#include <stdio.h>
#include <neuralrv.h>

#ifndef MODE
#define MODE 1
#endif
#ifndef SAMPLE_US
#define SAMPLE_US 1100          /* INA226 conversion time 1.1 ms (CONFIG 0x4127) */
#endif
#ifndef IDLE_MS
#define IDLE_MS 20
#endif
#ifndef WORK_CYCLES
#define WORK_CYCLES 500000u     /* 20 ms @ 25 MHz */
#endif
#ifndef NEVENTS
#define NEVENTS 10
#endif
#ifndef SHUNT_MOHM
#define SHUNT_MOHM 100
#endif
#ifndef BUF
#define BUF 512
#endif

typedef struct { uint32_t t_us; int16_t shunt_raw; uint16_t bus_raw; uint8_t phase; } smp_t;
static smp_t buf[BUF];
static volatile uint32_t nbuf, dropped;
static volatile uint8_t phase;
static struct { uint32_t t0, t1, cyc; } ev[NEVENTS > 0 ? NEVENTS : 1];
static nrv_i2c_t bus;
static nrv_ina_t ina;
static volatile uint32_t tick;

static void sample_isr(void)
{
    uint16_t sh, bv;
    tick = 1;
    if (nrv_i2c_read_reg16be(&bus, 0x40, 0x01, &sh) || nrv_i2c_read_reg16be(&bus, 0x40, 0x02, &bv))
        return;
    if (nbuf < BUF) {
        buf[nbuf].t_us = nrv_micros();
        buf[nbuf].shunt_raw = (int16_t)sh;
        buf[nbuf].bus_raw = bv;
        buf[nbuf].phase = phase;
        nbuf++;
    } else {
        dropped++;
    }
}

static void dump(void)
{
    for (uint32_t i = 0; i < nbuf; i++) {
        int32_t sh_uv = (buf[i].shunt_raw * 5) / 2, bus_mv = (int32_t)((buf[i].bus_raw * 5u) / 4u);
        int32_t i_ua = (int32_t)(((int64_t)sh_uv * 1000) / SHUNT_MOHM);
        int32_t p_uw = (int32_t)(((int64_t)i_ua * bus_mv) / 1000);
        printf("S,%lu,%u,%ld,%ld,%ld,%ld\n", (unsigned long)buf[i].t_us, buf[i].phase, (long)bus_mv,
               (long)sh_uv, (long)i_ua, (long)p_uw);
    }
}

static volatile uint32_t sink;
static void work(uint32_t cycles)
{
    uint32_t t0 = nrv_timer_now32(), x = 1;
    while ((uint32_t)(nrv_timer_now32() - t0) < cycles) { x = x * 1103515245u + 12345u; sink = x; }
}

int main(void)
{
    if (nrv_i2c_init(&bus, NRV_I2C_SCL_PIN, NRV_I2C_SDA_PIN, 400000) ||
        nrv_ina_init(&ina, &bus, 0x40, NRV_INA226, SHUNT_MOHM, 1000)) {
        printf("NRVPWR,error,no INA226 at 0x40\n");
        return 1;
    }
    nrv_pmu_clocks(0);                                    /* NPU/DMA/SEG7 off, hart 1 halted */
    printf("NRVPWR,v1,clk_hz=%lu,shunt_mohm=%d,sample_us=%d,mode=%d\n", (unsigned long)NRV_CLK_HZ,
           SHUNT_MOHM, SAMPLE_US, MODE);
    uint32_t total = 0;
    nrv_timer_periodic(SAMPLE_US, sample_isr);
#if MODE == 0
    for (;;) {
        while (nbuf < BUF) { tick = 0; nrv_sleep_until(&tick); }
        nrv_timer_periodic(0, 0);
        dump();
        total += nbuf;
        nbuf = 0;
        nrv_timer_periodic(SAMPLE_US, sample_isr);
    }
#else
    for (int e = 0; e < NEVENTS; e++) {
        phase = 0;
        uint32_t t_end = nrv_micros() + IDLE_MS * 1000u;
        while ((int32_t)(nrv_micros() - t_end) < 0) { tick = 0; nrv_sleep_until(&tick); }
        phase = 1;
        ev[e].t0 = nrv_micros();
        uint32_t c0 = nrv_timer_now32();
        work(WORK_CYCLES);                                /* <- the inference under test */
        ev[e].cyc = nrv_timer_now32() - c0;
        ev[e].t1 = nrv_micros();
    }
    phase = 0;
    nrv_timer_periodic(0, 0);
    dump();
    total = nbuf;
    for (int e = 0; e < NEVENTS; e++)
        printf("E,%d,%lu,%lu,%lu\n", e, (unsigned long)ev[e].t0, (unsigned long)ev[e].t1, (unsigned long)ev[e].cyc);
    printf("END,%lu,%d,dropped=%lu\n", (unsigned long)total, NEVENTS, (unsigned long)dropped);
#endif
    return 0;
}
