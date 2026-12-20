/**
 * @file gpio.c
 * @brief GPIO driver implementation (see nrv_gpio.h).
 */
#include "nrv_gpio.h"
#include "nrv_irq.h"

void nrv_gpio_mode(unsigned pin, nrv_gpio_mode_t mode)
{
    if (pin > 31u)
        return;
    uint32_t s = nrv_irq_save();
    if (mode == NRV_GPIO_OUTPUT)
        NRV_GPIO_DIR |= (1u << pin);
    else
        NRV_GPIO_DIR &= ~(1u << pin);
    nrv_irq_restore(s);
}

void nrv_gpio_port_set(uint32_t mask)
{
    uint32_t s = nrv_irq_save();
    NRV_GPIO_OUT |= mask;
    nrv_irq_restore(s);
}

void nrv_gpio_port_clear(uint32_t mask)
{
    uint32_t s = nrv_irq_save();
    NRV_GPIO_OUT &= ~mask;
    nrv_irq_restore(s);
}

void nrv_gpio_port_toggle(uint32_t mask)
{
    uint32_t s = nrv_irq_save();
    NRV_GPIO_OUT ^= mask;
    nrv_irq_restore(s);
}

void nrv_gpio_write(unsigned pin, int level)
{
    if (pin > 31u)
        return;
    if (level)
        nrv_gpio_port_set(1u << pin);
    else
        nrv_gpio_port_clear(1u << pin);
}

int nrv_gpio_read(unsigned pin)
{
    if (pin > 31u)
        return 0;
    uint32_t bit = 1u << pin;
    /* Output pins read back their latch (Arduino semantics); the DE2-115 top does
     * not loop outputs back into GPIO IN. */
    if (NRV_GPIO_DIR & bit)
        return (NRV_GPIO_OUT & bit) ? 1 : 0;
    return (NRV_GPIO_IN & bit) ? 1 : 0;
}

void nrv_gpio_toggle(unsigned pin)
{
    if (pin <= 31u)
        nrv_gpio_port_toggle(1u << pin);
}
