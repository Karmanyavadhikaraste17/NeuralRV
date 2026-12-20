/**
 * @file nrv_pmu.h
 * @brief Low power: WFI sleep and the power-management unit (PMU, 0x8000_5000).
 *
 * Hardware (Dec 2026, rtl/axi4_pmu_slave.v + WFI in rtl/cpu_core_pipeline.v):
 *  - `wfi` stops instruction fetch; once the pipeline has drained the core
 *    clock enable drops (FPGA: pipeline clock enable; ASIC build: ICG cell).
 *    The hart wakes when an *enabled* interrupt is pending (mie & mip != 0),
 *    even with mstatus.MIE = 0. If the interrupt is taken, mepc = wfi + 4.
 *  - PMU.CLK_EN gates the NPU, DMA, 7-segment and CPU1 clocks (FPGA build:
 *    accounting only except CPU1, see docs/ENERGY_METHOD.md). A register access
 *    to a gated block wakes it for 16 cycles, so a forgotten enable never hangs
 *    the bus - but never gate a block while it computes.
 *  - Duty-cycle counters: CPU0 sleep / active cycles, wake-ups, clock-gated
 *    cycles and per-block clock-on cycles (inputs of tools/energy/estimate.py).
 *  - ENERGY_LEVEL / POLICY: firmware-fed energy state and the cascade
 *    thresholds of CONTRACTS.md section 5 (nrv_pmu_policy_action()).
 *
 * Race-free sleep (the classic pattern; the flag is set by an ISR):
 * @code
 *   nrv_irq_global_disable();
 *   while (!flag) { nrv_wfi(); nrv_irq_global_enable(); nrv_irq_global_disable(); }
 *   nrv_irq_global_enable();
 * @endcode
 * nrv_sleep_until(&flag) does exactly this.
 */
#ifndef NRV_PMU_H
#define NRV_PMU_H

#include <stdint.h>
#include "neuralrv_regs.h"

#ifdef __cplusplus
extern "C" {
#endif

#define NRV_PMU_ID_VALUE  0x504D5531u        /**< "PMU1" */

/** Clock-enable bits (PMU.CLK_EN). */
#define NRV_PMU_CLK_NPU   (1u << 0)
#define NRV_PMU_CLK_DMA   (1u << 1)
#define NRV_PMU_CLK_SEG7  (1u << 2)
#define NRV_PMU_CLK_CPU1  (1u << 3)
#define NRV_PMU_CLK_ALL   0xFu

/** Wait for interrupt (a NOP on RTL older than Dec 2026). */
static inline void nrv_wfi(void) { __asm__ volatile("wfi" ::: "memory"); }

/** 1 if the PMU exists (ID register reads "PMU1"). */
static inline int nrv_pmu_present(void) { return NRV_PMU_ID == NRV_PMU_ID_VALUE; }

/** Set the clock-enable mask (NRV_PMU_CLK_*). */
static inline void nrv_pmu_clocks(uint32_t mask) { NRV_PMU_CLK_EN = mask & NRV_PMU_CLK_ALL; }
static inline uint32_t nrv_pmu_clocks_get(void) { return NRV_PMU_CLK_EN; }
static inline void nrv_pmu_clock_on(uint32_t m)  { NRV_PMU_CLK_EN = NRV_PMU_CLK_EN | m; }
static inline void nrv_pmu_clock_off(uint32_t m) { NRV_PMU_CLK_EN = NRV_PMU_CLK_EN & ~m; }

/** Firmware-fed energy state (convention: 0..100 %) and phase marker. */
static inline void nrv_pmu_set_energy_level(uint32_t level) { NRV_PMU_ENERGY_LEVEL = level; }
static inline uint32_t nrv_pmu_energy_level(void) { return NRV_PMU_ENERGY_LEVEL; }
static inline void nrv_pmu_mark(uint32_t phase) { NRV_PMU_MARK = phase; }

/** Cascade thresholds (stored in PMU.POLICY). */
static inline void nrv_pmu_set_policy(uint32_t min_level, uint32_t skip_level)
{
    NRV_PMU_POLICY = (min_level & 0xFFu) | ((skip_level & 0xFFu) << 8);
}

/** Snapshot of the PMU counters. */
typedef struct {
    uint64_t sleep;      /**< CPU0 cycles in WFI sleep */
    uint64_t active;     /**< CPU0 cycles not sleeping */
    uint32_t wakeups;    /**< sleep -> run transitions */
    uint32_t gated;      /**< CPU0 cycles with the core clock enable low */
    uint32_t npu_on, dma_on, seg7_on, cpu1_on;  /**< per-block clock-on cycles */
} nrv_pmu_counters_t;

/** Read every counter (64-bit values are read LO first, HI latched by hardware). */
void nrv_pmu_read(nrv_pmu_counters_t *c);
/** Clear every counter. */
void nrv_pmu_clear(void);
/** Difference b - a of two snapshots. */
void nrv_pmu_delta(const nrv_pmu_counters_t *a, const nrv_pmu_counters_t *b, nrv_pmu_counters_t *d);
/** Duty cycle of a snapshot/delta in per-mille (active / (active + sleep)). */
uint32_t nrv_pmu_duty_permille(const nrv_pmu_counters_t *c);

/** Sleep (WFI) until *flag != 0, race-free; interrupts are enabled on return. */
void nrv_sleep_until(volatile uint32_t *flag);

/** Cascade actions (identical values to NRV_ACT_* in sw/nrv_nn/nrv_nn.h). */
#define NRV_PMU_ACT_EXIT         1
#define NRV_PMU_ACT_ESCALATE     2
#define NRV_PMU_ACT_ACCEPT_CHEAP 3
#define NRV_PMU_ACT_SKIP         4
/** CONTRACTS.md 5 policy before a cheap pass: returns NRV_PMU_ACT_SKIP if
 *  ENERGY_LEVEL < SKIP_LEVEL, else 0 (run the cheap pass). */
int nrv_pmu_policy_pre(void);
/** CONTRACTS.md 5 policy after the cheap pass: EXIT if margin >= threshold,
 *  ESCALATE if ENERGY_LEVEL >= MIN_LEVEL, else ACCEPT_CHEAP. */
int nrv_pmu_policy_action(int margin, int threshold);
/** Short name of an action ("EXIT", "ESCALATE", ...). */
const char *nrv_pmu_action_name(int action);

#ifdef __cplusplus
}
#endif
#endif /* NRV_PMU_H */
