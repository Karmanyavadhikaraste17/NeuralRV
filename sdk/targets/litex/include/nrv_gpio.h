/**
 * @file nrv_gpio.h  (TARGET=litex: same API, includes the LiteX neuralrv_regs.h)
 * @brief GPIO driver: Arduino-style pin API plus whole-port access.
 *
 * Pins 0..31 map to bit n of the GPIO DIR/OUT/IN registers (rtl/gpio.v).
 * On the DE2-115 top (rtl/fpga_top_pipeline.v): pins 0..3 drive LEDG[3:0],
 * pin 8 reads sensor_in. Inputs are 2-flop synchronised.
 */
#ifndef NRV_GPIO_H
#define NRV_GPIO_H

#include <stdint.h>
#include "neuralrv_regs.h"

#ifdef __cplusplus
extern "C" {
#endif

/** Pin direction. */
typedef enum {
    NRV_GPIO_INPUT  = 0,  /**< high impedance input */
    NRV_GPIO_OUTPUT = 1   /**< push-pull output */
} nrv_gpio_mode_t;

/** Configure pin direction (0..31). Out-of-range pins are ignored. */
void nrv_gpio_mode(unsigned pin, nrv_gpio_mode_t mode);
/** Drive an output pin low (0) or high (non-zero). */
void nrv_gpio_write(unsigned pin, int level);
/** Read a pin (returns 0 or 1). Pins configured as output return their output latch. */
int nrv_gpio_read(unsigned pin);
/** Invert an output pin. */
void nrv_gpio_toggle(unsigned pin);

/** Set the whole direction register (1 = output). */
static inline void nrv_gpio_port_dir(uint32_t mask) { NRV_GPIO_DIR = mask; }
/** Write the whole output register. */
static inline void nrv_gpio_port_write(uint32_t value) { NRV_GPIO_OUT = value; }
/** Read the output latch. */
static inline uint32_t nrv_gpio_port_read_out(void) { return NRV_GPIO_OUT; }
/** Read all 32 input pins. */
static inline uint32_t nrv_gpio_port_read(void) { return NRV_GPIO_IN; }
/** Set output bits in @p mask (interrupt-safe read-modify-write). */
void nrv_gpio_port_set(uint32_t mask);
/** Clear output bits in @p mask (interrupt-safe read-modify-write). */
void nrv_gpio_port_clear(uint32_t mask);
/** Toggle output bits in @p mask (interrupt-safe read-modify-write). */
void nrv_gpio_port_toggle(uint32_t mask);

#ifdef __cplusplus
}
#endif
#endif /* NRV_GPIO_H */
