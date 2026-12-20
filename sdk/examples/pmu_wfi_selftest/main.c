/**
 * pmu_wfi_selftest - self-checking test of WFI sleep and the PMU (Dec 2026 RTL).
 *
 *  T1  PMU present, reset values (CLK_EN, ENERGY_LEVEL, POLICY), hart 1 parked
 *      in WFI (crt0) -> PMU.STATUS CPU1 sleeping + clock-gated
 *  T2  WFI + timer interrupt with MIE = 1: ISR runs once, mepc == the
 *      instruction after wfi (precise), PMU sleep/gated/wakeup counters move
 *  T3  WFI with MIE = 0 but MTIE enabled: the hart wakes WITHOUT a trap and
 *      continues; enabling MIE afterwards takes the interrupt
 *  T4  WFI with an enabled interrupt already pending (MIE = 0) = NOP (no sleep)
 *  T5  wake from an external interrupt (legacy NPU done -> IRQ_PENDING.NPU -> MEIP)
 *  T6  block clock gates: NPU/DMA/SEG7 off -> on-cycle counters freeze, a register
 *      access to a gated block auto-wakes it (no bus hang, data correct)
 *  T7  CPU1 halt through CLK_EN.CPU1
 *  T8  ENERGY_LEVEL / POLICY registers and the CONTRACTS.md 5 policy helper
 *  T9  duty cycle of a periodic-timer + nrv_sleep_until() loop
 * Last line: "PMU WFI SELFTEST PASSED" / "... FAILED".
 * Simulation: make APP=examples/pmu_wfi_selftest sim (also with NRV_ASIC=1, ICG build).
 */
#include <stdio.h>
#include <neuralrv.h>
#include <nrv_vmm.h>

static int errors;
#define CHECK(c, ...) do { if (!(c)) { errors++; printf("  FAIL line %d: ", __LINE__); printf(__VA_ARGS__); printf("\n"); } } while (0)

static volatile uint32_t t_irqs, t_mepc, e_irqs;
extern char nrv_wfi_resume[];

static void timer_isr(void)
{
    t_irqs++;
    t_mepc = nrv_csr_read(NRV_CSR_MEPC);
    nrv_timer_set_compare(UINT64_MAX);          /* de-assert the level IRQ */
}

static void ext_isr(void)
{
    e_irqs++;
    nrv_irq_ext_clear(NRV_TIMER_IRQ_PENDING_NPU_Msk);
}

/* wfi followed by a global label: mepc of the wake-up interrupt must equal it */
__attribute__((noinline)) static void wfi_marked(void)
{
    __asm__ volatile("wfi\n\t.globl nrv_wfi_resume\nnrv_wfi_resume:\n\tnop" ::: "memory");
}

static void arm_timer(uint32_t cycles)
{
    nrv_timer_set_compare(nrv_timer_now() + cycles);
}

static volatile uint32_t tick_flag;
static void tick_isr(void) { tick_flag = 1; }

int main(void)
{
    printf("PMU / WFI self-test\n");
    nrv_pmu_counters_t a, b, d;

    /* ---------------- T1 */
    CHECK(nrv_pmu_present(), "PMU ID %08lx", (unsigned long)NRV_PMU_ID);
    CHECK(nrv_pmu_clocks_get() == 0xF, "CLK_EN reset %lx", (unsigned long)nrv_pmu_clocks_get());
    CHECK(nrv_pmu_energy_level() == 100, "ENERGY_LEVEL reset %lu", (unsigned long)nrv_pmu_energy_level());
    CHECK(NRV_PMU_POLICY == 0x0A1E, "POLICY reset %lx", (unsigned long)NRV_PMU_POLICY);
    uint32_t st = NRV_PMU_STATUS;
    CHECK((st & 0x2) && (st & 0x8), "hart 1 should be parked in WFI and gated, STATUS=%lx", (unsigned long)st);
    printf("T1 PMU id ok, STATUS=0x%03lx (hart 1 parked in WFI)\n", (unsigned long)st);

    /* ---------------- T2 WFI + timer interrupt, MIE = 1 */
    nrv_irq_attach(NRV_IRQ_TIMER, timer_isr);
    nrv_irq_enable(NRV_IRQ_TIMER);
    nrv_pmu_read(&a);
    arm_timer(3000);
    nrv_irq_global_enable();
    wfi_marked();
    nrv_irq_global_disable();
    nrv_pmu_read(&b);
    nrv_pmu_delta(&a, &b, &d);
    CHECK(t_irqs == 1, "timer ISR count %lu", (unsigned long)t_irqs);
    CHECK(t_mepc == (uint32_t)nrv_wfi_resume, "mepc %08lx expected %08lx", (unsigned long)t_mepc,
          (unsigned long)(uint32_t)nrv_wfi_resume);
    CHECK(d.sleep > 2000 && d.sleep < 3200, "sleep cycles %lu", (unsigned long)d.sleep);
    CHECK(d.gated > 1500 && d.gated <= d.sleep, "gated cycles %lu", (unsigned long)d.gated);
    CHECK(d.wakeups == 1, "wakeups %lu", (unsigned long)d.wakeups);
    printf("T2 wfi+timer: isr=%lu mepc=%08lx (wfi+4=%08lx) sleep=%lu gated=%lu wakeups=%lu\n",
           (unsigned long)t_irqs, (unsigned long)t_mepc, (unsigned long)(uint32_t)nrv_wfi_resume,
           (unsigned long)d.sleep, (unsigned long)d.gated, (unsigned long)d.wakeups);

    /* ---------------- T3 WFI with MIE = 0 (wake without trap) */
    nrv_pmu_read(&a);
    arm_timer(2000);
    wfi_marked();                               /* MIE = 0, MTIE = 1 */
    uint32_t pending = nrv_csr_read(NRV_CSR_MIP) & NRV_MIE_MTIE;
    uint32_t isr_before = t_irqs;
    nrv_pmu_read(&b);
    nrv_pmu_delta(&a, &b, &d);
    nrv_irq_global_enable();                    /* now the pending IRQ is taken */
    nrv_irq_global_disable();
    CHECK(pending && isr_before == 1, "MIE=0 wake: pending=%lx isr=%lu", (unsigned long)pending,
          (unsigned long)isr_before);
    CHECK(t_irqs == 2, "deferred ISR count %lu", (unsigned long)t_irqs);
    CHECK(d.sleep > 1000, "MIE=0 sleep cycles %lu", (unsigned long)d.sleep);
    printf("T3 wfi with MIE=0: woke without trap after %lu cycles, ISR ran after MIE=1\n",
           (unsigned long)d.sleep);

    /* ---------------- T4 interrupt already pending -> WFI is a NOP */
    arm_timer(10);
    nrv_delay_cycles(100);                      /* now pending, MIE = 0 */
    nrv_pmu_read(&a);
    wfi_marked();
    nrv_pmu_read(&b);
    nrv_pmu_delta(&a, &b, &d);
    CHECK(d.sleep == 0, "pending-IRQ WFI slept %lu cycles", (unsigned long)d.sleep);
    nrv_irq_global_enable();
    nrv_irq_global_disable();
    CHECK(t_irqs == 3, "ISR count %lu", (unsigned long)t_irqs);
    printf("T4 wfi with IRQ pending: no sleep (%lu cycles)\n", (unsigned long)d.sleep);
    nrv_irq_disable(NRV_IRQ_TIMER);

    /* ---------------- T5 external wake: legacy NPU done (skipped on NPU v2 builds) */
    if (!nrv_vmm_present()) {
        nrv_irq_attach(NRV_IRQ_EXTERNAL, ext_isr);
        nrv_irq_ext_clear(NRV_TIMER_IRQ_PENDING_NPU_Msk);
        nrv_irq_ext_enable(NRV_TIMER_IRQ_ENABLE_NPU_Msk);
        nrv_irq_enable(NRV_IRQ_EXTERNAL);
        nrv_pmu_read(&a);
        NRV_NPU_CTRL = 1;                       /* START buffer A (any content) */
        nrv_irq_global_enable();
        nrv_wfi();
        nrv_irq_global_disable();
        nrv_pmu_read(&b);
        nrv_pmu_delta(&a, &b, &d);
        CHECK(e_irqs == 1, "NPU-done ISR count %lu", (unsigned long)e_irqs);
        CHECK(d.wakeups == 1 && d.sleep > 5, "NPU wake: sleep %lu wakeups %lu",
              (unsigned long)d.sleep, (unsigned long)d.wakeups);
        nrv_irq_disable(NRV_IRQ_EXTERNAL);
        nrv_irq_ext_enable(NRV_TIMER_IRQ_ENABLE_UART_Msk);
        printf("T5 wake by NPU-done interrupt after %lu sleep cycles\n", (unsigned long)d.sleep);
    } else {
        printf("T5 skipped (NPU v2 build)\n");
    }

    /* ---------------- T6 block clock gates + auto-wake */
    nrv_pmu_read(&a);
    nrv_pmu_clocks(NRV_PMU_CLK_CPU1);           /* NPU, DMA, SEG7 off */
    nrv_delay_cycles(2000);
    nrv_pmu_read(&b);
    nrv_pmu_delta(&a, &b, &d);
    CHECK(d.npu_on < 200 && d.dma_on < 200 && d.seg7_on < 200, "on-cycles while gated npu=%lu dma=%lu seg7=%lu",
          (unsigned long)d.npu_on, (unsigned long)d.dma_on, (unsigned long)d.seg7_on);
    NRV_SEG7_DISP_LO = 0x1234;                  /* gated block: auto-wake on access */
    uint32_t rb = NRV_SEG7_DISP_LO;
    uint32_t dma_st = NRV_DMA_STATUS;           /* read from the gated DMA */
    CHECK(rb == 0x1234, "SEG7 readback %lx", (unsigned long)rb);
    nrv_pmu_clocks(NRV_PMU_CLK_ALL);
    printf("T6 gated NPU/DMA/SEG7: on-cycles %lu/%lu/%lu in 2000, SEG7 access while gated ok (DMA status %lx)\n",
           (unsigned long)d.npu_on, (unsigned long)d.dma_on, (unsigned long)d.seg7_on, (unsigned long)dma_st);

    /* ---------------- T7 CPU1 halt */
    nrv_pmu_clocks(NRV_PMU_CLK_ALL & ~NRV_PMU_CLK_CPU1);
    nrv_delay_cycles(50);
    CHECK((NRV_PMU_STATUS & 0xA) == 0xA, "CPU1 halted+gated STATUS=%lx", (unsigned long)NRV_PMU_STATUS);
    nrv_pmu_read(&a);
    nrv_delay_cycles(1000);
    nrv_pmu_read(&b);
    CHECK(b.cpu1_on == a.cpu1_on, "cpu1 clock-on cycles moved %lu", (unsigned long)(b.cpu1_on - a.cpu1_on));
    nrv_pmu_clocks(NRV_PMU_CLK_ALL);
    printf("T7 CPU1 halt: STATUS=0x%03lx\n", (unsigned long)NRV_PMU_STATUS);

    /* ---------------- T8 energy / policy */
    nrv_pmu_set_policy(40, 15);
    nrv_pmu_set_energy_level(80);
    int p1 = nrv_pmu_policy_action(30, 24), p2 = nrv_pmu_policy_action(10, 24);
    nrv_pmu_set_energy_level(20);
    int p3 = nrv_pmu_policy_action(10, 24), p4 = nrv_pmu_policy_pre();
    nrv_pmu_set_energy_level(10);
    int p5 = nrv_pmu_policy_pre();
    CHECK(p1 == NRV_PMU_ACT_EXIT && p2 == NRV_PMU_ACT_ESCALATE && p3 == NRV_PMU_ACT_ACCEPT_CHEAP &&
          p4 == 0 && p5 == NRV_PMU_ACT_SKIP, "policy %d %d %d %d %d", p1, p2, p3, p4, p5);
    NRV_PMU_ENERGY_LEVEL = 0x12345678u;
    CHECK(NRV_PMU_ENERGY_LEVEL == 0x12345678u, "ENERGY_LEVEL rw");
    *(volatile uint8_t *)(NRV_PMU_BASE + 0x40u) = 0x5A;   /* byte store to MARK */
    CHECK(NRV_PMU_MARK == 0x5A, "MARK byte write %lx", (unsigned long)NRV_PMU_MARK);
    nrv_pmu_set_energy_level(100);
    nrv_pmu_set_policy(30, 10);
    printf("T8 policy: %s %s %s %s\n", nrv_pmu_action_name(p1), nrv_pmu_action_name(p2),
           nrv_pmu_action_name(p3), nrv_pmu_action_name(p5));

    /* ---------------- T9 duty cycle of a periodic sampling loop */
    nrv_pmu_clear();
    nrv_timer_periodic(200, tick_isr);          /* 200 us = 5000 cycles @ 25 MHz */
    for (int i = 0; i < 10; i++) {
        tick_flag = 0;
        nrv_sleep_until(&tick_flag);
        nrv_delay_cycles(500);                  /* "work" */
    }
    nrv_timer_periodic(0, 0);
    nrv_pmu_read(&d);
    uint32_t duty = nrv_pmu_duty_permille(&d);
    CHECK(duty > 50 && duty < 400, "duty %lu permille", (unsigned long)duty);
    CHECK(d.wakeups >= 10, "wakeups %lu", (unsigned long)d.wakeups);
    printf("T9 10 periods: active=%lu sleep=%lu gated=%lu wakeups=%lu duty=%lu.%lu %%\n",
           (unsigned long)d.active, (unsigned long)d.sleep, (unsigned long)d.gated,
           (unsigned long)d.wakeups, (unsigned long)(duty / 10), (unsigned long)(duty % 10));

    printf(errors ? "PMU WFI SELFTEST FAILED (%d)\n" : "PMU WFI SELFTEST PASSED\n", errors);
    return errors;
}
