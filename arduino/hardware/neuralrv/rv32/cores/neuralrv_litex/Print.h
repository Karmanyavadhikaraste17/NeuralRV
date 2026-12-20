/**
 * @file Print.h
 * @brief Minimal Arduino-compatible Print base class (print/println/printf).
 */
#ifndef PRINT_H
#define PRINT_H

#include <stddef.h>
#include <stdint.h>
#include <stdarg.h>

class Print {
public:
    virtual ~Print() {}
    virtual size_t write(uint8_t c) = 0;
    virtual size_t write(const uint8_t *buf, size_t n);
    size_t write(const char *s) { return s ? write((const uint8_t *)s, strlen_(s)) : 0; }
    size_t write(const char *buf, size_t n) { return write((const uint8_t *)buf, n); }

    size_t print(const char *s) { return write(s); }
    size_t print(char c) { return write((uint8_t)c); }
    size_t print(unsigned char v, int base = DEC_) { return print((unsigned long)v, base); }
    size_t print(int v, int base = DEC_) { return print((long)v, base); }
    size_t print(unsigned int v, int base = DEC_) { return print((unsigned long)v, base); }
    size_t print(long v, int base = DEC_);
    size_t print(unsigned long v, int base = DEC_);
    size_t print(long long v, int base = DEC_);
    size_t print(unsigned long long v, int base = DEC_);
    size_t print(double v, int digits = 2);
    size_t print(bool b) { return print(b ? "true" : "false"); }

    size_t println(void) { return write("\r\n"); }
    template <typename T> size_t println(T v) { size_t n = print(v); return n + println(); }
    template <typename T> size_t println(T v, int fmt) { size_t n = print(v, fmt); return n + println(); }

    size_t printf(const char *fmt, ...) __attribute__((format(printf, 2, 3)));
    virtual void flush() {}

private:
    enum { DEC_ = 10 };
    static size_t strlen_(const char *s) { size_t n = 0; while (s[n]) n++; return n; }
    size_t printNumber(unsigned long long n, int base);
};

#endif /* PRINT_H */
