/**
 * @file syscalls.c
 * @brief libc retargeting: printf/puts/getchar go to the UART.
 *
 * Works with both C libraries the SDK supports:
 *  - picolibc (Linux distro toolchains): provides stdin/stdout/stderr FILEs.
 *  - newlib / newlib-nano (xPack riscv-none-elf-gcc on Windows): provides the
 *    classic _write/_read/_sbrk/... system call stubs.
 */
#include <stdint.h>
#include <stdio.h>
#include <errno.h>
#include "nrv_config.h"
#include "nrv_uart.h"
#include "neuralrv_regs.h"

extern volatile uint32_t __nrv_tohost;

static void stdio_out(char c)
{
#if NRV_STDIO_CRLF
    if (c == '\n')
        nrv_uart_putc('\r');
#endif
    nrv_uart_putc(c);
}

/** Terminate: flush UART, publish exit code in the tohost word (simulation), park. */
void _exit(int code);
void _exit(int code)
{
    nrv_uart_flush();
    __nrv_tohost = ((uint32_t)code << 1) | 1u;
    for (;;) {
    }
}

#if defined(__PICOLIBC__)
/* ------------------------------------------------------------------ picolibc */
static int nrv_stdio_putc(char c, FILE *f)
{
    (void)f;
    stdio_out(c);
    return (unsigned char)c;
}

static int nrv_stdio_getc(FILE *f)
{
    (void)f;
    return nrv_uart_getc();
}

static FILE nrv_stdio = FDEV_SETUP_STREAM(nrv_stdio_putc, nrv_stdio_getc, NULL, _FDEV_SETUP_RW);
FILE *const stdin  = &nrv_stdio;
FILE *const stdout = &nrv_stdio;
FILE *const stderr = &nrv_stdio;

#else
/* ------------------------------------------------------------- newlib(-nano) */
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

int _write(int fd, const char *buf, int len)
{
    (void)fd;
    for (int i = 0; i < len; i++)
        stdio_out(buf[i]);
    return len;
}

int _read(int fd, char *buf, int len)
{
    (void)fd;
    if (len <= 0)
        return 0;
    buf[0] = (char)nrv_uart_getc();     /* line discipline left to the caller */
    return 1;
}

int _close(int fd)              { (void)fd; return -1; }
int _isatty(int fd)             { (void)fd; return 1; }
int _lseek(int fd, int o, int w){ (void)fd; (void)o; (void)w; return 0; }
int _kill(int pid, int sig)     { (void)pid; (void)sig; errno = EINVAL; return -1; }
int _getpid(void)               { return 1; }

int _fstat(int fd, struct stat *st)
{
    (void)fd;
    st->st_mode = S_IFCHR;
    return 0;
}

void *_sbrk(ptrdiff_t incr)
{
    static char *brk = __heap_start;
    if (brk + incr > __heap_end || brk + incr < __heap_start) {
        errno = ENOMEM;
        return (void *)-1;
    }
    char *prev = brk;
    brk += incr;
    return prev;
}
#endif
