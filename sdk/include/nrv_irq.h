/**
 * @file nrv_irq.h
 * @brief Interrupt / trap API (machine mode, direct mtvec).
 *
 * The core has two interrupt lines (rtl/csr.v):
 *  - ::NRV_IRQ_TIMER    (MTIP, mcause 0x80000007) from the TIMER peripheral
 *  - ::NRV_IRQ_EXTERNAL (MEIP, mcause 0x8000000B) = OR of the enabled sources of
 *    the PLIC-lite at TIMER+0x100 (Dec 2026): UART RX not empty, NPU command done
 *    (sticky), DMA done. Reset: only UART enabled. Use nrv_irq_ext_enable() /
 *    nrv_irq_ext_pending() / nrv_irq_ext_clear() inside the EXTERNAL handler.
 *
 * Interrupts are precise (Dec 2026 RTL fix): mepc is the first instruction that
 * has not executed. Illegal instructions trap with mcause 2.
 */
#ifndef NRV_IRQ_H
#define NRV_IRQ_H

#include <stdint.h>
#include "nrv_csr.h"

#ifdef __cplusplus
extern "C" {
#endif

/** Interrupt identifiers = mcause exception code = mie bit number. */
typedef enum {
    NRV_IRQ_TIMER    = 7,   /**< machine timer (mtime >= mtimecmp) */
    NRV_IRQ_EXTERNAL = 11   /**< machine external = UART RX not empty */
} nrv_irq_t;

/** Interrupt handler prototype. */
typedef void (*nrv_irq_handler_t)(void);

/**
 * Synchronous trap handler prototype.
 * @param mcause  trap cause
 * @param mepc    address of the trapping instruction
 * @param regs    saved registers: ra,t0,t1,t2,a0..a7,t3..t6 (a0 = regs[4]); writable
 * @return        address to resume at (e.g. mepc + 4 to skip an ecall)
 */
typedef uint32_t (*nrv_trap_handler_t)(uint32_t mcause, uint32_t mepc, uint32_t *regs);

/** Register @p fn for interrupt @p irq (does not enable it). Pass NULL to detach. */
void nrv_irq_attach(nrv_irq_t irq, nrv_irq_handler_t fn);
/** Unmask one interrupt source in mie. */
static inline void nrv_irq_enable(nrv_irq_t irq)  { nrv_csr_set(NRV_CSR_MIE, 1u << irq); }
/** Mask one interrupt source in mie. */
static inline void nrv_irq_disable(nrv_irq_t irq) { nrv_csr_clear(NRV_CSR_MIE, 1u << irq); }
/** Globally enable interrupts (mstatus.MIE = 1). */
static inline void nrv_irq_global_enable(void)    { nrv_csr_set(NRV_CSR_MSTATUS, NRV_MSTATUS_MIE); }
/** Globally disable interrupts (mstatus.MIE = 0). */
static inline void nrv_irq_global_disable(void)   { nrv_csr_clear(NRV_CSR_MSTATUS, NRV_MSTATUS_MIE); }

/** Disable interrupts and return the previous mstatus (for nrv_irq_restore). */
static inline uint32_t nrv_irq_save(void) {
    uint32_t s;
    __asm__ volatile("csrrci %0, mstatus, 8" : "=r"(s) :: "memory");
    return s;
}
/** Restore the interrupt state returned by nrv_irq_save(). */
static inline void nrv_irq_restore(uint32_t s) {
    if (s & NRV_MSTATUS_MIE) nrv_csr_set(NRV_CSR_MSTATUS, NRV_MSTATUS_MIE);
}

/* ---- external-interrupt sources (PLIC-lite, TIMER+0x100) ---- */
#define NRV_IRQ_SRC_UART  (1u << 0)   /**< UART RX FIFO not empty (level) */
#define NRV_IRQ_SRC_NPU   (1u << 1)   /**< NPU command done (sticky, clear with nrv_irq_ext_clear) */
#define NRV_IRQ_SRC_DMA   (1u << 2)   /**< DMA done & IRQ_EN (level, clear DMA.STATUS.DONE) */
/** Set which sources drive MEIP (mask of NRV_IRQ_SRC_*). */
static inline void nrv_irq_ext_enable(uint32_t mask) { *(volatile uint32_t *)0x80002104u = mask; }
/** Current enable mask. */
static inline uint32_t nrv_irq_ext_enabled(void) { return *(volatile uint32_t *)0x80002104u; }
/** Raw pending sources (mask of NRV_IRQ_SRC_*). */
static inline uint32_t nrv_irq_ext_pending(void) { return *(volatile uint32_t *)0x80002100u; }
/** Clear sticky sources (only NRV_IRQ_SRC_NPU is sticky). */
static inline void nrv_irq_ext_clear(uint32_t mask) { *(volatile uint32_t *)0x80002100u = mask; }

/** For handlers that serve only the sources in @p served: the others have done their work by waking the CPU.
 *  A source whose level stays high (DMA and NPU v2, until DONE is cleared) is parked, that is switched off;
 *  nrv_irq_ext_unpark() enables it again once the level is gone (nrv_sleep_until() does that before it sleeps). */
void nrv_irq_ext_settle(uint32_t served);
void nrv_irq_ext_unpark(void);

/** Install a handler for synchronous exceptions (ecall, illegal instruction). NULL restores the default (print + halt). */
void nrv_trap_attach(nrv_trap_handler_t fn);

/** Number of interrupts serviced since reset (debug aid). */
extern volatile uint32_t nrv_irq_count;

/** Interrupt handlers running now (0 in the main program). */
extern volatile uint32_t nrv_irq_nesting;
/** Like nrv_irq_global_enable(), but leaves interrupts off inside a handler: drivers call this, so that starting
 *  a timer from its own callback does not nest handlers. */
static inline void nrv_irq_allow(void) { if (!nrv_irq_nesting) nrv_irq_global_enable(); }

/** C trap dispatcher called by the assembly vector in crt0.S. */
uint32_t nrv_trap_dispatch(uint32_t mcause, uint32_t mepc, uint32_t *regs);

#ifdef __cplusplus
}
#endif
#endif /* NRV_IRQ_H */
