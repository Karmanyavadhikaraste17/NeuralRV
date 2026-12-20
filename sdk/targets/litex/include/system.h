/* system.h -- minimal stand-in for LiteX libbase <system.h>, so the LiteX-generated csr.h
 * compiles inside the NeuralRV SDK without a LiteX install (CSR accessors defined here). */
#ifndef NRV_LITEX_SYSTEM_H
#define NRV_LITEX_SYSTEM_H
#include <stdint.h>
#define CSR_ACCESSORS_DEFINED 1
static inline void csr_write_simple(unsigned long v, unsigned long a)
{ *(volatile uint32_t *)a = (uint32_t)v; }
static inline unsigned long csr_read_simple(unsigned long a)
{ return *(volatile uint32_t *)a; }
/* VexRiscv cache maintenance (custom encodings used by LiteX's system.h) */
static inline void flush_cpu_icache(void) { __asm__ volatile(".word 0x0000100f" ::: "memory"); }
static inline void flush_cpu_dcache(void) { __asm__ volatile(".word(0x500F)" ::: "memory"); }
#endif
