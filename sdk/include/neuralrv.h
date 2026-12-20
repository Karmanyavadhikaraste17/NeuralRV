/**
 * @file neuralrv.h
 * @brief NeuralRV SDK umbrella header - include this one file in applications.
 *
 * @code
 * #include <neuralrv.h>
 * int main(void) {
 *     nrv_gpio_mode(NRV_LED0, NRV_GPIO_OUTPUT);
 *     for (;;) { nrv_gpio_toggle(NRV_LED0); nrv_delay_ms(500); }
 * }
 * @endcode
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
#include "nrv_npu.h"
#include "nrv_dma.h"
#include "nrv_dht11.h"
#include "nrv_pmu.h"
#include "nrv_i2c.h"
#include "nrv_spi_soft.h"
#include "nrv_ina2xx.h"
#include "nrv_accel.h"

#endif /* NEURALRV_H */
