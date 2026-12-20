/**
 * @file neuralrv_regs.h  (TARGET=litex)
 * @brief Register glue for the LiteX nrv_soc (litex/nrv_soc.py). Same macro names as the
 * own-core header where the hardware is equivalent: the LiteX nrv_gpio CSR block has the
 * same DIR/OUT/IN word layout, so sdk/drivers/gpio.c is reused unchanged.
 * Everything else comes from the LiteX-generated csr.h / soc.h / mem.h of the chosen BOARD.
 */
#ifndef NEURALRV_REGS_H
#define NEURALRV_REGS_H
#include <stdint.h>
#include <generated/soc.h>
#include <generated/mem.h>
#include <generated/csr.h>

#define NRV_TARGET_LITEX 1
#define NRV_GPIO_BASE ((uint32_t)CSR_NRV_GPIO_BASE)
#define NRV_GPIO_DIR  (*(volatile uint32_t *)(NRV_GPIO_BASE + 0x000u))
#define NRV_GPIO_OUT  (*(volatile uint32_t *)(NRV_GPIO_BASE + 0x004u))
#define NRV_GPIO_IN   (*(volatile uint32_t *)(NRV_GPIO_BASE + 0x008u))
#define NRV_GPIO_IRQ_MASK (*(volatile uint32_t *)(NRV_GPIO_BASE + 0x00Cu))

#ifdef VMM_BASE                     /* npu_v2 loose port (nrv_vmm_axil) */
#define NRV_VMM_BASE ((uint32_t)VMM_BASE)
#endif

/* LiteX VexRiscv interrupt controller (custom CSRs, see LiteX irq.h) */
#define NRV_LITEX_CSR_IRQ_MASK    0xBC0
#define NRV_LITEX_CSR_IRQ_PENDING 0xFC0
#endif
