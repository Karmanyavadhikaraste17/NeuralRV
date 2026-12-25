/**
 * @file nrv_dma.h
 * @brief AXI4 memory-to-memory DMA (rtl/axi4_dma.v, registers at 0x8000_6000).
 *
 * One transfer = ROW_COUNT rows of LENGTH (1..255) 32-bit words; SRC/DST advance by
 * SRC_STRIDE/DST_STRIDE bytes between rows. nrv_dma_copy() splits any length into
 * 255-word bursts. The engine can also be started with the custom-0 `npu.start`
 * instruction (NRV_DMA_START) and waited for with `npu.wait` (NRV_DMA_WAIT), which
 * waits while a transfer runs; interrupts are still taken.
 *
 * There is one DMA. nrv_dma_*() and libnrv start their own transfers: a transfer of your own must be finished before
 * you call them if you wait for its interrupt or its DONE flag, because the next start clears both.
 *
 * @note The L1 D-caches are write-through, no-write-allocate and NOT coherent with
 * the DMA: after a DMA writes memory the CPU may still hold stale lines for the
 * destination. Read DMA results through a buffer the CPU has not read before, or
 * re-read after the line has been evicted. Source data is safe (write-through).
 */
#ifndef NRV_DMA_H
#define NRV_DMA_H

#include <stddef.h>
#include <stdint.h>
#include "neuralrv_regs.h"

#ifdef __cplusplus
extern "C" {
#endif

#define NRV_DMA_MAX_BURST 255u

/** Copy @p words 32-bit words (word-aligned addresses). Blocking. Returns 0, -1 on timeout, -2 on a bus
 *  error (unmapped address, or a burst to a peripheral: those take single words only). */
int nrv_dma_copy(void *dst, const void *src, size_t words);
/** Fill @p words words at @p dst with the word at @p src (source address fixed). */
int nrv_dma_fill(void *dst, const uint32_t *src, size_t words);
/** 2-D copy: @p rows rows of @p words words with byte strides. Blocking. */
int nrv_dma_copy2d(void *dst, const void *src, uint32_t words, uint32_t rows,
                   uint32_t dst_stride, uint32_t src_stride);
/** 1 while a transfer is in progress. */
static inline int nrv_dma_busy(void) { return (NRV_DMA_STATUS & NRV_DMA_STATUS_BUSY_Msk) ? 1 : 0; }

/** Build a constant cfg immediate for NRV_DMA_START (length = burst = @p words). */
#define NRV_DMA_CFG(words, flags) (((words) & 0xFF) | (flags))
/** Start a transfer with the custom instruction (cfg must be a compile-time constant). */
#define NRV_DMA_START(src, dst, cfg) \
    __asm__ volatile(".insn s 0x0B, 0, %1, %2(%0)" \
                     :: "r"((uint32_t)(uintptr_t)(src)), "r"((uint32_t)(uintptr_t)(dst)), "i"(cfg) : "memory")
/** Wait until no DMA transfer runs. */
#define NRV_DMA_WAIT() __asm__ volatile(".insn s 0x0B, 1, x0, 0(x0)" ::: "memory")
/** npu.swap pulse (decoded, not connected in the SoC). */
#define NRV_NPU_SWAP() __asm__ volatile(".insn s 0x0B, 2, x0, 0(x0)" ::: "memory")

#ifdef __cplusplus
}
#endif
#endif /* NRV_DMA_H */
