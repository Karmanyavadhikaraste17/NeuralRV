/**
 * @file new.cpp
 * @brief operator new/delete and C++ ABI stubs without libstdc++ (exceptions off).
 */
#include <stdlib.h>
#include <stddef.h>

void *operator new(size_t n) { return malloc(n ? n : 1); }
void *operator new[](size_t n) { return malloc(n ? n : 1); }
void operator delete(void *p) noexcept { free(p); }
void operator delete[](void *p) noexcept { free(p); }
void operator delete(void *p, size_t) noexcept { free(p); }
void operator delete[](void *p, size_t) noexcept { free(p); }

extern "C" void __cxa_pure_virtual(void) { abort(); }
extern "C" int __cxa_guard_acquire(long long *g) { return !*(char *)g; }
extern "C" void __cxa_guard_release(long long *g) { *(char *)g = 1; }
extern "C" void __cxa_guard_abort(long long *) {}
