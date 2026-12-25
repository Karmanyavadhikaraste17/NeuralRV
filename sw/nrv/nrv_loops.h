/*
 * nrv_loops.h - what the code written by nrvcc.py calls. Not for use by hand: write plain loops with
 * `#pragma nrv` in front, or call the functions of nrv.h.
 */
#ifndef NRV_LOOPS_H
#define NRV_LOOPS_H
#include "nrv.h"
#ifdef __cplusplus
#error "nrvcc translates C files; in C++ call the functions of nrv.h"
#endif

/* Sums computed ahead of the loop that uses them. All marked loops of a program share one buffer of this
 * many 32-bit words (-DNRV_STREAM_WORDS=...: a larger one means fewer, longer runs of the array). */
#ifndef NRV_STREAM_WORDS
#define NRV_STREAM_WORDS 1024
#endif
typedef struct {                        /* one sum; lives on the stack of the function with the loop */
    nrv_nest_t nest;                    /* d[0 .. nout) = loops around the sum, outermost first */
    uint32_t   k, m;                    /* next result in buf, results in buf */
    uint32_t   done, total;             /* sums delivered or in buf; all */
    uint32_t   cap;                     /* results that fit buf */
    uint8_t    nout, off;
    int32_t    value;                   /* the sum just delivered (32 or 64 bits) */
    int64_t    wide;
    int64_t   *buf;
} nrv_stream_t;

/* number `part` of the `parts` sums of one nest */
void nrv__stream_open(nrv_stream_t *s, const nrv_nest_t *q, int ty, int nout, int part, int parts);
/* the loop also writes elements of `size` bytes at p + sum i*st[]: they must not touch the operands */
void nrv__stream_guard(nrv_stream_t *s, const void *p, size_t size, const int32_t *st);
int  nrv__stream_fill(nrv_stream_t *s);
void nrv__stream_empty(nrv_stream_t *s);

/* 1: the next sum is in s->value / s->wide; 0: compute it yourself */
static inline int nrv__stream(nrv_stream_t *s)
{
    if (s->off || (s->k == s->m && !nrv__stream_fill(s)))
        return 0;
    if (s->nest.ty == NRV_Y64) s->wide = s->buf[s->k];
    else s->value = ((const nrv_y32_t *)(const void *)s->buf)[s->k];
    if (++s->k == s->m) nrv__stream_empty(s);
    return 1;
}
#define NRV__VALUE(s, t) (sizeof(t) == 8 ? (__typeof__(t))(s).wide : (__typeof__(t))(s).value)

/* loop trip counts */
static inline int nrv__steps(int range, int step) { return range <= 0 ? 0 : (int)(((unsigned)range + (unsigned)step - 1u) / (unsigned)step); }
static inline int nrv__trips(int n) { return n < 0 ? 0 : n; }

/* 1: the first n loops of the nest never write the same output twice. For Y = sum the C loop keeps the last
 * value, the library would add them all. */
int nrv__once(const nrv_nest_t *q, int n);

/* links the optional parts of the library that these operand types and loops can use */
#define NRV__LINK_FOR(ta, tx, sums) do { NRV__LINK(ta, tx); if ((sums) > 1) nrv__use_columns(); } while (0)
#endif
