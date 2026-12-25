/**
 * @file trap.c
 * @brief C-level trap dispatcher: routes timer / external interrupts to registered
 *        handlers and reports unhandled exceptions on the UART.
 */
#include <stddef.h>
#include "nrv_config.h"
#include "nrv_irq.h"
#include "neuralrv_regs.h"

volatile uint32_t nrv_irq_count;
volatile uint32_t nrv_irq_nesting;

static nrv_irq_handler_t s_timer_handler;
static nrv_irq_handler_t s_ext_handler;
static nrv_trap_handler_t s_trap_handler;

void nrv_irq_attach(nrv_irq_t irq, nrv_irq_handler_t fn)
{
    if (irq == NRV_IRQ_TIMER)
        s_timer_handler = fn;
    else if (irq == NRV_IRQ_EXTERNAL)
        s_ext_handler = fn;
}

void nrv_trap_attach(nrv_trap_handler_t fn)
{
    s_trap_handler = fn;
}

static volatile uint32_t s_parked;

void nrv_irq_ext_settle(uint32_t served)
{
    uint32_t others = nrv_irq_ext_enabled() & ~served;
    nrv_irq_ext_clear(others);                     /* the legacy NPU sends a pulse, NPU v2 and DMA hold a level */
    others &= nrv_irq_ext_pending();
    if (others) {
        s_parked |= others;
        nrv_irq_ext_enable(nrv_irq_ext_enabled() & ~others);
    }
}

void nrv_irq_ext_unpark(void)
{
    if (!s_parked)
        return;
    uint32_t s = nrv_irq_save();
    nrv_irq_ext_clear(s_parked);
    uint32_t ready = s_parked & ~nrv_irq_ext_pending();
    s_parked &= ~ready;
    nrv_irq_ext_enable(nrv_irq_ext_enabled() | ready);
    nrv_irq_restore(s);
}

/* Raw, allocation-free UART output usable from trap context. */
static void trap_putc(char c)
{
    while (NRV_UART_STATUS & NRV_UART_STATUS_TX_FULL_Msk) {
    }
    NRV_UART_TXDATA = (uint8_t)c;
}

static void trap_puts(const char *s)
{
    while (*s)
        trap_putc(*s++);
}

static void trap_puthex(uint32_t v)
{
    static const char hex[] = "0123456789abcdef";
    trap_puts("0x");
    for (int i = 28; i >= 0; i -= 4)
        trap_putc(hex[(v >> i) & 0xF]);
}

uint32_t nrv_trap_dispatch(uint32_t mcause, uint32_t mepc, uint32_t *regs)
{
    if (mcause & 0x80000000u) {
        uint32_t code = mcause & 0x7FFFFFFFu;
        nrv_irq_count++;
        nrv_irq_nesting++;
        if (code == NRV_IRQ_TIMER) {
            if (s_timer_handler)
                s_timer_handler();
            else
                nrv_irq_disable(NRV_IRQ_TIMER);     /* level IRQ: avoid a storm */
        } else if (code == NRV_IRQ_EXTERNAL) {
            if (s_ext_handler)
                s_ext_handler();
            else
                nrv_irq_disable(NRV_IRQ_EXTERNAL);
        }
        nrv_irq_nesting--;
        return mepc;
    }

    if (s_trap_handler)
        return s_trap_handler(mcause, mepc, regs);

#if NRV_TRAP_VERBOSE
    trap_puts("\r\n*** NeuralRV trap: mcause=");
    trap_puthex(mcause);
    trap_puts(" mepc=");
    trap_puthex(mepc);
    trap_puts(mcause == 11 ? " (ecall)" : mcause == 2 ? " (illegal instruction)" : "");
    trap_puts(" - halted\r\n");
#else
    (void)regs;
#endif
    for (;;) {
    }
}
