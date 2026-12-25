/**
 * @file dma.c
 * @brief DMA driver (see nrv_dma.h).
 */
#include "nrv_dma.h"
#include "nrv_timer.h"

#define DMA_TIMEOUT_CYC 2000000u

static int dma_run(uint32_t dst, uint32_t src, uint32_t words, uint32_t rows,
                   uint32_t dst_stride, uint32_t src_stride, uint32_t flags)
{
    uint32_t t0 = nrv_timer_now32();
    while (NRV_DMA_STATUS & NRV_DMA_STATUS_BUSY_Msk) {
        if ((uint32_t)(nrv_timer_now32() - t0) > DMA_TIMEOUT_CYC)
            return -1;
    }
    NRV_DMA_STATUS = NRV_DMA_STATUS_DONE_Msk;             /* W1C */
    NRV_DMA_SRC = src;
    NRV_DMA_DST = dst;
    NRV_DMA_LENGTH = words;
    NRV_DMA_CONFIG = (words & NRV_DMA_CONFIG_BURST_Msk) | flags;
    NRV_DMA_SRC_STRIDE = src_stride;
    NRV_DMA_DST_STRIDE = dst_stride;
    NRV_DMA_ROW_COUNT = rows;
    NRV_DMA_CTRL = NRV_DMA_CTRL_START_Msk;
    t0 = nrv_timer_now32();
    while (!(NRV_DMA_STATUS & NRV_DMA_STATUS_DONE_Msk)) {
        if ((uint32_t)(nrv_timer_now32() - t0) > DMA_TIMEOUT_CYC)
            return -1;
    }
    uint32_t err = NRV_DMA_STATUS & (NRV_DMA_STATUS_RD_ERR_Msk | NRV_DMA_STATUS_WR_ERR_Msk);
    NRV_DMA_STATUS = NRV_DMA_STATUS_DONE_Msk | err;
    return err ? -2 : 0;
}

int nrv_dma_copy(void *dst, const void *src, size_t words)
{
    uint32_t d = (uint32_t)(uintptr_t)dst, s = (uint32_t)(uintptr_t)src;
    while (words) {
        uint32_t n = words > NRV_DMA_MAX_BURST ? NRV_DMA_MAX_BURST : (uint32_t)words;
        int rc = dma_run(d, s, n, 1, 0, 0, 0);
        if (rc)
            return rc;
        d += 4u * n;
        s += 4u * n;
        words -= n;
    }
    return 0;
}

int nrv_dma_fill(void *dst, const uint32_t *src, size_t words)
{
    uint32_t d = (uint32_t)(uintptr_t)dst;
    while (words) {
        uint32_t n = words > NRV_DMA_MAX_BURST ? NRV_DMA_MAX_BURST : (uint32_t)words;
        int rc = dma_run(d, (uint32_t)(uintptr_t)src, n, 1, 0, 0, NRV_DMA_CONFIG_SRC_FIXED_Msk);
        if (rc)
            return rc;
        d += 4u * n;
        words -= n;
    }
    return 0;
}

int nrv_dma_copy2d(void *dst, const void *src, uint32_t words, uint32_t rows,
                   uint32_t dst_stride, uint32_t src_stride)
{
    if (words == 0 || words > NRV_DMA_MAX_BURST)
        return -1;
    return dma_run((uint32_t)(uintptr_t)dst, (uint32_t)(uintptr_t)src, words, rows,
                   dst_stride, src_stride, 0);
}
