/**
 * @file pmu.c
 * @brief Power-management unit driver (see nrv_pmu.h).
 */
#include "nrv_pmu.h"
#include "nrv_irq.h"

void nrv_pmu_read(nrv_pmu_counters_t *c)
{
    uint32_t lo = NRV_PMU_SLEEP_LO;            /* latches SLEEP_HI */
    c->sleep = ((uint64_t)NRV_PMU_SLEEP_HI << 32) | lo;
    lo = NRV_PMU_ACTIVE_LO;                    /* latches ACTIVE_HI */
    c->active = ((uint64_t)NRV_PMU_ACTIVE_HI << 32) | lo;
    c->wakeups = NRV_PMU_WAKEUPS;
    c->gated   = NRV_PMU_GATED_CYC;
    c->npu_on  = NRV_PMU_NPU_ON_CYC;
    c->dma_on  = NRV_PMU_DMA_ON_CYC;
    c->seg7_on = NRV_PMU_SEG7_ON_CYC;
    c->cpu1_on = NRV_PMU_CPU1_ON_CYC;
}

void nrv_pmu_clear(void)
{
    NRV_PMU_CTRL = NRV_PMU_CTRL_CNT_EN_Msk | NRV_PMU_CTRL_CLR_Msk;
}

void nrv_pmu_delta(const nrv_pmu_counters_t *a, const nrv_pmu_counters_t *b, nrv_pmu_counters_t *d)
{
    d->sleep   = b->sleep - a->sleep;
    d->active  = b->active - a->active;
    d->wakeups = b->wakeups - a->wakeups;
    d->gated   = b->gated - a->gated;
    d->npu_on  = b->npu_on - a->npu_on;
    d->dma_on  = b->dma_on - a->dma_on;
    d->seg7_on = b->seg7_on - a->seg7_on;
    d->cpu1_on = b->cpu1_on - a->cpu1_on;
}

uint32_t nrv_pmu_duty_permille(const nrv_pmu_counters_t *c)
{
    uint64_t tot = c->active + c->sleep;
    return tot ? (uint32_t)((c->active * 1000u + tot / 2) / tot) : 1000u;
}

void nrv_sleep_until(volatile uint32_t *flag)
{
    nrv_irq_global_disable();
    while (!*flag) {
        nrv_irq_ext_unpark();
        nrv_wfi();                 /* wakes on a pending enabled IRQ even with MIE = 0 */
        nrv_irq_global_enable();   /* the pending interrupt is taken here            */
        nrv_irq_global_disable();
    }
    nrv_irq_global_enable();
}

int nrv_pmu_policy_pre(void)
{
    uint32_t skip = (NRV_PMU_POLICY >> 8) & 0xFFu;
    return NRV_PMU_ENERGY_LEVEL < skip ? NRV_PMU_ACT_SKIP : 0;
}

int nrv_pmu_policy_action(int margin, int threshold)
{
    if (margin >= threshold)
        return NRV_PMU_ACT_EXIT;
    uint32_t min_level = NRV_PMU_POLICY & 0xFFu;
    return NRV_PMU_ENERGY_LEVEL >= min_level ? NRV_PMU_ACT_ESCALATE : NRV_PMU_ACT_ACCEPT_CHEAP;
}

const char *nrv_pmu_action_name(int a)
{
    switch (a) {
    case NRV_PMU_ACT_EXIT:         return "EXIT";
    case NRV_PMU_ACT_ESCALATE:     return "ESCALATE";
    case NRV_PMU_ACT_ACCEPT_CHEAP: return "ACCEPT_CHEAP";
    case NRV_PMU_ACT_SKIP:         return "SKIP";
    default:                       return "NONE";
    }
}
