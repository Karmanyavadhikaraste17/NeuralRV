/* runtime.c (TARGET=litex) -- C runtime init, libc retargeting (printf -> LiteX UART),
 * exit (ends litex_sim through sim_finish), trap / interrupt dispatch on VexRiscv + LiteX. */
#include <stdint.h>
#include <stdio.h>
#include <errno.h>
#include "nrv_config.h"
#include "neuralrv_regs.h"
#include "nrv_irq.h"
#include "nrv_uart.h"
#include "nrv_timer.h"

typedef void (*nrv_init_fn_t)(void);
extern nrv_init_fn_t __preinit_array_start[], __preinit_array_end[];
extern nrv_init_fn_t __init_array_start[], __init_array_end[];

void __nrv_runtime_init(void);
void __nrv_runtime_init(void)
{
    nrv_uart_init(NRV_UART_BAUD);
    for (nrv_init_fn_t *f = __preinit_array_start; f < __preinit_array_end; f++) (*f)();
    for (nrv_init_fn_t *f = __init_array_start; f < __init_array_end; f++) (*f)();
}

/* ------------------------------------------------------------------ stdio */
static void stdio_out(char c)
{
#if NRV_STDIO_CRLF
    if (c == '\n') nrv_uart_putc('\r');
#endif
    nrv_uart_putc(c);
}

void _exit(int code);
void _exit(int code)
{
    __asm__ volatile("csrc mstatus, 8");
    printf("\n[nrv] exit(%d)\n", code);
    nrv_uart_flush();
#ifdef CSR_SIM_FINISH_BASE
    sim_finish_finish_write(1);
#endif
    for (;;) { }
}

#if defined(__PICOLIBC__)
static int nrv_stdio_putc(char c, FILE *f) { (void)f; stdio_out(c); return (unsigned char)c; }
static int nrv_stdio_getc(FILE *f) { (void)f; return nrv_uart_getc(); }
static FILE nrv_stdio = FDEV_SETUP_STREAM(nrv_stdio_putc, nrv_stdio_getc, NULL, _FDEV_SETUP_RW);
FILE *const stdin  = &nrv_stdio;
FILE *const stdout = &nrv_stdio;
FILE *const stderr = &nrv_stdio;
#else
#include <sys/stat.h>
extern char __heap_start[], __heap_end[];
int _write(int fd, const char *buf, int len);
int _read(int fd, char *buf, int len);
int _close(int fd);
int _fstat(int fd, struct stat *st);
int _isatty(int fd);
int _lseek(int fd, int off, int whence);
void *_sbrk(ptrdiff_t incr);
int _kill(int pid, int sig);
int _getpid(void);
int _write(int fd, const char *buf, int len) { (void)fd; for (int i = 0; i < len; i++) stdio_out(buf[i]); return len; }
int _read(int fd, char *buf, int len) { (void)fd; if (len <= 0) return 0; buf[0] = (char)nrv_uart_getc(); return 1; }
int _close(int fd) { (void)fd; return -1; }
int _isatty(int fd) { (void)fd; return 1; }
int _lseek(int fd, int o, int w) { (void)fd; (void)o; (void)w; return 0; }
int _kill(int pid, int sig) { (void)pid; (void)sig; errno = EINVAL; return -1; }
int _getpid(void) { return 1; }
int _fstat(int fd, struct stat *st) { (void)fd; st->st_mode = S_IFCHR; return 0; }
void *_sbrk(ptrdiff_t incr)
{
    static char *brk = __heap_start;
    if (brk + incr > __heap_end || brk + incr < __heap_start) { errno = ENOMEM; return (void *)-1; }
    char *prev = brk; brk += incr; return prev;
}
#endif

/* ------------------------------------------------------------------ interrupts */
volatile uint32_t nrv_irq_count;
static nrv_irq_handler_t s_timer_handler, s_ext_handler;
static nrv_trap_handler_t s_trap_handler;
static uint32_t s_ext_mask;          /* NRV_IRQ_SRC_* enabled by the application */
static uint32_t s_ext_pend;          /* latched sources for nrv_irq_ext_pending() */

static inline uint32_t litex_mask_get(void)
{ uint32_t v; __asm__ volatile("csrr %0, 0xBC0" : "=r"(v)); return v; }
static inline void litex_mask_set(uint32_t v) { __asm__ volatile("csrw 0xBC0, %0" :: "r"(v)); }
static inline uint32_t litex_pending(void)
{ uint32_t v; __asm__ volatile("csrr %0, 0xFC0" : "=r"(v)); return v; }

#define LINE(n) (1u << (n))
#ifdef TIMER0_INTERRUPT
#define L_TIMER LINE(TIMER0_INTERRUPT)
#else
#define L_TIMER 0u
#endif
#ifdef UART_INTERRUPT
#define L_UART LINE(UART_INTERRUPT)
#else
#define L_UART 0u
#endif
#ifdef VMM_IRQ_INTERRUPT
#define L_VMM LINE(VMM_IRQ_INTERRUPT)
#else
#define L_VMM 0u
#endif
#ifdef NRV_GPIO_INTERRUPT
#define L_GPIO LINE(NRV_GPIO_INTERRUPT)
#else
#define L_GPIO 0u
#endif

static uint32_t ext_lines(uint32_t src)
{
    uint32_t l = 0;
    if (src & NRV_IRQ_SRC_UART) l |= L_UART;
    if (src & NRV_IRQ_SRC_NPU)  l |= L_VMM;
    if (src & NRV_IRQ_SRC_GPIO) l |= L_GPIO;
    return l;
}

void nrv_irq_attach(nrv_irq_t irq, nrv_irq_handler_t fn)
{
    if (irq == NRV_IRQ_TIMER) s_timer_handler = fn;
    else if (irq == NRV_IRQ_EXTERNAL) s_ext_handler = fn;
}
void nrv_trap_attach(nrv_trap_handler_t fn) { s_trap_handler = fn; }

void nrv_irq_enable(nrv_irq_t irq)
{
    uint32_t s = nrv_irq_save();
    if (irq == NRV_IRQ_TIMER) litex_mask_set(litex_mask_get() | L_TIMER);
    else litex_mask_set(litex_mask_get() | ext_lines(s_ext_mask ? s_ext_mask : NRV_IRQ_SRC_UART));
    nrv_csr_set(NRV_CSR_MIE, NRV_MIE_MEIE);
    nrv_irq_restore(s);
}

void nrv_irq_disable(nrv_irq_t irq)
{
    uint32_t s = nrv_irq_save();
    if (irq == NRV_IRQ_TIMER) litex_mask_set(litex_mask_get() & ~L_TIMER);
    else litex_mask_set(litex_mask_get() & ~(L_UART | L_VMM | L_GPIO));
    nrv_irq_restore(s);
}

void nrv_irq_ext_enable(uint32_t mask)
{
    uint32_t s = nrv_irq_save();
    s_ext_mask = mask;
    uint32_t m = litex_mask_get() & ~(L_UART | L_VMM | L_GPIO);
    litex_mask_set(m | ext_lines(mask));
#ifdef CSR_VMM_IRQ_BASE
    vmm_irq_ev_enable_write((mask & NRV_IRQ_SRC_NPU) ? 1 : 0);
#endif
#ifdef CSR_NRV_GPIO_EV_ENABLE_ADDR
    nrv_gpio_ev_enable_write((mask & NRV_IRQ_SRC_GPIO) ? 1 : 0);
#endif
    nrv_irq_restore(s);
}
uint32_t nrv_irq_ext_enabled(void) { return s_ext_mask; }
uint32_t nrv_irq_ext_pending(void)
{
    uint32_t p = s_ext_pend, l = litex_pending();
    if (l & L_UART) p |= NRV_IRQ_SRC_UART;
    if (l & L_VMM)  p |= NRV_IRQ_SRC_NPU;
    if (l & L_GPIO) p |= NRV_IRQ_SRC_GPIO;
    return p;
}
void nrv_irq_ext_clear(uint32_t mask)
{
    s_ext_pend &= ~mask;
#ifdef CSR_NRV_GPIO_EV_PENDING_ADDR
    if (mask & NRV_IRQ_SRC_GPIO) nrv_gpio_ev_pending_write(1);
#endif
}

extern void __nrv_uart_rx_isr(void);      /* uart.c (ring buffer when RX IRQ is on) */
extern int  __nrv_uart_rx_irq_on;

static void trap_puthex(uint32_t v)
{
    static const char hex[] = "0123456789abcdef";
    nrv_uart_puts("0x");
    for (int i = 28; i >= 0; i -= 4) nrv_uart_putc(hex[(v >> i) & 0xF]);
}

uint32_t nrv_trap_dispatch(uint32_t mcause, uint32_t mepc, uint32_t *regs)
{
    if (mcause & 0x80000000u) {
        nrv_irq_count++;
        uint32_t pend = litex_pending() & litex_mask_get();
        if (pend & L_TIMER) {
            timer0_ev_pending_write(1);
            if (s_timer_handler) s_timer_handler();
            else litex_mask_set(litex_mask_get() & ~L_TIMER);
        }
        uint32_t ext = pend & (L_UART | L_VMM | L_GPIO);
        if (ext) {
            if ((ext & L_UART) && __nrv_uart_rx_irq_on) { __nrv_uart_rx_isr(); ext &= ~L_UART; }
            if (ext & L_VMM)  s_ext_pend |= NRV_IRQ_SRC_NPU;
            if (ext & L_GPIO) s_ext_pend |= NRV_IRQ_SRC_GPIO;
            if (ext & L_UART) s_ext_pend |= NRV_IRQ_SRC_UART;
            if (ext) {
                if (s_ext_handler) s_ext_handler();
                else litex_mask_set(litex_mask_get() & ~ext);   /* no handler: avoid a storm */
#ifdef CSR_NRV_GPIO_EV_PENDING_ADDR
                if (ext & L_GPIO) nrv_gpio_ev_pending_write(1);
#endif
            }
        }
        return mepc;
    }
    if (s_trap_handler) return s_trap_handler(mcause, mepc, regs);
#if NRV_TRAP_VERBOSE
    nrv_uart_puts("\r\n*** NeuralRV trap: mcause=");
    trap_puthex(mcause);
    nrv_uart_puts(" mepc=");
    trap_puthex(mepc);
    nrv_uart_puts("\r\n");
#endif
    _exit(128 + (int)(mcause & 0x1F));
    return mepc;
}
