/**
 * always_on_vibration - duty-cycled, always-on bearing-fault / vibration anomaly detection.
 *
 * Flagship application of NeuralRV (CWRU bearing data, 10 classes, class 0 = normal):
 *
 *   timer IRQ (SAMPLE_US) --wake--> read 1 sample from the ADXL345 (soft I2C) -> ring
 *   ... WFI between samples (PMU counts sleep / active cycles) ...
 *   window of 1024 samples complete -> front end (mean/RMS AGC, int8, scale 1/16)
 *   -> compiled 1-D CNN (models/vibration/build_cwru, nrvc + sw/nrv_nn)
 *   -> decision, alarm GPIO (LEDG0) if not "normal", per-window active/sleep cycles,
 *      duty cycle, optional INA226 power reading; then sleep GAP_MS until the next window.
 *
 * Builds (see app.mk):
 *   default      vibnet_cwru_s_w4 (INT4 weights) on the CPU
 *   CASCADE=1    vibnet_cwru_s_bp bit-plane cascade: cheap hi-plane pass -> margin ->
 *                EXIT / ESCALATE (lo plane, partial-sum reuse) / ACCEPT_CHEAP / SKIP from
 *                PMU.ENERGY_LEVEL and PMU.POLICY (CONTRACTS.md 5)
 *   CASCADE=1 VMM=1   bit-plane matvecs on the NPU v2.1 (backend_vmm.c; SoC with NRV_NPU_V2)
 *
 * Simulation (TEST_MODE=1, default when SIM_TEST is defined by sdk/sim/run_all.sh):
 *   the ADXL345 model streams adxl_wave.hex (gen_testdata.py: CWRU noisy test windows,
 *   raw = q * 4 counts). SHORT=1 ("shortened windows") acquires only the last
 *   TD_SHORT_NEW samples of each window over I2C; the rest of the window comes from
 *   testdata.h, so the window equals the test vector and every decision is checked
 *   against the nrvc golden model. FRONTEND=0 = raw/4 (exact); FRONTEND=1 = AGC.
 *   The energy level follows the schedule of testdata.h (100, 100, 20, 5).
 * Last line in test mode: "ALWAYS-ON PASSED" / "ALWAYS-ON FAILED".
 */
#include <stdio.h>
#include <string.h>
#include <neuralrv.h>
#include APP_MODEL_HDR
#ifdef SIM_TEST
#define TD_WITH_PREFIX
#include "testdata.h"
#endif
#if APP_VMM
#include <nrv_vmm.h>
extern uint32_t app_vmm_jobs, app_vmm_fallbacks, app_vmm_uploads, app_vmm_checked, app_vmm_mismatch, app_vmm_cycles;
#endif

#define XCAT_(a, b) a##b
#define XCAT(a, b) XCAT_(a, b)
#define MODEL_RUN XCAT(APP_MODEL, _run)
#define STR_(x) #x
#define STR(x) STR_(x)

/* ------------------------------------------------------------------ configuration */
#define WIN 1024
#ifndef SAMPLE_US
#define SAMPLE_US 1000          /* 1 kHz: one soft-I2C x-axis read takes ~0.5 ms @ 25 MHz */
#endif
#ifndef GAP_MS
#define GAP_MS 1000             /* sleep between windows (duty cycling); 0 in simulation */
#endif
#ifndef NWIN
#define NWIN 0                  /* 0 = run forever */
#endif
#ifndef FRONTEND
#define FRONTEND 1              /* 1 = per-window mean removal + RMS AGC (cwru.py front end) */
#endif
#ifndef COUNTS_PER_Q
#define COUNTS_PER_Q 4          /* FRONTEND=0: q = raw / COUNTS_PER_Q */
#endif
#ifndef SHORT
#define SHORT 0
#endif
#ifndef I2C_HZ
#define I2C_HZ 400000
#endif
#ifndef ALARM_PIN
#define ALARM_PIN NRV_LED0
#endif
#ifndef USE_INA
#define USE_INA 1               /* read an INA226 @0x40 once per window if present */
#endif

/* ------------------------------------------------------------------ state */
static int16_t ring[WIN];
static int8_t  xwin[WIN];
static int8_t  logits[16];
static volatile uint32_t tick;
static nrv_i2c_t bus;
static nrv_accel_t acc;
static nrv_ina_t ina;
static int have_ina;

static void tick_isr(void) { tick = 1; }

static uint32_t rdcycle(void)
{
    uint32_t v;
    __asm__ volatile("csrr %0, mcycle" : "=r"(v));
    return v;
}

static __attribute__((unused)) uint32_t isqrt64(uint64_t v)
{
    uint64_t r = 0, b = (uint64_t)1 << 62;
    while (b > v) b >>= 2;
    while (b) {
        if (v >= r + b) { v -= r + b; r = (r >> 1) + b; } else r >>= 1;
        b >>= 2;
    }
    return (uint32_t)r;
}

/* front end: q = clamp(round(16 * (x - mean) / rms)) (models/vibration/cwru.py) */
static void front_end(const int16_t *raw, int8_t *q)
{
#if FRONTEND
    int32_t sum = 0;
    for (int i = 0; i < WIN; i++) sum += raw[i];
    int32_t mean = (sum + (sum >= 0 ? WIN / 2 : -WIN / 2)) / WIN;
    uint64_t ss = 0;
    for (int i = 0; i < WIN; i++) { int32_t d = raw[i] - mean; ss += (uint64_t)((int64_t)d * d); }
    uint32_t rms256 = isqrt64((ss << 16) / WIN);           /* rms * 256 */
    if (rms256 == 0) rms256 = 1;
    for (int i = 0; i < WIN; i++) {
        int64_t n = (int64_t)(raw[i] - mean) * 4096;           /* 16 * 256 */
        int64_t v = (n >= 0 ? n + rms256 / 2 : n - (int64_t)(rms256 / 2)) / (int64_t)rms256;
        q[i] = (int8_t)(v > 127 ? 127 : v < -128 ? -128 : v);
    }
#else
    for (int i = 0; i < WIN; i++) {
        int32_t v = raw[i] / COUNTS_PER_Q;
        q[i] = (int8_t)(v > 127 ? 127 : v < -128 ? -128 : v);
    }
#endif
}

/* acquire n samples into ring[first..first+n-1], WFI between samples */
static int acquire(int first, int n)
{
    int errs = 0;
    nrv_pmu_mark(1);
    nrv_timer_periodic(SAMPLE_US, tick_isr);
    for (int i = 0; i < n; i++) {
        tick = 0;
        nrv_sleep_until(&tick);                    /* core clock-gated until the timer IRQ */
        int16_t x;
        if (nrv_accel_read_x(&acc, &x)) { errs++; x = 0; }
        ring[first + i] = x;
    }
    nrv_timer_periodic(0, 0);
    return errs;
}

static void sleep_ms(uint32_t ms)
{
    if (!ms) return;
    nrv_pmu_mark(0);
    nrv_timer_periodic(ms * 1000u, tick_isr);
    tick = 0;
    nrv_sleep_until(&tick);
    nrv_timer_periodic(0, 0);
}

static const char *const cls_name[10] = { "normal", "B007", "B014", "B021", "IR007",
                                          "IR014", "IR021", "OR007", "OR014", "OR021" };

int main(void)
{
    printf("always_on_vibration: model %s%s, %d-sample windows, sample %u us, gap %u ms\n",
           STR(APP_MODEL), APP_VMM ? " + NPU v2.1 BP backend" : "", WIN, (unsigned)SAMPLE_US,
           (unsigned)GAP_MS);
    int errors = 0;

    /* power: only what we need is clocked; hart 1 halted */
    nrv_pmu_clocks(0);                     /* NPU (v2) is clocked only during inference */
    nrv_pmu_set_policy(
#ifdef SIM_TEST
        TD_MIN_LEVEL, TD_SKIP_LEVEL
#else
        30, 10
#endif
    );
    nrv_gpio_mode(ALARM_PIN, NRV_GPIO_OUTPUT);
    nrv_gpio_write(ALARM_PIN, 0);

    if (nrv_i2c_init(&bus, NRV_I2C_SCL_PIN, NRV_I2C_SDA_PIN, I2C_HZ))
        printf("I2C bus stuck\n");
    int r = nrv_accel_init(&acc, &bus, NRV_ACCEL_ADXL345, NRV_ADXL345_ADDR, NRV_ADXL_ODR_3200HZ, 16);
    if (r) {
        printf("ADXL345 not found (%d), trying MPU-6050\n", r);
        r = nrv_accel_init(&acc, &bus, NRV_ACCEL_MPU6050, NRV_MPU6050_ADDR, 0, 16);
    }
    if (r) { printf("no accelerometer (%d)\n", r); errors++; }
    have_ina = USE_INA && nrv_ina_init(&ina, &bus, NRV_INA_ADDR_DEFAULT, NRV_INA226, 100, 1000) == 0;
    printf("accelerometer %s, INA226 %s\n", r ? "MISSING" : (acc.type == NRV_ACCEL_ADXL345 ? "ADXL345" : "MPU-6050"),
           have_ina ? "present" : "absent");

#ifdef SIM_TEST
    const int nwin = TD_NWIN;
#else
    const int nwin = NWIN;
#endif
    nrv_pmu_counters_t c0, c1, d, tot;
    memset(&tot, 0, sizeof tot);
    uint32_t inf_sum = 0;
    int n_inf = 0, n_act[5] = { 0, 0, 0, 0, 0 };
    for (int w = 0; nwin == 0 || w < nwin; w++) {
        nrv_pmu_read(&c0);
        /* ---- acquisition */
        int first = 0;
#if defined(SIM_TEST) && SHORT
        for (int i = 0; i < TD_WIN - TD_SHORT_NEW; i++) ring[i] = (int16_t)(td_prefix[w][i] * COUNTS_PER_Q);
        first = TD_WIN - TD_SHORT_NEW;
#endif
        errors += acquire(first, WIN - first);

        /* ---- energy level (firmware-fed PMU register) */
        uint32_t level = 100;
#ifdef SIM_TEST
        level = (uint32_t)td_ref[w].level;
#endif
        nrv_ina_sample_t ps;
        int ina_ok = have_ina && nrv_ina_read_fast(&ina, &ps) == 0;
#ifndef SIM_TEST
        /* example mapping for a supercap / battery: 3.0 V -> 0 %, 3.6 V -> 100 % */
        if (ina_ok) {
            int32_t l = (ps.bus_mv - 3000) / 6;
            level = (uint32_t)(l < 0 ? 0 : l > 100 ? 100 : l);
        }
#endif
        nrv_pmu_set_energy_level(level);

        /* ---- inference */
        nrv_pmu_mark(2);
        front_end(ring, xwin);
        nrv_exit_info_t info;
        memset(&info, 0, sizeof info);
#if APP_CASCADE
        XCAT(APP_MODEL, _energy_level) = (int)nrv_pmu_energy_level();
        XCAT(APP_MODEL, _min_level)    = (int)(NRV_PMU_POLICY & 0xFFu);
        XCAT(APP_MODEL, _skip_level)   = (int)((NRV_PMU_POLICY >> 8) & 0xFFu);
#endif
        if (APP_VMM) nrv_pmu_clock_on(NRV_PMU_CLK_NPU);
        uint32_t t0 = rdcycle();
        int cls = MODEL_RUN(xwin, logits, &info);
        uint32_t t_inf = rdcycle() - t0;
        if (APP_VMM) nrv_pmu_clock_off(NRV_PMU_CLK_NPU);
        nrv_pmu_mark(3);
#if !APP_CASCADE
        info.action = NRV_ACT_EXIT;          /* single-pass model: always "decided" */
#endif
        if (info.action >= 0 && info.action <= 4) n_act[info.action]++;
        if (info.action != NRV_ACT_SKIP) { inf_sum += t_inf; n_inf++; }

        int anomaly = cls > 0;
        nrv_gpio_write(ALARM_PIN, anomaly);

        nrv_pmu_read(&c1);
        nrv_pmu_delta(&c0, &c1, &d);
        tot.active += d.active; tot.sleep += d.sleep; tot.gated += d.gated; tot.wakeups += d.wakeups;
        tot.npu_on += d.npu_on;
        uint32_t duty = nrv_pmu_duty_permille(&d);
        printf("win %d: class %d (%s) %s action %s margin %d | inference %lu cyc | active %lu sleep %lu "
               "(gated %lu) cyc, duty %lu.%lu %%",
               w, cls, cls >= 0 && cls < 10 ? cls_name[cls] : "-", anomaly ? "ALARM" : "ok   ",
               nrv_pmu_action_name(info.action), info.margin, (unsigned long)t_inf,
               (unsigned long)d.active, (unsigned long)d.sleep, (unsigned long)d.gated,
               (unsigned long)(duty / 10), (unsigned long)(duty % 10));
        if (ina_ok)
            printf(" | %ld mV %ld uA", (long)ps.bus_mv, (long)ps.current_ua);
#ifdef SIM_TEST
        int exp_cls = APP_CASCADE ? td_ref[w].top1_bp : td_ref[w].top1_w4;
        int ok = (cls == exp_cls);
#if APP_CASCADE
        ok &= (info.action == td_ref[w].action);
#endif
#if !FRONTEND
        if (info.action != NRV_ACT_SKIP)
            for (int i = 0; i < 10; i++)
                ok &= logits[i] == (APP_CASCADE ? td_ref[w].out_bp[i] : td_ref[w].out_w4[i]);
#endif
        printf(" | label %d, golden %d %s\n", td_ref[w].label, exp_cls, ok ? "match" : "MISMATCH");
        errors += !ok;
#else
        printf("\n");
#endif
        sleep_ms(GAP_MS);
    }

    nrv_pmu_read(&c1);
    uint32_t duty = nrv_pmu_duty_permille(&tot);
    printf("summary: %d windows, avg inference %lu cycles, actions EXIT %d ESCALATE %d ACCEPT_CHEAP %d SKIP %d\n",
           nwin, (unsigned long)(n_inf ? inf_sum / n_inf : 0), n_act[1], n_act[2], n_act[3], n_act[4]);
    printf("PMU: active %lu sleep %lu gated %lu wakeups %lu npu_on %lu -> duty %lu.%lu %%\n",
           (unsigned long)tot.active, (unsigned long)tot.sleep, (unsigned long)tot.gated,
           (unsigned long)tot.wakeups, (unsigned long)tot.npu_on, (unsigned long)(duty / 10),
           (unsigned long)(duty % 10));
    /* machine-readable line for tools/energy/estimate.py --from-log */
#if APP_VMM
    uint32_t npu_busy = app_vmm_cycles;      /* accelerator busy cycles (CNT_SEQ_CYC deltas) */
#else
    uint32_t npu_busy = 0;
#endif
    printf("ENERGY_CSV,windows=%d,active=%lu,sleep=%lu,gated=%lu,npu_on=%lu,npu_busy=%lu,inferences=%d,inf_cycles=%lu\n",
           nwin, (unsigned long)tot.active, (unsigned long)tot.sleep, (unsigned long)tot.gated,
           (unsigned long)tot.npu_on, (unsigned long)npu_busy, n_inf, (unsigned long)inf_sum);
#if APP_VMM
    printf("NPU v2.1 backend: %lu BP jobs (%lu accelerator cycles), %lu weight uploads, %lu fallbacks, "
           "%lu cross-checked, %lu mismatches\n", (unsigned long)app_vmm_jobs, (unsigned long)app_vmm_cycles,
           (unsigned long)app_vmm_uploads, (unsigned long)app_vmm_fallbacks, (unsigned long)app_vmm_checked,
           (unsigned long)app_vmm_mismatch);
    errors += (int)app_vmm_mismatch + (app_vmm_jobs == 0);
#endif
#ifdef SIM_TEST
    printf(errors ? "ALWAYS-ON FAILED (%d)\n" : "ALWAYS-ON PASSED\n", errors);
#endif
    return errors;
}
