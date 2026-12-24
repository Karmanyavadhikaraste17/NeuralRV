/**
 * @file nrv_print.h
 * @brief Text and whole numbers on the UART without printf.
 *
 * printf costs about 2 KB of program memory with picolibc and 6 KB with newlib-nano; these
 * helpers cost about 150 bytes. Useful when the 32 KB program memory gets tight.
 */
#ifndef NRV_PRINT_H
#define NRV_PRINT_H
#include "nrv_uart.h"

/** Write a string. */
static inline void nrv_print(const char *s) { nrv_uart_puts(s); }

/** Write @p v in decimal, right-aligned in at least @p width characters. */
static __attribute__((noinline, unused)) void nrv_print_u32(uint32_t v, int width)
{
    char t[12];
    int i = 11;
    t[i] = 0;
    do t[--i] = (char)('0' + v % 10u); while (v /= 10u);
    for (width -= 11 - i; width > 0; width--) nrv_uart_putc(' ');
    nrv_uart_puts(t + i);
}

/** Write a signed number in decimal. */
static inline void nrv_print_int(int32_t v)
{
    if (v < 0) nrv_uart_putc('-');
    nrv_print_u32(v < 0 ? 0u - (uint32_t)v : (uint32_t)v, 1);
}
#endif
