/**
 * @file startup.c
 * @brief C runtime initialisation called from crt0.S before main().
 */
#include <stdint.h>
#include "nrv_config.h"
#include "nrv_uart.h"

typedef void (*nrv_init_fn_t)(void);

extern nrv_init_fn_t __preinit_array_start[], __preinit_array_end[];
extern nrv_init_fn_t __init_array_start[], __init_array_end[];

/** Needed by C++ static destructors when crtbegin.o is not linked. */
__attribute__((weak)) void *__dso_handle = 0;

void __nrv_runtime_init(void);

void __nrv_runtime_init(void)
{
    nrv_uart_init(NRV_UART_BAUD);
    for (nrv_init_fn_t *f = __preinit_array_start; f < __preinit_array_end; f++)
        (*f)();
    for (nrv_init_fn_t *f = __init_array_start; f < __init_array_end; f++)
        (*f)();
}
