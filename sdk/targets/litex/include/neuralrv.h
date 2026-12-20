/**
 * @file neuralrv.h  (TARGET=litex)
 * @brief Umbrella header of the NeuralRV SDK on VexRiscv + LiteX (nrv_soc). Same public API
 * as the own-core SoC for GPIO, UART/printf, timer (millis/delay/periodic), IRQ, 7-segment,
 * I2C; plus the npu_v2 VMM register map (loose port) and CFU macros (tight port).
 * Own-core-only blocks (legacy 4x4 NPU, own DMA, PMU, DHT11 timing) are not included.
 */
#ifndef NEURALRV_H
#define NEURALRV_H
#include "nrv_config.h"
#include "neuralrv_regs.h"
#include "nrv_csr.h"
#include "nrv_irq.h"
#include "nrv_gpio.h"
#include "nrv_uart.h"
#include "nrv_timer.h"
#include "nrv_seg7.h"
#include "nrv_i2c.h"
#include "nrv_vmm_regs.h"     /* NRV_VMM_REG(), CTRL/STATUS bits, cfu_* macros */
#endif
