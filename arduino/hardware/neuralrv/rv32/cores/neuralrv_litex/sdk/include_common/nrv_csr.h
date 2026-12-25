/**
 * @file nrv_csr.h
 * @brief Machine-mode CSR access helpers.
 *
 * CSRs implemented by rtl/csr.v: mstatus(0x300) mie(0x304) mtvec(0x305)
 * mscratch(0x340) mepc(0x341) mcause(0x342) mip(0x344, read-only), misa(0x301),
 * mhartid(0xF14), mcycle/minstret and cycle/instret with their high halves (read-only).
 * Any other CSR (mtval, medeleg, pmp...) reads as 0 and ignores writes, without a trap.
 */
#ifndef NRV_CSR_H
#define NRV_CSR_H

#include <stdint.h>

#define NRV_CSR_MSTATUS  0x300
#define NRV_CSR_MIE      0x304
#define NRV_CSR_MTVEC    0x305
#define NRV_CSR_MSCRATCH 0x340
#define NRV_CSR_MEPC     0x341
#define NRV_CSR_MCAUSE   0x342
#define NRV_CSR_MIP      0x344

#define NRV_MSTATUS_MIE  (1u << 3)   /**< global machine interrupt enable */
#define NRV_MSTATUS_MPIE (1u << 7)
#define NRV_MIE_MTIE     (1u << 7)   /**< timer interrupt enable */
#define NRV_MIE_MEIE     (1u << 11)  /**< external (UART RX) interrupt enable */

#define NRV_STR_(x) #x
#define NRV_STR(x)  NRV_STR_(x)

/** Read a CSR by number. */
#define nrv_csr_read(csr) ({ uint32_t __v; \
    __asm__ volatile("csrr %0, " NRV_STR(csr) : "=r"(__v) :: "memory"); __v; })
/** Write a CSR by number. */
#define nrv_csr_write(csr, val) do { uint32_t __v = (uint32_t)(val); \
    __asm__ volatile("csrw " NRV_STR(csr) ", %0" :: "rK"(__v) : "memory"); } while (0)
/** Set bits in a CSR. */
#define nrv_csr_set(csr, bits) do { uint32_t __v = (uint32_t)(bits); \
    __asm__ volatile("csrs " NRV_STR(csr) ", %0" :: "rK"(__v) : "memory"); } while (0)
/** Clear bits in a CSR. */
#define nrv_csr_clear(csr, bits) do { uint32_t __v = (uint32_t)(bits); \
    __asm__ volatile("csrc " NRV_STR(csr) ", %0" :: "rK"(__v) : "memory"); } while (0)

#endif /* NRV_CSR_H */
