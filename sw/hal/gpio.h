/**
 * ============================================================================
 * @file gpio.h
 * @brief General Purpose Input/Output (GPIO) Hardware Abstraction Layer
 *
 * @details
 * This header provides inline convenience functions for configuring and accessing
 * the 32-bit memory-mapped General Purpose Input/Output (GPIO) peripheral on the
 * NeuralRV SoC.
 *
 * Hardware Characteristics:
 *   - Direction Control (GPIO_DIR): 32-bit bitmask where 1 configures the pin as
 *     an active output driver, and 0 configures high-impedance input mode.
 *   - Synchronized Inputs (GPIO_IN): External signals are sampled through a
 *     two-stage flip-flop synchronizer in RTL to prevent metastability.
 *   - Latched Outputs (GPIO_OUT): 32-bit register holding active output states.
 * ============================================================================
 */

#ifndef GPIO_H
#define GPIO_H

#include "soc.h"

/**
 * @brief Configure GPIO pin direction mask.
 *
 * Sets the direction of all 32 GPIO pins simultaneously.
 *
 * @param mask 32-bit bitmask where bit value 1 = Output, bit value 0 = Input.
 */
static inline void gpio_set_dir(uint32_t mask) {
    GPIO_DIR = mask;
}

/**
 * @brief Write 32-bit value to GPIO output register.
 *
 * Updates all output pins configured as outputs to the specified logic levels.
 *
 * @param val 32-bit output state (1 = High / VDD, 0 = Low / GND).
 */
static inline void gpio_write(uint32_t val) {
    GPIO_OUT = val;
}

/**
 * @brief Read synchronized logic values from GPIO input pins.
 *
 * Reads external pin states synchronized across the SoC bus clock domain.
 *
 * @return 32-bit snapshot of input pin levels.
 */
static inline uint32_t gpio_read(void) {
    return GPIO_IN;
}

/**
 * @brief Atomically assert specific GPIO output bits high (bitwise OR).
 *
 * Modifies only the designated pin positions without disturbing others.
 *
 * @param bits Bitmask of pins to drive High (1).
 */
static inline void gpio_set(uint32_t bits) {
    GPIO_OUT = GPIO_OUT | bits;
}

/**
 * @brief Atomically clear specific GPIO output bits low (bitwise AND-NOT).
 *
 * Drives designated pin positions Low (0) without disturbing others.
 *
 * @param bits Bitmask of pins to drive Low (0).
 */
static inline void gpio_clear(uint32_t bits) {
    GPIO_OUT = GPIO_OUT & ~bits;
}

#endif /* GPIO_H */

