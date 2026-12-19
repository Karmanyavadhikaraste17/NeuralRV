/**
 * @file Print.cpp
 * @brief Print implementation (no dynamic memory, no libstdc++).
 */
#include <stdio.h>
#include "Arduino.h"
#include "Print.h"

size_t Print::write(const uint8_t *buf, size_t n)
{
    size_t done = 0;
    while (n--)
        done += write(*buf++);
    return done;
}

size_t Print::printNumber(unsigned long long n, int base)
{
    char buf[8 * sizeof(n) + 1];
    char *p = &buf[sizeof(buf) - 1];
    *p = '\0';
    if (base < 2)
        base = 10;
    do {
        unsigned d = (unsigned)(n % (unsigned)base);
        n /= (unsigned)base;
        *--p = (char)(d < 10 ? '0' + d : 'A' + d - 10);
    } while (n);
    return write(p);
}

size_t Print::print(long v, int base)
{
    return print((long long)v, base);
}

size_t Print::print(unsigned long v, int base)
{
    return printNumber(v, base);
}

size_t Print::print(long long v, int base)
{
    if (base == 10 && v < 0)
        return write((uint8_t)'-') + printNumber((unsigned long long)(-(v + 1)) + 1u, 10);
    return printNumber((unsigned long long)v, base);
}

size_t Print::print(unsigned long long v, int base)
{
    return printNumber(v, base);
}

size_t Print::print(double v, int digits)
{
    size_t n = 0;
    if (isnan(v))
        return print("nan");
    if (isinf(v))
        return print(v < 0 ? "-inf" : "inf");
    if (v < 0) {
        n += write((uint8_t)'-');
        v = -v;
    }
    double rounding = 0.5;
    for (int i = 0; i < digits; i++)
        rounding /= 10.0;
    v += rounding;
    unsigned long long ip = (unsigned long long)v;
    double rem = v - (double)ip;
    n += printNumber(ip, 10);
    if (digits > 0)
        n += write((uint8_t)'.');
    while (digits-- > 0) {
        rem *= 10.0;
        unsigned d = (unsigned)rem;
        n += write((uint8_t)('0' + d));
        rem -= d;
    }
    return n;
}

size_t Print::printf(const char *fmt, ...)
{
    char buf[128];
    va_list ap;
    va_start(ap, fmt);
    int len = vsnprintf(buf, sizeof(buf), fmt, ap);
    va_end(ap);
    if (len < 0)
        return 0;
    if ((size_t)len >= sizeof(buf))
        len = sizeof(buf) - 1;
    return write((const uint8_t *)buf, (size_t)len);
}
