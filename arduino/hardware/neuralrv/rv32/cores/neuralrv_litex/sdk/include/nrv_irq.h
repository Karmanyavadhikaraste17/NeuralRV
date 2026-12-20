/**
 * @file nrv_irq.h  (TARGET=litex)
 * @brief Same interrupt API as sdk/include/nrv_irq.h, implemented on VexRiscv + LiteX.
 *
 * VexRiscv in LiteX has no CLINT: every source arrives as the machine EXTERNAL interrupt and
 * is demultiplexed by LiteX's IRQ mask/pending CSRs (0xBC0 / 0xFC0). The SDK names map as:
 *   NRV_IRQ_TIMER    -> LiteX timer0 event (nrv_timer_periodic / nrv_timer_set_compare)
 *   NRV_IRQ_EXTERNAL -> UART RX, npu_v2 VMM done, GPIO edge (selected with nrv_irq_ext_enable)
 * Handlers run in trap context (keep them short); the trap vector is in crt0.S.
 */
#ifndef NRV_IRQ_H
#define NRV_IRQ_H
#include <stdint.h>
#include "nrv_csr.h"
#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    NRV_IRQ_TIMER    = 7,
    NRV_IRQ_EXTERNAL = 11
} nrv_irq_t;

typedef void (*nrv_irq_handler_t)(void);
typedef uint32_t (*nrv_trap_handler_t)(uint32_t mcause, uint32_t mepc, uint32_t *regs);

void nrv_irq_attach(nrv_irq_t irq, nrv_irq_handler_t fn);
void nrv_irq_enable(nrv_irq_t irq);
void nrv_irq_disable(nrv_irq_t irq);
static inline void nrv_irq_global_enable(void)  { nrv_csr_set(NRV_CSR_MSTATUS, NRV_MSTATUS_MIE); }
static inline void nrv_irq_global_disable(void) { nrv_csr_clear(NRV_CSR_MSTATUS, NRV_MSTATUS_MIE); }
static inline uint32_t nrv_irq_save(void) {
    uint32_t s;
    __asm__ volatile("csrrci %0, mstatus, 8" : "=r"(s) :: "memory");
    return s;
}
static inline void nrv_irq_restore(uint32_t s) {
    if (s & NRV_MSTATUS_MIE) nrv_csr_set(NRV_CSR_MSTATUS, NRV_MSTATUS_MIE);
}

#define NRV_IRQ_SRC_UART  (1u << 0)   /**< UART RX                        */
#define NRV_IRQ_SRC_NPU   (1u << 1)   /**< npu_v2 VMM done (vmm_irq)      */
#define NRV_IRQ_SRC_DMA   (1u << 2)   /**< (no DMA IRQ on nrv_soc: polled) */
#define NRV_IRQ_SRC_GPIO  (1u << 3)   /**< GPIO rising edge (LiteX only)  */
void     nrv_irq_ext_enable(uint32_t mask);
uint32_t nrv_irq_ext_enabled(void);
uint32_t nrv_irq_ext_pending(void);
void     nrv_irq_ext_clear(uint32_t mask);

void nrv_trap_attach(nrv_trap_handler_t fn);
extern volatile uint32_t nrv_irq_count;
uint32_t nrv_trap_dispatch(uint32_t mcause, uint32_t mepc, uint32_t *regs);

#ifdef __cplusplus
}
#endif
#endif /* NRV_IRQ_H */
