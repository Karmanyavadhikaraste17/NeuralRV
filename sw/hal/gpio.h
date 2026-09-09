/* ===================================================================
 * gpio.h — GPIO Driver API
 * =================================================================== */
#ifndef GPIO_H
#define GPIO_H

#include "soc.h"

/* Set direction mask: 1=output, 0=input */
static inline void gpio_set_dir(uint32_t mask)  { GPIO_DIR = mask; }

/* Write value to output pins */
static inline void gpio_write(uint32_t val)     { GPIO_OUT = val; }

/* Read synchronized input pins */
static inline uint32_t gpio_read(void)          { return GPIO_IN; }

/* Set specific bits high (OR) */
static inline void gpio_set(uint32_t bits)      { GPIO_OUT = GPIO_OUT | bits; }

/* Clear specific bits low (AND-NOT) */
static inline void gpio_clear(uint32_t bits)    { GPIO_OUT = GPIO_OUT & ~bits; }

#endif /* GPIO_H */
