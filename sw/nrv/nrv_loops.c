/* nrv_loops.c - runtime half of nrvcc.py: sums computed ahead of the loop that uses them. */
#include "nrv_loops.h"

static int64_t s_buf[NRV_STREAM_WORDS / 2];
static int     s_active;                               /* sums that still have results to come */
static uint8_t s_granted;

static void turn_off(nrv_stream_t *s) { if (!s->off) s_active--; s->off = 1; }

void nrv__stream_open(nrv_stream_t *s, const nrv_nest_t *q, int ty, int nout, int part, int parts)
{
    /* a function called from inside another marked loop finds the buffer in use: its loops run in C */
    if (part == 0) s_granted = s_active == 0;
    s->nest = *q;
    s->nest.ty = (uint8_t)ty;
    s->cap = (uint32_t)(NRV_STREAM_WORDS / 2 / parts);
    s->buf = s_buf + (uint32_t)part * s->cap;
    s->nest.y = s->buf;
    if (ty != NRV_Y64) s->cap *= 2;
    s->nout = (uint8_t)nout;
    s->k = s->m = s->done = 0;
    s->off = 0;
    s_active++;
    s->total = 1;
    int ok = s_granted && ty != NRV_NONE && q->ta != NRV_NONE && q->tx != NRV_NONE;
    for (int i = 0; i < q->nd; i++) {
        if (q->d[i].n <= 0) ok = 0;
        if (i < nout) s->total *= (uint32_t)q->d[i].n;
    }
    if (!ok) turn_off(s);
}

void nrv__stream_empty(nrv_stream_t *s)
{
    if (s->done >= s->total) turn_off(s);              /* that was the last one */
}

void nrv__stream_guard(nrv_stream_t *s, const void *p, size_t size, const int32_t *st)
{
    const nrv_nest_t *q = &s->nest;
    const char *lo = (const char *)p, *hi = lo + size;
    if (s->off)
        return;
    for (int i = 0; i < s->nout; i++) {
        intptr_t e = (intptr_t)(q->d[i].n - 1) * st[i] * (intptr_t)size;
        if (e < 0) lo += e; else hi += e;
    }
    for (int j = 0; j < 2; j++) {                      /* the two operands */
        const char *l = (const char *)(j ? q->x : q->a), *h;
        int es = (j ? q->tx : q->ta) == NRV_I16 ? 2 : 1;
        h = l + es;
        for (int i = 0; i < q->nd; i++) {
            intptr_t e = (intptr_t)(q->d[i].n - 1) * (j ? q->d[i].sx : q->d[i].sa) * es;
            if (e < 0) l += e; else h += e;
        }
        if (lo < h && l < hi) turn_off(s);
    }
}

int nrv__stream_fill(nrv_stream_t *s)
{
    const uint32_t cap = s->cap;
    nrv_nest_t q = s->nest;
    const int ea = q.ta == NRV_I16 ? 2 : 1, ex = q.tx == NRV_I16 ? 2 : 1;
    uint32_t rest = s->done, size = 1;
    int open = 1;
    /* as many of the inner output loops as fit the buffer, then part of the next one; those further out stand still */
    for (int i = s->nout - 1; i >= 0; i--) {
        nrv_loop_t *l = &q.d[i];
        uint32_t n = (uint32_t)l->n, at = rest % n, take = 1;
        rest /= n;
        q.a = (const char *)q.a + (intptr_t)at * l->sa * ea;
        q.x = (const char *)q.x + (intptr_t)at * l->sx * ex;
        if (open) {
            take = n - at < cap / size ? n - at : cap / size;
            open = take == n;
        }
        l->n = (int32_t)take; l->sy = (int32_t)size;
        size *= take;
    }
    for (int i = s->nout; i < q.nd; i++)
        q.d[i].sy = 0;
    /* the operands do not change during the loop: weights loaded for one piece serve the next ones too */
    nrv__hold(s->done ? 2 : 1);
    int rc = nrv__go(&q);
    nrv__hold(0);
    if (rc != 1) {
        turn_off(s);
        return 0;
    }
    s->k = 0; s->m = size;
    s->done += size;
    return 1;
}

int nrv__once(const nrv_nest_t *q, int n)
{
    for (int i = 0; i < n; i++) {
        uint32_t step = (uint32_t)(q->d[i].sy < 0 ? -q->d[i].sy : q->d[i].sy), reach = 0;
        if (q->d[i].n < 2) continue;
        for (int j = 0; j < n; j++) {                   /* how far the loops with smaller steps can move the output */
            uint32_t other = (uint32_t)(q->d[j].sy < 0 ? -q->d[j].sy : q->d[j].sy);
            if (j != i && q->d[j].n > 1 && (other < step || (other == step && j < i)))
                reach += other * (uint32_t)(q->d[j].n - 1);
        }
        if (step <= reach) return 0;
    }
    return 1;
}
