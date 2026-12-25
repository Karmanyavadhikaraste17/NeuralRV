/*
 * nrv_core.c - runs one multiply-accumulate loop nest (nrv_core.h) on whatever is there:
 * the N x N array of the NeuralRV NPU v2 (N = 4, 8, 16), the CFU of the LiteX build, or plain C.
 *
 * How a nest is mapped onto the array
 *   loops are sorted by which pointers they move:
 *     K  (sum loops)      y does not move              -> streamed, N bytes per step
 *     M  (weight loops)   y moves, x does not          -> array rows
 *     N  (vector loops)   y and x move, a does not     -> successive jobs
 *     B  (batch loops)    the rest                     -> outermost, same mapping each time
 *   the planner picks, by predicted cycles:
 *     swap    a and x exchange roles (multiplication commutes)
 *     shared  a vector loop that slides over a sum loop (every filter / convolution) loads one
 *             long window; each job starts further inside it instead of copying the overlap again
 *     shifted the N rows hold N shifted copies of one filter, so one job gives N outputs
 *     order   weights stay and data streams, or the other way round
 *     slabs   sums longer than the weight memory are cut; partial sums stay in the array
 *   int16 operands are split into a signed high byte and an unsigned low byte (no copy: only
 *   pointers and strides change) and recombined exactly.
 *
 * Written for a CPU with a 512-byte instruction cache and write-through data memory: plans are
 * remembered per shape, inner loops are few and short, words are assembled in registers.
 */
#include "nrv_core.h"

typedef nrv_y32_t y32_t;
typedef int64_t  __attribute__((may_alias)) y64_t;
typedef uint32_t __attribute__((may_alias)) w32_t;

#ifndef NRV_PLANS
#define NRV_PLANS     6                /* remembered shapes (about 400 bytes each) */
#endif
#define NRV_KEEP_MAX  8                /* promised-constant ranges */
#define NRV_RES_MAX   8                /* weight sets resident in the array */
#define INF 0xFFFFFFFFu
#ifndef NRV_USE_CFU                    /* the NeuralRV core has no CFU: leave that code out */
#if defined(__riscv) && !defined(NRV_TARGET_LITEX) && !defined(NRV_PORT)
#define NRV_USE_CFU 0
#else
#define NRV_USE_CFU 1
#endif
#endif

/* =================================================== nest in internal form
 * Strides of a and x are in BYTES here, y in elements. d[] = B, M, N, K loops (outer -> inner). */
typedef struct {
    const uint8_t *a, *x;
    uint8_t       *y;
    nrv_loop_t     d[NRV_MAX_LOOPS];
    uint8_t        nb, nm, nn, nk;
    uint8_t        ta, tx, ty, sh;     /* sh: weight of this partial result (int16 split) */
    uint8_t        axor, w4;
} nest_t;

#define B_(q) ((q)->d)
#define M_(q) ((q)->d + (q)->nb)
#define N_(q) ((q)->d + (q)->nb + (q)->nm)
#define K_(q) ((q)->d + (q)->nb + (q)->nm + (q)->nn)
enum { FY, FA, FX };

/* one operand along the K loops: `run` bytes `step` apart, repeated by the `no` outer loops */
typedef struct { uint32_t run; int32_t step; uint8_t no, f, direct; } side_t;

typedef struct {
    nest_t   q;                        /* nest, loops reordered for the choice below */
    side_t   as, xs;
    uint32_t K, kt, win, valid;        /* sum length; padded length / N; bytes between jobs of a window; window length */
    uint32_t rows, blocks, vecs, G, nt;/* array rows; groups of N rows; jobs per block; jobs per window loop; its trip count */
    uint32_t S, ks, wcap, xcap;        /* slabs, slab length, memory capacities (all in kt units) */
    uint32_t bpr, vpl, per, wl, xl, step; /* blocks / jobs per load; loads per window; weight, data loads; job distance */
    uint32_t batch;                    /* windows (outer vector loop) loaded and run together */
    int32_t  gy, ys, yb;               /* y distance between jobs, rows, blocks (valid if regular) */
    uint32_t est, serial, load;        /* predicted cycles; layout number; cycles of est that load weights */
    uint8_t  swapped, shared, R, weights_out, kept, L, Q, regular;
    uint8_t  cols;                     /* 2-D window kept as columns of this many bytes (0 = no) */
} map_t;

typedef struct {
    nrv_loop_t d[NRV_MAX_LOOPS];       /* key: the nest exactly as the caller wrote it */
    uint32_t   meta;                   /*      types, alignment, constness, part, forced back-end */
    uint8_t    where, parts;
    int32_t    da, dx, dy;             /* pointer moves done by canon() / swap / split */
    intptr_t   lo[3], hi[3];           /* extents relative to y, a, x */
    uint32_t   cpu_est, est;
    map_t      m;
} plan_t;

/* ------------------------------------------------------------------ state */
static nrv_hw_t          s_hw;
static nrv_cost_t        s_cost;
static const nrv_hal_t  *s_hal;
static nrv_info_t        s_info;
static int8_t            s_force = -1;
static uint8_t           s_ready, s_nres, s_victim, s_hold;
static void            (*s_checker)(const nrv_nest_t *u);   /* set by nrv_check(): costs nothing if never used */
static uint8_t           s_nkeep;
static uint32_t          s_check_err, s_wtop, s_min_macs;
static plan_t            s_plan[NRV_PLANS];
static struct { const uint8_t *p; size_t n; } s_keep[NRV_KEEP_MAX];
static struct { uint32_t serial; const uint8_t *a; uint32_t base; } s_res[NRV_RES_MAX];
static uint32_t          s_serial;
/* Where packed bytes go: Q consecutive words of array memory, then a jump. w/sh: word being built.
 * Everything is xor-ed with x4 on the way out (0x80808080 stores unsigned bytes minus 128). */
typedef struct { volatile uint32_t *d; uint32_t jump, q, Q, x4, w, sh; } sink_t;

/* Two optional parts, about 1 KB each, that end up in a program only if it calls nrv__use_split() or
 * nrv__use_columns(): 16-bit and unsigned x unsigned operands; fast gathering of 2-D image windows. */
static int  (*s_part)(nest_t *p, const nest_t *q, int i);
static int  (*s_window)(const nest_t *q);
static void (*s_columns)(sink_t *o, const map_t *m, const uint8_t *base, uint32_t e, uint32_t n);
#define NRV_SEEN 9                                     /* plan_t.where: shape seen once, not planned yet */
static const int8_t      k_one = 1;
static nrv_run_t         s_run;        /* the burst being prepared */

const nrv_info_t *nrv_last(void) { return &s_info; }
const nrv_cost_t *nrv_cost(void) { nrv_begin(); return &s_cost; }
const nrv_hw_t   *nrv_hw(void) { nrv_begin(); return &s_hw; }
uint32_t nrv_check_errors(void) { return s_check_err; }

static void evict(void) { s_nres = 0; s_wtop = 0; }
void nrv_evict(void) { evict(); }
static void forget(void) { s_min_macs = ((uint32_t)s_cost.call << 4) / (s_cost.cpu_mac + 1u) + 1; for (int i = 0; i < NRV_PLANS; i++) s_plan[i].meta = 0; evict(); }
void nrv_force(int where) { s_force = (int8_t)where; }
void nrv_set_cost(const nrv_cost_t *c) { nrv_begin(); if (c) s_cost = *c; forget(); }

void nrv_begin(void)
{
    if (s_ready)
        return;
    s_ready = 1;
    if (!s_hal)
        s_hal = &nrv_builtin_hal;
    s_cost = nrv_builtin_cost;
    s_hw = (nrv_hw_t){0};
    forget();
    if (s_hal->probe && s_hal->probe(&s_hw) != 0)
        s_hw = (nrv_hw_t){0};
    /* an array this code cannot drive is worse than none */
    if (s_hw.n < 4 || s_hw.n > 16 || (s_hw.n & (s_hw.n - 1)) || !s_hal->run || !s_hw.w || !s_hw.x)
        s_hw.has_array = 0;
    if (!s_hal->cfu_dot || !NRV_USE_CFU)
        s_hw.has_cfu = 0;
}

void nrv_set_hal(const nrv_hal_t *hal) { s_hal = hal; s_ready = 0; nrv_begin(); }

/* -------------------------------------------------------- constant memory */
#if defined(__riscv)
extern const uint8_t __nrv_rodata_start[] __attribute__((weak));
extern const uint8_t __nrv_rodata_end[] __attribute__((weak));
#endif

int nrv_keep(const void *p, size_t bytes)
{
    if (!p || !bytes)
        return NRV_LIB_E_ARG;
    int i = 0;
    while (i < s_nkeep && s_keep[i].p != p) i++;
    if (i == NRV_KEEP_MAX)
        return NRV_LIB_E_ARG;
    if (i == s_nkeep) s_nkeep++;
    s_keep[i].p = (const uint8_t *)p;
    s_keep[i].n = bytes;
    evict();
    return NRV_LIB_OK;
}

void nrv_unkeep(const void *p)
{
    for (int i = 0; i < s_nkeep; )
        if (!p || s_keep[i].p == p) s_keep[i] = s_keep[--s_nkeep];
        else i++;
    evict();
}

static int is_kept(const uint8_t *lo, const uint8_t *hi)
{
#if defined(__riscv)
    if (__nrv_rodata_start && lo >= __nrv_rodata_start && hi < __nrv_rodata_end)
        return 1;                              /* a C `const` array: it cannot change */
#endif
    for (int i = 0; i < s_nkeep; i++)
        if (lo >= s_keep[i].p && hi < s_keep[i].p + s_keep[i].n)
            return 1;
    return 0;
}

/* ================================================================ helpers */
static inline __attribute__((always_inline)) int32_t fld(const nrv_loop_t *l, int f) { return f == FY ? l->sy : f == FA ? l->sa : l->sx; }
/* the C library's memcpy is a byte loop here; structures are copied by words */
static void copy_nest(nest_t *d, const nest_t *s)
{
    w32_t *a = (w32_t *)(void *)d;
    const w32_t *b = (const w32_t *)(const void *)s;
    for (uint32_t n = sizeof *d / 4; n; n--) *a++ = *b++;
}
static __attribute__((noinline)) void set(nrv_loop_t *a, const nrv_loop_t *b)
{
    int32_t n = b->n, y = b->sy, u = b->sa, x = b->sx;
    a->n = n; a->sy = y; a->sa = u; a->sx = x;
}

static uint32_t mul16(uint32_t n, uint32_t c) { return (n >> 4) * c + (((n & 15u) * c) >> 4); }
static uint32_t addsat(uint32_t a, uint32_t b) { return a + b < a ? INF : a + b; }
static int esize(int t) { return t == NRV_I16 ? 2 : 1; }

static uint32_t count(const nrv_loop_t *d, int nd)
{
    uint32_t c = 1;
    while (nd--)
        c *= (uint32_t)(d++)->n;
    return c;
}

/* offset of linear index i of a group of loops (last loop fastest) */
static int32_t off(const nrv_loop_t *d, int nd, uint32_t i, int f)
{
    int32_t o = 0;
    if (!i)
        return 0;
    while (nd > 1) {
        uint32_t n = (uint32_t)d[--nd].n, q = i / n;
        o += (int32_t)(i - q * n) * fld(&d[nd], f);
        i = q;
    }
    return nd ? o + (int32_t)i * fld(d, f) : 0;
}

/* sort loops into B, M, N, K (large strides outside) and merge loops that are really one */
static void canon(nest_t *q, const nrv_loop_t *src, int nd)
{
    int o = 0;
    uint8_t cnt[4];
    for (int c = 0; c < 4; c++) {
        int first = o;
        for (int i = 0; i < nd; i++) {
            nrv_loop_t l;
            set(&l, &src[i]);
            int cls = l.sy == 0 ? 3 : l.sx == 0 ? 1 : l.sa == 0 ? 2 : 0;
            if (l.n == 1 || cls != c)
                continue;
            if (l.sx < 0 || (l.sx == 0 && l.sa < 0 && l.sy == 0)) {   /* data pointer walks forwards */
                q->a += (l.n - 1) * l.sa; q->x += (l.n - 1) * l.sx;
                q->y += (l.n - 1) * l.sy * (q->ty == NRV_Y64 ? 8 : 4);
                l.sa = -l.sa; l.sx = -l.sx; l.sy = -l.sy;
            }
            int32_t key = c == 1 ? (l.sa < 0 ? -l.sa : l.sa) : l.sx;
            int j = o++;
            for (; j > first; j--) {
                const nrv_loop_t *p = &q->d[j - 1];
                if ((c == 1 ? (p->sa < 0 ? -p->sa : p->sa) : p->sx) >= key)
                    break;
                set(&q->d[j], p);
            }
            set(&q->d[j], &l);
        }
        for (int i = first; c && i + 1 < o; ) {
            nrv_loop_t *u = &q->d[i], *v = u + 1;
            if (u->sy == v->n * v->sy && u->sa == v->n * v->sa && u->sx == v->n * v->sx) {
                v->n *= u->n;
                for (int j = i; j + 1 < o; j++)
                    set(&q->d[j], &q->d[j + 1]);
                o--;
            } else
                i++;
        }
        cnt[c] = (uint8_t)(o - first);
    }
    q->nb = cnt[0]; q->nm = cnt[1]; q->nn = cnt[2]; q->nk = cnt[3];
}

/* ============================================================ plain C path
 * Only for direct nrv_mac() users and for nrv_check(): the easy functions have their own loops. */
static int32_t load(const uint8_t *p, int t)
{
    return t == NRV_I8 ? *(const int8_t *)p : t == NRV_U8 ? *p : (int32_t)((uint32_t)p[0] | (uint32_t)(int32_t)(int8_t)p[1] << 8);
}

/* verify = 1: compare instead of writing; returns the number of differences */
static uint32_t run_cpu(const nest_t *q, int add, int verify)
{
    int no = q->nb + q->nm + q->nn, nd = no + q->nk;
    int32_t i1[NRV_MAX_LOOPS + 1] = {0};
    const uint8_t *a = q->a, *x = q->x;
    int32_t yo = 0;
    uint32_t bad = 0;
    int in = q->nk ? nd - 1 : nd;                      /* innermost sum loop runs as a tight loop */
    int32_t kn = q->nk ? q->d[in].n : 1, ka = q->nk ? q->d[in].sa : 0, kx = q->nk ? q->d[in].sx : 0;
    int i8 = q->ta == NRV_I8 && q->tx == NRV_I8;
    int64_t s = 0;
    for (;;) {
        const uint8_t *p = a, *r = x;
        if (i8)
            for (int32_t k = kn; k; k--, p += ka, r += kx) s += *(const int8_t *)p * *(const int8_t *)r;
        else
            for (int32_t k = kn; k; k--, p += ka, r += kx) s += (int64_t)load(p, q->ta) * load(r, q->tx);
        int i = in - 1;
        for (; i >= 0; i--) {
            if (i == no - 1) {                         /* a sum is complete */
flush:          if (q->ty == NRV_Y64) {
                    y64_t *y = (y64_t *)(void *)q->y + yo;
                    if (verify) bad += *y != s; else *y = add ? (int64_t)((uint64_t)*y + (uint64_t)s) : s;
                } else {
                    y32_t *y = (y32_t *)(void *)q->y + yo;
                    uint32_t v = (uint32_t)s;
                    if (verify) bad += *y != (int32_t)v; else *y = (int32_t)(add ? (uint32_t)*y + v : v);
                }
                s = 0;
                if (i < 0)
                    return bad;
            }
            const nrv_loop_t *l = &q->d[i];
            if (++i1[i] < l->n) { a += l->sa; x += l->sx; yo += l->sy; break; }
            i1[i] = 0;
            a -= (l->n - 1) * l->sa; x -= (l->n - 1) * l->sx; yo -= (l->n - 1) * l->sy;
        }
        if (i < 0) {
            if (no == 0) goto flush;
            return bad;
        }
    }
}

/* ================================================================ packing */
static side_t side(const nrv_loop_t *k, int nk, int f)
{
    side_t s = { 1, 1, 0, (uint8_t)f, 0 };
    if (nk) {
        int i = nk - 1;
        s.run = (uint32_t)k[i].n;
        s.step = fld(&k[i], f);
        for (i--; i >= 0 && fld(&k[i], f) == (int32_t)s.run * s.step; i--)
            s.run *= (uint32_t)k[i].n;
        s.no = (uint8_t)(i + 1);
    }
    return s;
}

/* Three small loops do all the copying. They are separate functions and compiled for speed because
 * each one must run from a 512-byte instruction cache; every store is a bus write on the target,
 * so words are assembled in a register. */
#define HOT_ATTR __attribute__((noinline, optimize("O2")))
#define HOT static HOT_ATTR
#define PUT(v) do { *d = (v) ^ x4; if (--q) d++; else { d += jump; q = Q; } } while (0)
#define SINK_IN  volatile uint32_t *d = o->d; const uint32_t jump = o->jump, Q = o->Q, x4 = o->x4; uint32_t q = o->q
#define SINK_OUT o->d = d; o->q = q

/* n bytes of value v */
HOT void k_fill(sink_t *o, uint32_t n, uint32_t v)
{
    SINK_IN;
    uint32_t w = o->w, sh = o->sh;
    for (; n && sh; n--) {
        w |= v << sh;
        if ((sh += 8) == 32) { PUT(w); w = 0; sh = 0; }
    }
    for (; n >= 4; n -= 4)
        PUT(v * 0x01010101u);
    for (; n; n--, sh += 8)
        w |= v << sh;
    o->w = w; o->sh = sh;
    SINK_OUT;
}

/* n contiguous bytes at any alignment, starting on a word boundary of the sink; returns bytes done */
HOT uint32_t k_words(sink_t *o, const uint8_t *p, uint32_t n)
{
    SINK_IN;
    uint32_t m = (uint32_t)(uintptr_t)p & 3u, h = (4 - m) & 3u, have = 0;
    if (n < 4)
        return 0;
    n = ((n - h) & ~3u) + h;
    for (uint32_t c = 0; c < h; c++) have |= (uint32_t)p[c] << (8 * c);
    const w32_t *a = (const w32_t *)(const void *)(p + h), *e = (const w32_t *)(const void *)(p + n);
    if (m)
        for (uint32_t up = 8 * h, dn = 8 * m; a != e; ) {
            uint32_t v = *a++;
            PUT(have | v << up);
            have = v >> dn;
        }
    else if (Q == 1)
        for (; a != e; d += jump)
            *d = *a++ ^ x4;
    else
        while (a != e)
            PUT(*a++);
    SINK_OUT;
    return n - h;
}

/* t bytes in runs of `run` (the first one c long), st apart; runs start so apart, `left` of them */
HOT void k_runs(sink_t *o, const uint8_t *p, int32_t st, uint32_t c, uint32_t run, int32_t so, uint32_t t, const uint8_t *start)
{
    SINK_IN;
    uint32_t w = o->w, sh = o->sh;
    for (;; c = run) {
        if (c > t) c = t;
        t -= c;
        for (; c >= 4; c -= 4) {                       /* a whole word of strided bytes */
            uint32_t v = *p; p += st;
            v |= (uint32_t)*p << 8; p += st;
            v |= (uint32_t)*p << 16; p += st;
            v |= (uint32_t)*p << 24; p += st;
            PUT(w | v << sh);
            w = (v >> 1) >> (31 - sh);                 /* = v >> (32 - sh), also for sh = 0 */
        }
        for (; c; c--) {
            w |= (uint32_t)*p << sh;
            p += st;
            if ((sh += 8) == 32) { PUT(w); w = 0; sh = 0; }
        }
        if (!t)
            break;
        p = start += so;
    }
    o->w = w; o->sh = sh;
    SINK_OUT;
}

/* The next two fill `rows` array rows of n words each. A step of one row is Q words (Q = N/4); the
 * same row of the next step is `jump` words further, the next N rows `block` words further. */

/* aligned rows, sm bytes apart */
HOT void k_rows(volatile uint32_t *d, uint32_t jump, const uint8_t *src, int32_t sm, uint32_t n, uint32_t rows, uint32_t block, uint32_t Q)
{
    uint32_t j = 0;
    for (; rows; rows--, src += sm) {
        volatile uint32_t *t = d + j;
        const w32_t *p = (const w32_t *)(const void *)src, *e = p + (Q == 1 ? n & ~3u : 0);
        for (; p != e; p += 4) {                       /* 4 x 4 array: a step is one word */
            uint32_t v0 = p[0], v1 = p[1], v2 = p[2], v3 = p[3];
            *t = v0; t += jump; *t = v1; t += jump; *t = v2; t += jump; *t = v3; t += jump;
        }
        for (e = (const w32_t *)(const void *)src + n; p != e; t += jump - Q) {
            uint32_t q = Q;
            do *t++ = *p++; while (--q);
        }
        if ((j += Q) == jump) { j = 0; d += block; }
    }
}

/* contiguous rows of n bytes at any alignment, zero-padded to `words` words (Q = jump = 0: simply one after the other) */
HOT void k_vectors(volatile uint32_t *start, uint32_t jump, const uint8_t *base, int32_t rstep, uint32_t n, uint32_t words,
                   uint32_t rows, uint32_t block, uint32_t Q)
{
#define STORE(v) do { *d++ = (v); left--; if (!--q) { d += skip; q = Q; } } while (0)
    uint32_t j = 0;
    const uint32_t skip = jump - Q;
    for (; rows; rows--, base += rstep) {
        volatile uint32_t *d = start;
        const uint8_t *p = base;
        uint32_t m = (uint32_t)(uintptr_t)p & 3u, have = 0, c = 0, t = n >> 2, left = words, q = Q;
        if (!m) {
            for (; t; t--, p += 4) STORE(*(const w32_t *)(const void *)p);
        } else {
            uint32_t up = 32 - 8 * m;
            const uint8_t *e = p + (n < 4 - m ? n : 4 - m);    /* up to the next word boundary */
            for (; p != e; c += 8) have |= (uint32_t)*p++ << c;
            for (; n - (uint32_t)(p - base) >= 4; p += 4) {
                uint32_t v = *(const w32_t *)(const void *)p;
                STORE(have | v << up);
                have = v >> (8 * m);
            }
        }
        for (const uint8_t *e = base + n; p < e; ) {   /* the last bytes */
            have |= (uint32_t)*p++ << c;
            if ((c += 8) == 32) { STORE(have); have = 0; c = 0; }
        }
        if (c) STORE(have);
        while (left) STORE(0);
        if (!Q) start = d;
        else if ((j += Q) == jump) { j = 0; start += block - jump + Q; }
        else start += Q;
    }
#undef STORE
}

/* 2-D windows: 4 image rows x 4n columns -> column order, one 4x4 byte transpose at a time (each
 * pixel is loaded once, 4 at a time). Rows that do not exist (rows < 4) read as zero. */
HOT void k_columns(volatile uint32_t *d, uint32_t jump, const uint8_t *p, int32_t st, uint32_t rows, uint32_t n, uint32_t x4)
{
    static const uint32_t zero = 0;
    const w32_t *r0 = (const w32_t *)(const void *)p, *r1 = (const w32_t *)&zero, *r2 = r1, *r3 = r1;
    uint32_t i1 = 0, i2 = 0, i3 = 0;
    const uint32_t lo = 0x00FF00FFu;
    if (rows > 1) { r1 = (const w32_t *)(const void *)(p + st); i1 = 1; }
    if (rows > 2) { r2 = (const w32_t *)(const void *)(p + 2 * st); i2 = 1; }
    if (rows > 3) { r3 = (const w32_t *)(const void *)(p + 3 * st); i3 = 1; }
    for (; n; n--) {
        uint32_t a = *r0++ ^ x4, b = *r1 ^ x4, c = *r2 ^ x4, e = *r3 ^ x4;
        r1 += i1; r2 += i2; r3 += i3;
        uint32_t t0 = (a & lo) | (b & lo) << 8, t2 = (c & lo) | (e & lo) << 8;
        a = (a >> 8 & lo) | (b & ~lo); c = (c >> 8 & lo) | (e & ~lo);
        *d = (t0 & 0xFFFFu) | t2 << 16; d += jump;
        *d = (a & 0xFFFFu) | c << 16; d += jump;
        *d = t0 >> 16 | (t2 & 0xFFFF0000u); d += jump;
        *d = a >> 16 | (c & 0xFFFF0000u); d += jump;
    }
}

/* Bytes [e0, e0 + n) of  {zeros for < lead} {operand along the K loops} {pad} -> array memory,
 * for `reps` operands rstep bytes apart. pad / zeros are given before the xor. */
static void pack(sink_t *o, const uint8_t *base, const nrv_loop_t *k, const side_t *s, uint32_t e0, uint32_t n,
                 uint32_t lead, uint32_t valid, uint32_t pad, uint32_t reps, int32_t rstep)
{
    const int32_t st = s->step;
    o->q = o->Q; o->jump -= o->Q - 1; o->w = o->sh = 0;
    if (e0 < lead) {                                   /* leading zeros of a shifted row */
        uint32_t c = lead - e0 < n ? lead - e0 : n;
        k_fill(o, c, pad);
        n -= c; e0 += c;
    }
    e0 -= lead;
    const uint32_t t0 = e0 < valid ? (valid - e0 < n ? valid - e0 : n) : 0;
    const uint32_t r0 = s->no ? e0 / s->run : 0, o0 = e0 - r0 * s->run;
    for (; reps; reps--, base += rstep) {
        uint32_t t = t0;
        if (!s->no) {
            const uint8_t *p = base + (int32_t)o0 * st;
            if (st == 1 && !o->sh) { uint32_t c = k_words(o, p, t); p += c; t -= c; }
            if (t) k_runs(o, p, st, t, 1, 0, t, p);
        } else {
            const uint32_t ni = (uint32_t)k[s->no - 1].n;
            const int32_t so = fld(&k[s->no - 1], s->f);
            uint32_t r = r0, first = o0;
            while (t) {                                /* one pass of the innermost outer loop */
                uint32_t runs = s->no > 1 ? ni - r % ni : INF, room = s->run - first;
                const uint8_t *start = base + off(k, s->no, r, s->f);
                if (st == 1 && s->run >= 8) {          /* long contiguous runs: words, one run at a time */
                    const uint8_t *p = start + first;
                    uint32_t c = room < t ? room : t, u = o->sh ? 0 : k_words(o, p, c);
                    t -= c;
                    if (c > u) k_runs(o, p + u, 1, c - u, 1, 0, c - u, p);
                    r++;
                } else {
                    uint32_t c = runs == INF || t <= room || (t - room - 1) / s->run + 1 < runs ? t : room + (runs - 1) * s->run;
                    k_runs(o, start + (int32_t)first * st, st, room, s->run, so, c, start);
                    t -= c; r += runs;
                }
                first = 0;
            }
        }
        if (n != t0) k_fill(o, n - t0, pad);
    }
}

/* ================================================================ planning */
/* cycles to bring `bytes` bytes of one operand into an array memory */
static uint32_t copy_cost(uint32_t bytes, const side_t *s, int dma)
{
    uint32_t w = (bytes + 3) / 4;
    if (s->direct) {
        uint32_t t = mul16(w, s_cost.word), u = (s_cost.dma_row >> 4) + mul16(w, s_cost.dma);
        return dma && s_hal->dma && u < t ? u : t;
    }
    uint32_t runs = s->no ? bytes / s->run + 1 : 1;
    if (s->step == 1 && (!s->no || s->run >= 8))
        return mul16(w, s_cost.pack) + mul16(runs, s_cost.seg);
    return s->run >= 8 ? mul16(bytes, s_cost.strided + s_cost.miss * (s->step > 15 || s->step < -15 ? 16u : (uint32_t)(s->step < 0 ? -s->step : s->step))) + runs * 40 : mul16(bytes, s_cost.byte) + runs * 10;
}

static int aligned4(const uint8_t *p, const nrv_loop_t *d, int nd, int f)
{
    uint32_t v = (uint32_t)(uintptr_t)p;
    while (nd--)
        v |= (uint32_t)fld(d++, f);
    return (v & 3u) == 0;
}

/* derive all sizes and the predicted cycles of one choice (one pass of the B loops) */
static void size_up(map_t *m)
{
    const nest_t *q = &m->q;
    const nrv_loop_t *k = K_(q);
    uint32_t L = m->L = s_hw.n, kp;
    m->Q = (uint8_t)(L / 4);
    m->est = INF;
    m->wcap = s_hw.w_bytes / (L * L);
    m->xcap = s_hw.x_bytes / L;
    kp = m->K = m->valid = count(k, q->nk);
    m->rows = count(M_(q), q->nm) * m->R;
    uint32_t outer = count(N_(q), q->nn);
    m->nt = m->G = 1;
    m->win = 0;
    m->cols = 0;
    if (m->shared) {
        const nrv_loop_t *v = k - 1;                   /* innermost N loop */
        /* one byte per column step, rows a whole number of words apart: gather by 4x4 transposes */
        m->cols = s_columns && m->R == L && q->nk == 2 && k[0].sx == 1 && k[1].sx > 0 && !(k[1].sx & 3) && v->sx == 1 && !(L & 7 && L != 4) &&
                  aligned4(q->x, q->d, q->nb + q->nm + q->nn - 1, FX) ? (uint8_t)((k[1].n + 3) & ~3) : 0;
        if (m->cols && k[1].n > 60)
            m->cols = 0;
        if (m->cols)
            kp = m->K = m->valid = (uint32_t)k[0].n * m->cols;
        uint32_t slide = (uint32_t)(v->sx / k->sx) * (m->K / (uint32_t)k->n);
        m->nt = (uint32_t)v->n;
        outer /= m->nt;
        m->win = slide * m->R;
        if (m->win % L)
            return;                                    /* jobs can only start on whole steps */
        kp += m->win - slide;
        m->valid += (m->nt - 1) * slide;
        m->G = (m->nt + m->R - 1u) / m->R;
    }
    m->vecs = outer * m->G;
    m->kt = (kp + L - 1) / L;
    m->blocks = (m->rows + L - 1) / L;
    m->as = side(k, q->nk, FA);
    m->xs = side(k, q->nk, FX);
    m->as.direct = m->R == 1 && !m->as.no && m->as.step == 1 && !q->axor && aligned4(q->a, q->d, q->nb + q->nm, FA);
    m->xs.direct = !m->xs.no && m->xs.step == 1 && q->tx == NRV_I8 && aligned4(q->x, q->d, q->nb + q->nm + q->nn, FX);
    m->regular = q->nm <= 1 && (m->R == 1 || m->R == L) && !q->w4 && (m->shared || q->nn <= 1) && q->ty == NRV_Y32 && !q->sh;
    if (q->nm) { m->yb = M_(q)->sy * (m->R == 1 ? (int32_t)L : 1); m->ys = M_(q)->sy; } else m->yb = m->ys = 0;
    if (m->R > 1) m->ys = k[-1].sy;
    uint32_t limit = m->wcap < m->xcap ? m->wcap : m->xcap;
    if (!limit)
        return;
    m->S = (m->kt + limit - 1) / limit;
    m->ks = (m->kt + m->S - 1) / m->S;

    uint32_t bytes = m->kt * L, w_all = m->rows * (copy_cost(m->R > 1 ? m->K : bytes, &m->as, 1) + (s_cost.row >> 4) +
                     (m->R > 1 || q->nm > 1 || q->axor || m->as.no || m->as.step != 1 ? s_cost.general : 0u));
    uint32_t x_all, loads, jobs = m->vecs * m->blocks;
    m->batch = 1;
    m->weights_out = 1;
    if (m->S > 1) {
        if (m->shared)
            return;                                    /* windows are shared only when a filter fits */
        uint32_t seg = m->xcap / m->ks * m->ks, cb;    /* sum steps resident at once */
        cb = m->xcap / (seg > m->kt ? m->kt : seg);
        w_all *= (m->vecs + cb - 1) / cb;
        x_all = m->vecs * copy_cost(bytes, &m->xs, 0);
        loads = m->vecs * m->S;
        jobs *= m->S;
        w_all += m->blocks * m->S * ((m->vecs + cb - 1) / cb) * s_cost.slab;
    } else {
        uint32_t wl, xl;
        m->bpr = m->wcap / m->kt;
        m->step = m->shared ? m->win / L : m->kt;
        m->vpl = 1 + (m->xcap - m->kt) / m->step;
        m->per = (m->G + m->vpl - 1) / m->vpl;
        m->gy = q->nn ? k[-1].sy * (int32_t)m->R : 0;
        if (m->shared) {
            uint32_t sb = ((m->G - m->per) * m->step + m->per * m->kt) * L;
            x_all = outer * (m->cols ? mul16(sb / 4, s_cost.trans) : copy_cost(sb, &m->xs, 0));
            loads = outer * m->per;
            if (m->per == 1 && outer > 1 && q->nn == 2 && m->regular) {
                m->batch = m->xcap / ((m->G - 1) * m->step + m->kt);
                if (m->batch > outer) m->batch = outer;
            }
            xl = m->batch > 1 ? (outer + m->batch - 1) / m->batch : loads;
        } else {
            x_all = m->vecs * copy_cost(bytes, &m->xs, 0);
            xl = (m->vecs + m->vpl - 1) / m->vpl;
            loads = m->vecs;
        }
        m->wl = wl = (m->blocks + m->bpr - 1) / m->bpr;
        m->xl = xl;
        if (wl > 1 && xl > 1) {                        /* one of the two is loaded again and again */
            m->weights_out = w_all + wl * x_all <= xl * w_all + x_all;
            if (m->weights_out) { x_all *= wl; loads *= wl; } else w_all *= xl;
        }
        if (m->kept && wl == 1)
            w_all /= 4;                                /* promised constant: it will be used again */
    }
    uint32_t t = addsat(w_all, x_all);
    t = addsat(t, mul16(loads, s_cost.load) + mul16(jobs, s_cost.job) + jobs / m->S * m->kt * (L + 3));
    m->load = m->wl == 1 && m->S == 1 && !q->nb ? w_all : 0;
    m->est = addsat(t, mul16(m->vecs * m->rows, s_cost.out + (m->regular ? 0u : s_cost.sum)));
}

/* exchange the roles of a and x */
static int swap_roles(nest_t *r, const nest_t *q)
{
    if (q->tx != NRV_I8 || q->axor || q->w4 || q->a == (const uint8_t *)&k_one)
        return 0;                                      /* weights must be signed bytes */
    nrv_loop_t t[NRV_MAX_LOOPS];
    int nd = q->nb + q->nm + q->nn + q->nk;
    copy_nest(r, q);
    for (int i = 0; i < nd; i++) {
        set(&t[i], &q->d[i]);
        t[i].sa = q->d[i].sx; t[i].sx = q->d[i].sa;
    }
    r->a = q->x; r->x = q->a; r->ta = q->tx; r->tx = q->ta;
    canon(r, t, nd);
    return 1;
}

/* does vector loop v move the data window along sum loop k, by at most one whole window? 2 = by less */
static int slides(const nrv_loop_t *v, const nrv_loop_t *k)
{
    if (k->sx <= 0 || v->sx > k->n * k->sx || v->sx % k->sx)
        return 0;
    return v->sx < k->n * k->sx ? 2 : 1;
}

/* move vector loop i innermost and sum loop j outermost (undo = 1: back again) */
static void rotate(nest_t *q, int i, int j, int undo)
{
    nrv_loop_t *N = N_(q), *K = K_(q), t;
    int n = q->nn - 1;
    if (!undo) {
        for (set(&t, &N[i]); i < n; i++) set(&N[i], &N[i + 1]);
        set(&N[n], &t);
        for (set(&t, &K[j]); j > 0; j--) set(&K[j], &K[j - 1]);
        set(&K[0], &t);
    } else {
        for (set(&t, &N[n]); n > i; n--) set(&N[n], &N[n - 1]);
        set(&N[i], &t);
        int e = j;
        for (set(&t, &K[0]), j = 0; j < e; j++) set(&K[j], &K[j + 1]);
        set(&K[e], &t);
    }
}

/* best mapping of q0 onto the array into *m (est = INF: none). Works in place: copying nests around
 * would cost more than the arithmetic. */
static void plan(map_t *m, const nest_t *q0)
{
    struct { uint32_t est; int8_t sw, i, j, R; } best = { INF, 0, -1, 0, 1 };
    int now = -1, done = 0;                            /* done: *m still holds the best choice, sized up */
    for (int sw = 0; sw < 2; sw++) {
        nest_t *q = &m->q;
        if (sw && best.est != INF) {
            int can = 0;                               /* would a slide along the sum, as x does in q0? */
            for (int i = q0->nb; i < q0->nb + q0->nm; i++)
                for (int j = 0; j < q0->nk; j++) {
                    int32_t v = q0->d[i].sa, k = K_(q0)[j].sa;
                    if (v < 0) v = -v;
                    if (k < 0) k = -k;
                    can |= k && v < K_(q0)[j].n * k && v % k == 0;
                }
            if ((best.i >= 0 && best.R > 1) || (!q0->nn && !can))
                break;                                 /* sliding filter found, or weights with a single row: no point */
        }
        if (sw ? !swap_roles(q, q0) : (q0->ta != NRV_I8 && !q0->axor && !q0->w4))
            continue;
        if (!sw) copy_nest(q, q0);
        now = m->swapped = (uint8_t)sw;
        const uint8_t *lo = q->a, *hi = q->a;
        for (int i = q->nb; i < q->nb + q->nm + q->nn + q->nk; i++) {
            int32_t e = (q->d[i].n - 1) * q->d[i].sa;
            if (e < 0) lo += e; else hi += e;
        }
        m->kept = (uint8_t)is_kept(lo, hi);
        m->shared = 0; m->R = 1;
        size_up(m);
        done = 0;
        if (m->est < best.est) { best.est = m->est; best.sw = (int8_t)sw; best.i = -1; best.R = 1; done = 1; }
        m->shared = 1;
        for (int i = 0; i < q->nn; i++)                /* vector loop i slides over sum loop j */
            for (int j = 0; j < q->nk; j++) {
                int over = slides(&N_(q)[i], &K_(q)[j]);
                if (!over)
                    continue;
                uint32_t n = (uint32_t)N_(q)[i].n;
                done = 0;
                rotate(q, i, j, 0);
                for (int k = 0; k < over; k++) {
                    m->R = (uint8_t)(!k ? 1 : n < s_hw.n ? n : s_hw.n);
                    size_up(m);
                    if (m->est < best.est) {
                        best.est = m->est; best.sw = (int8_t)sw; best.i = (int8_t)i; best.j = (int8_t)j; best.R = (int8_t)m->R;
                    }
                }
                rotate(q, i, j, 1);
            }
    }
    m->est = best.est;
    if (best.est == INF)
        return;
    m->shared = best.i >= 0;
    if (done)
        return;
    if (now != best.sw) {
        if (best.sw) swap_roles(&m->q, q0); else copy_nest(&m->q, q0);
        m->swapped = (uint8_t)best.sw;
    }
    m->R = (uint8_t)best.R;
    if (m->shared) rotate(&m->q, best.i, best.j, 0);
    size_up(m);
}

/* =============================================================== execution */
/* rows [b*L ..) of `nblk` blocks, steps [k0, k0 + nk), to weight-memory step wb */
static void put_blocks(const map_t *m, uint32_t b, uint32_t nblk, uint32_t k0, uint32_t nk, uint32_t wb)
{
    const nest_t *q = &m->q;
    uint32_t L = m->L, Q = m->Q, jump = L * Q, e = k0 * L, n = nk * L, last = (b + nblk) * L;
    uint32_t slide = m->R > 1 ? m->win / m->R : 0, i = b * L, r = 0, mi = i;
    if (last > m->rows)
        last = m->rows;
    if (m->R > 1) { mi = i / m->R; r = i - mi * m->R; }
    uint32_t whole = m->as.direct && m->K >= e + n ? n / 4 : 0;
    int dma = whole && s_hal->dma && (s_cost.dma_row >> 4) + mul16(whole, s_cost.dma) < mul16(whole, s_cost.word);
    s_info.w_words += (last - i) * n / 4;
    if (whole && !dma && q->nm <= 1) {
        k_rows(s_hw.w + wb * jump, jump, q->a + (q->nm ? (int32_t)i * M_(q)->sa : 0) + e, q->nm ? M_(q)->sa : 0, whole, last - i, nk * jump, Q);
        return;
    }
    if (!dma && m->R == 1 && nk == m->kt && !m->as.no && m->as.step == 1 && !q->axor && q->nm <= 1) {
        k_vectors(s_hw.w + wb * jump, jump, q->a + (q->nm ? (int32_t)i * M_(q)->sa : 0), q->nm ? M_(q)->sa : 0, m->K, n / 4, last - i, nk * jump, Q);
        return;
    }
    const uint8_t *base = q->a + off(M_(q), q->nm, mi, FA);
    int32_t sm = q->nm == 1 ? M_(q)->sa : 0;
    for (uint32_t j = 0; i < last; i++) {
        volatile uint32_t *d = s_hw.w + (wb * L + j) * Q;
        if (m->cols) {
            sink_t o = { d, jump - Q + 1, Q, Q, q->axor ? 0x80808080u : 0, 0, 0 };
            uint32_t z = q->axor ? 0x80u : 0;          /* unsigned weights are stored minus 128: this is a true zero */
            if (r) k_fill(&o, r * slide, z);
            s_columns(&o, m, base, INF, z);
            k_fill(&o, n - r * slide - m->K, z);
        } else if (!dma || s_hal->dma(d, jump, (const uint32_t *)(const void *)(base + e), Q, nk)) {
            sink_t o = { d, jump, 0, Q, q->axor ? 0x80808080u : 0, 0, 0 };
            pack(&o, base, K_(q), &m->as, e, n, r * slide, m->K, q->axor ? 0x80u : 0, 1, 0);
        }
        if (++r >= m->R) {
            r = 0; mi++;
            base = q->nm <= 1 ? base + sm : q->a + off(M_(q), q->nm, mi, FA);
        }
        if (++j == L) { j = 0; wb += nk; }
    }
}

/* n bytes from byte e of `reps` data vectors / windows, rstep bytes apart -> data-memory step xb */
static void put_x(const map_t *m, const uint8_t *base, uint32_t e, uint32_t n, uint32_t xb, uint32_t reps, int32_t rstep)
{
    volatile uint32_t *d = s_hw.x + xb * m->Q;
    s_info.x_words += reps * n / 4;
    if (m->xs.direct && e + n <= m->valid) {
        for (base += e; reps; reps--, base += rstep) {
            const w32_t *p = (const w32_t *)(const void *)base;
            uint32_t c = n / 4;
            for (; c >= 4; c -= 4, d += 4, p += 4) {
                uint32_t v0 = p[0], v1 = p[1], v2 = p[2], v3 = p[3];
                d[0] = v0; d[1] = v1; d[2] = v2; d[3] = v3;
            }
            while (c--)
                *d++ = *p++;
        }
        return;
    }
    sink_t o = { d, 1, 1, 1, m->q.tx == NRV_U8 ? 0x80808080u : 0, 0, 0 };   /* minus 128, zero point -128 */
    if (m->cols) {
        for (; reps; reps--, base += rstep)
            s_columns(&o, m, base, e, n);
        return;
    }
    if (!m->xs.no && m->xs.step == 1 && !o.x4 && !e && n >= m->valid) {
        k_vectors(d, 0, base, rstep, m->valid, n / 4, reps, 0, 0);
        return;
    }
    pack(&o, base, K_(&m->q), &m->xs, e, n, 0, m->valid, 0, reps, rstep);
}

/* ------------------------------------------------- optional: 2-D windows
 * The bytes of a KH x KW window are stored column by column, KH bytes each, zero-filled to a multiple
 * of 4 (m->cols), so that the window of the next pixel starts one column further. */
static void some_columns(sink_t *o, const uint8_t *p, int32_t step, int32_t down, uint32_t kh, uint32_t n, uint32_t cb, uint32_t pad)
{
    for (; n; n--, p += step) {
        k_runs(o, p, down, kh, 1, 0, kh, p);
        if (cb != kh) k_fill(o, cb - kh, pad);
    }
}
/* data: bytes [e, e + n) of the columns; e = INF: all weights of one filter, n = padding byte */
static void columns(sink_t *o, const map_t *m, const uint8_t *base, uint32_t e, uint32_t n)
{
    const nrv_loop_t *k = K_(&m->q);
    const uint32_t cb = m->cols, kh = (uint32_t)k[1].n;
    if (e == INF) {
        some_columns(o, base, k[0].sa, k[1].sa, kh, (uint32_t)k[0].n, cb, n);
        return;
    }
    uint32_t c0 = e / cb, have = m->valid / cb - c0, all = n / cb, w;
    if (have > all) have = all;
    w = have / 4;                                      /* whole words of 4 columns */
    for (uint32_t g = 0; g < cb / 4 && w; g++)
        k_columns(o->d + g, cb / 4, base + c0 + 4 * (int32_t)g * k[1].sx, k[1].sx, kh - 4 * g, w, o->x4);
    o->d += w * cb;
    if (have & 3u) some_columns(o, base + c0 + 4 * w, k[0].sx, k[1].sx, kh, have & 3u, cb, 0);
    if (n != have * cb) k_fill(o, n - have * cb, 0);
}
void nrv__use_columns(void) { s_columns = columns; }

/* y offsets of the outputs of block b; *ys = common stride (or 0x7FFFFFFF) */
static uint32_t outputs(const map_t *m, uint32_t b, int32_t *yo, int32_t *ys)
{
    const nest_t *q = &m->q;
    uint32_t i = b * m->L, n = m->rows - i < m->L ? m->rows - i : m->L;
    if (q->w4) {                                       /* two outputs per row, contiguous; d[0].sy = output count */
        uint32_t tot = (uint32_t)q->d[0].sy;
        yo[0] = (int32_t)(2 * i); *ys = 1;
        return tot - 2 * i < 2u * m->L ? tot - 2 * i : 2u * m->L;
    }
    int32_t slid = m->shared ? K_(q)[-1].sy : 0;
    if (m->R == m->L) {
        yo[0] = off(M_(q), q->nm, b, FY); *ys = slid;
        return n;
    }
    if (m->R == 1 && q->nm <= 1) {
        *ys = q->nm ? M_(q)->sy : 0;
        yo[0] = (int32_t)i * *ys;
        return n;
    }
    for (uint32_t j = 0; j < n; j++) {
        uint32_t mi = i + j, r = 0;
        if (m->R > 1) { mi = (i + j) / m->R; r = i + j - mi * m->R; }
        yo[j] = off(M_(q), q->nm, mi, FY) + (int32_t)r * slid;
    }
    *ys = n > 1 ? yo[1] - yo[0] : 0;
    for (uint32_t j = 2; j < n; j++)
        if (yo[j] - yo[j - 1] != *ys)
            *ys = 0x7FFFFFFF;
    return n;
}

/* y[o + i*ys] (+)= acc[i] << q->sh, for 32- and 64-bit y */
HOT void k_sums(const nest_t *q, int32_t o, int32_t ys, const int32_t *acc, uint32_t n, int add)
{
    uint32_t sh = q->sh;
    if (q->ty == NRV_Y32) {
        y32_t *y = (y32_t *)(void *)q->y + o;
        for (; n; n--, y += ys) {
            uint32_t v = (uint32_t)*acc++ << sh;
            *y = (int32_t)(add ? (uint32_t)*y + v : v);
        }
        return;
    }
    uint32_t *y = (uint32_t *)(void *)((y64_t *)(void *)q->y + o);
    for (; n; n--, y += 2 * ys) {                      /* in halves: 64-bit shifts are slow on RV32 */
        typedef uint32_t __attribute__((may_alias)) half_t;
        half_t *h = (half_t *)y;
        int32_t v = *acc++;
        uint32_t lo = (uint32_t)v << sh, hi = (uint32_t)(sh ? v >> (32 - sh) : v >> 31);
        if (add) {
            uint32_t t = h[0] + lo;
            hi += h[1] + (t < lo);
            lo = t;
        }
        h[0] = lo; h[1] = hi;
    }
}

/* run s_run.count jobs and put the results at y0 + c*gy + yo[]; s_run.x is unchanged afterwards */
static int emit_jobs(const nest_t *q, int32_t y0, const int32_t *yo, int32_t ys, int add)
{
    nrv_run_t *r = &s_run;
    s_info.jobs += r->count;
    if (q->ty == NRV_Y32 && !q->sh && ys != 0x7FFFFFFF) {
        r->y = (y32_t *)(void *)q->y + y0 + yo[0];
        r->ys = ys; r->add = (uint8_t)add;
        return s_hal->run(r);
    }
    int32_t acc[32], gy = r->gy;
    uint32_t n = r->count, x = r->x, no = r->n_out, most = 32u / no;
    r->y = (y32_t *)acc; r->ys = 1; r->add = 0; r->gy = (int32_t)no;
    for (; n; n -= r->count, r->x += r->count * r->xstep) {
        r->count = n < most ? n : most;                /* as many jobs as acc[] holds, then add them up */
        if (s_hal->run(r))
            return -1;
        for (uint32_t c = 0; c < r->count; c++, y0 += gy)
            if (ys != 0x7FFFFFFF)
                k_sums(q, y0 + yo[0], ys, acc + c * no, no, add);
            else
                for (uint32_t j = 0; j < no; j++)
                    k_sums(q, y0 + yo[j], 0, acc + c * no + j, 1, add);
    }
    r->x = x; r->gy = gy;
    return 0;
}

static void begin_run(const nest_t *q, uint32_t kt, uint32_t xstep)
{
    nrv_run_t *r = &s_run;
    r->w = r->x = r->wstep = r->xrep = 0;
    r->kt = kt; r->xstep = xstep; r->reps = 1; r->yrep = 0; r->gy = 0;
    r->clear = 1; r->w4 = q->w4;
}

/* gn jobs for each of the blocks [b, be); weights of block b at r->w */
static int run_blocks(const map_t *m, uint32_t b, uint32_t be, uint32_t gn, uint32_t part, uint32_t o, int32_t y0, int add, uint32_t batch)
{
    const nest_t *q = &m->q;
    nrv_run_t *r = &s_run;
    uint32_t L = m->L, wb = m->kt * L;
    int32_t yo[16], ys;
    if (m->regular) {                                  /* nearly always: no tables, no copies */
        y32_t *y = (y32_t *)(void *)q->y + y0;
        uint32_t full = m->rows / L < be ? m->rows / L : be;
        r->ys = m->ys; r->add = (uint8_t)add;
        r->reps = batch; r->xrep = (gn - 1) * m->step + m->kt; r->yrep = batch > 1 ? N_(q)->sy : 0;
        r->n_out = (uint8_t)L; r->rows = (1u << L) - 1u;
        y += (int32_t)b * m->yb;
        if (gn == 1 && !part && full > b && batch == 1) {  /* one job per block: the blocks are the burst */
            r->y = y; r->count = full - b; r->gy = m->yb; r->wstep = wb; r->xstep = 0; r->x = 0;
            s_info.jobs += r->count;
            if (s_hal->run(r)) return -1;
            y += (int32_t)(full - b) * m->yb; r->w += (full - b) * wb; b = full;
            r->wstep = 0; r->xstep = m->step;
        }
        r->gy = m->gy;
        for (; b < be; b++, y += m->yb, r->w += wb) {
            if (b >= full) { r->n_out = (uint8_t)(m->rows - full * L); r->rows = (1u << r->n_out) - 1u; }
            r->y = y; r->x = 0; r->count = gn - (part != 0);
            s_info.jobs += gn * batch;
            if (r->count && s_hal->run(r)) return -1;
            if (part) {
                r->x = (gn - 1) * m->step; r->y = y + (int32_t)(gn - 1) * m->gy;
                r->count = 1; r->n_out = (uint8_t)part; r->rows = (1u << part) - 1u;
                if (s_hal->run(r)) return -1;
                r->n_out = (uint8_t)L; r->rows = (1u << L) - 1u;
            }
        }
        return 0;
    }
    if (gn == 1 && !part && batch == 1 && m->R == 1 && q->nm <= 1 && !q->w4) {
        /* one vector, but its results need a shift or a 64-bit sum: several blocks per burst here too */
        int32_t acc[32], sy = q->nm ? M_(q)->sy : 0;
        uint32_t full = m->rows / L < be ? m->rows / L : be, c;
        r->y = (y32_t *)acc; r->ys = 1; r->gy = (int32_t)L; r->add = 0;
        r->n_out = (uint8_t)L; r->rows = (1u << L) - 1u;
        r->wstep = wb; r->xstep = 0; r->x = 0;
        for (; b < full; b += c, r->w += c * wb) {
            c = r->count = full - b < 32 / L ? full - b : 32 / L;
            s_info.jobs += c;
            if (s_hal->run(r)) return -1;
            k_sums(q, y0 + (int32_t)(b * L) * sy, sy, acc, c * L, add);
        }
        r->wstep = 0; r->xstep = m->step;
    }
    for (; b < be; b++, r->w += wb) {
        uint32_t n = outputs(m, b, yo, &ys);
        r->n_out = (uint8_t)n;
        r->rows = (1u << (q->w4 ? (n + 1) / 2 : n)) - 1u;
        r->x = 0; r->gy = m->gy;
        if (!m->shared && q->nn > 1) {                 /* irregular vector offsets: one by one */
            r->count = 1;
            for (uint32_t v = 0; v < gn; v++, r->x += m->kt)
                if (emit_jobs(q, off(N_(q), q->nn, o + v, FY), yo, ys, add))
                    return -1;
            continue;
        }
        r->count = part ? gn - 1 : gn;
        if (r->count && emit_jobs(q, y0, yo, ys, add))
            return -1;
        if (part) {
            r->x = (gn - 1) * m->step; r->count = 1; r->n_out = (uint8_t)part; r->rows = (1u << part) - 1u;
            if (emit_jobs(q, y0 + (int32_t)(gn - 1) * m->gy, yo, ys, add))
                return -1;
        }
    }
    return 0;
}

/* whole filters / rows fit the weight memory */
static int run_fit(const map_t *m, uint32_t wbase, int res, int add)
{
    const nest_t *q = &m->q;
    const nrv_loop_t *N = N_(q);
    uint32_t L = m->L, kt = m->kt, step = m->step, w_now = res == 1 ? 0 : INF, x_now = INF;
    int nno = q->nn - m->shared;
    uint32_t n1 = m->weights_out ? m->wl : m->xl, n2 = m->weights_out ? m->xl : m->wl;
    begin_run(q, kt, step);
    for (uint32_t i1 = 0; i1 < n1; i1++)
        for (uint32_t i2 = 0; i2 < n2; i2++) {
            uint32_t iw = m->weights_out ? i1 : i2, ix = m->weights_out ? i2 : i1;
            uint32_t b = iw * m->bpr, be = b + m->bpr < m->blocks ? b + m->bpr : m->blocks, o = ix, g0 = 0, gn, batch = 1;
            if (iw != w_now)
                put_blocks(m, b, be - b, 0, kt, wbase);
            w_now = iw;
            if (m->shared) {
                if (m->per > 1) { o = ix / m->per; g0 = (ix - o * m->per) * m->vpl; }
                gn = m->G - g0 < m->vpl ? m->G - g0 : m->vpl;
                if (m->batch > 1) {
                    o = ix * m->batch;
                    batch = m->vecs / m->G - o < m->batch ? m->vecs / m->G - o : m->batch;
                }
                if (ix != x_now)
                    put_x(m, q->x + off(N, nno, o, FX), g0 * m->win, ((gn - 1) * step + kt) * L, 0, batch, N->sx);
            } else {
                o = ix * m->vpl;
                gn = m->vecs - o < m->vpl ? m->vecs - o : m->vpl;
                if (ix != x_now) {
                    if (nno == 1)
                        put_x(m, q->x + (int32_t)o * N->sx, 0, kt * L, 0, gn, N->sx);
                    else
                        for (uint32_t v = 0; v < gn; v++)
                            put_x(m, q->x + off(N, nno, o + v, FX), 0, kt * L, v * kt, 1, 0);
                }
            }
            x_now = ix;
            uint32_t part = 0;                         /* outputs of a partly filled last job */
            if (m->R == L && g0 + gn == m->G) {
                part = m->nt - (m->G - 1) * L;
                if (part == L) part = 0;
            }
            s_run.w = wbase * L;
            if (run_blocks(m, b, be, gn, part, o, off(N, nno, o, FY) + (int32_t)g0 * m->gy, add, batch))
                return -1;
        }
    return 0;
}

/* sums longer than the weight memory: K cut into S slabs */
static int run_slabs(const map_t *m, int add)
{
    const nest_t *q = &m->q;
    const nrv_loop_t *N = N_(q);
    uint32_t L = m->L, per = m->xcap / m->ks;          /* slabs whose data fits at once */
    if (per > m->S) per = m->S;
    uint32_t seg = per * m->ks, cb = m->xcap / seg;
    int32_t yo[16], ys;
    nrv_run_t *r = &s_run;
    begin_run(q, 0, 0);
    r->count = 1;
    for (uint32_t v0 = 0; v0 < m->vecs; v0 += cb) {
        uint32_t vn = m->vecs - v0 < cb ? m->vecs - v0 : cb;
        for (uint32_t k0 = 0; k0 < m->kt; k0 += seg) {
            uint32_t ke = k0 + seg < m->kt ? k0 + seg : m->kt;
            for (uint32_t v = 0; v < vn; v++)
                put_x(m, q->x + off(N, q->nn, v0 + v, FX), k0 * L, (ke - k0) * L, v * seg, 1, 0);
            for (uint32_t b = 0; b < m->blocks; b++) {
                uint32_t n = outputs(m, b, yo, &ys);
                r->rows = (1u << (q->w4 ? (n + 1) / 2 : n)) - 1u;
                for (uint32_t k = k0; k < ke; k += m->ks) {
                    r->kt = ke - k < m->ks ? ke - k : m->ks;
                    put_blocks(m, b, 1, k, r->kt, 0);
                    for (uint32_t v = 0; v < vn; v++) {
                        r->x = v * seg + (k - k0);
                        r->clear = vn > 1 || k == k0;   /* one vector: keep summing inside the array */
                        r->n_out = (uint8_t)(vn > 1 || k + m->ks >= ke ? n : 0);
                        if (!r->n_out) {
                            s_info.jobs++;
                            if (s_hal->run(r)) return -1;
                        } else if (emit_jobs(q, off(N, q->nn, v0 + v, FY), yo, ys, add || (vn > 1 ? k > 0 : k0 > 0)))
                            return -1;
                    }
                }
            }
        }
    }
    return 0;
}

/* weights of a kept matrix: place in the weight memory. 1 resident, 0 reserved, -1 not cacheable */
static int residence(const map_t *m, uint32_t *base)
{
    uint32_t need = m->blocks * m->kt;
    *base = 0;
    if (!m->kept || m->S > 1 || need > m->wcap) {
        evict();
        return -1;
    }
    for (int i = 0; i < s_nres; i++)
        if (s_res[i].serial == m->serial && s_res[i].a == m->q.a) {
            *base = s_res[i].base;
            return 1;
        }
    if (s_nres == NRV_RES_MAX || s_wtop + need > m->wcap)
        evict();
    s_res[s_nres].serial = m->serial;                  /* the plan fixes the layout, the pointer the contents */
    s_res[s_nres].a = m->q.a;
    s_res[s_nres++].base = *base = s_wtop;
    s_wtop += need;
    return 0;
}

static int run_array(map_t *m, int add, int loaded)     /* loaded: the weights are in the array already */
{
    nest_t *q = &m->q;
    const uint8_t *a = q->a, *x = q->x;
    uint8_t *y = q->y;
    uint32_t nb = count(B_(q), q->nb);
    int rc = 0;
    s_hal->open(q->tx == NRV_U8);
    for (uint32_t b = 0; b < nb && !rc; b++) {
        uint32_t base;
        if (b) {
            q->a = a + off(B_(q), q->nb, b, FA);
            q->x = x + off(B_(q), q->nb, b, FX);
            q->y = y + off(B_(q), q->nb, b, FY) * (q->ty == NRV_Y64 ? 8 : 4);
        }
        int res = residence(m, &base);
        if (loaded && res < 0) res = 1;
        s_info.resident = res == 1;
        rc = m->S > 1 ? run_slabs(m, add) : run_fit(m, base, res, add);
    }
    q->a = a; q->x = x; q->y = y;
    if (rc)
        evict();
    return rc;
}

/* ================================================= custom instruction path */
#if NRV_USE_CFU
#define CW 64                                          /* words per piece */
/* prepare *m for the custom instruction; returns the predicted cycles (one pass of the B loops) */
static uint32_t plan_cfu(map_t *m, const nest_t *t)
{
    nest_t *q = &m->q;
    m->swapped = (uint8_t)(t->ta != NRV_I8 && !t->axor);
    m->shared = m->R = 0;
    if (!m->swapped) copy_nest(q, t);
    else if (!swap_roles(q, t)) return m->est = INF;
    side_t *as = &m->as, *xs = &m->xs;
    *as = side(K_(q), q->nk, FA); *xs = side(K_(q), q->nk, FX);
    uint32_t K = m->K = count(K_(q), q->nk), M = m->rows = count(M_(q), q->nm), V = m->vecs = count(N_(q), q->nn), w = (K + 3) / 4;
    as->direct = !as->no && as->step == 1 && !q->axor && !(K & 3u) && aligned4(q->a, q->d, q->nb + q->nm, FA);
    xs->direct = !xs->no && xs->step == 1 && q->tx == NRV_I8 && !(K & 3u) && aligned4(q->x, q->d, q->nb + q->nm + q->nn, FX);
    uint32_t ca = as->direct ? 0 : copy_cost(K, as, 0) + s_cost.general, cx = xs->direct ? 0 : copy_cost(K, xs, 0) + s_cost.general;
    uint32_t t1 = M * (ca + V * cx), t2 = V * (cx + M * ca);
    m->weights_out = t1 < t2 || (t1 == t2 && M <= V);     /* a tie: longer inner loop */
    return m->est = addsat(M * V * (mul16(w, s_cost.cfu_op) + (s_cost.cfu_row >> 4)), t2 < t1 ? t2 : t1);
}

static HOT_ATTR void run_cfu(const map_t *m, int add)
{
    const nest_t *q = &m->q;
    const int by_vec = !m->weights_out;
    static uint32_t ba[CW], bx[CW];                    /* packed pieces of operands that cannot be read in place */
    const uint32_t K = m->K, M = m->rows, V = m->vecs, nb = count(B_(q), q->nb);
    const int here_a = m->as.direct, here_x = m->xs.direct;
    const uint32_t piece = here_a && here_x ? K : 4 * CW, wide = q->ty == NRV_Y64;
    /* inner loop: the vectors (or, by_vec, the rows); usually one loop, whose steps are simply added */
    const nrv_loop_t *in = by_vec ? M_(q) : N_(q);
    const int nin = by_vec ? q->nm : q->nn;
    const uint32_t n1 = by_vec ? V : M, n2 = by_vec ? M : V;
    const int32_t ia = nin == 1 ? in->sa : 0, ix = nin == 1 ? in->sx : 0, iy = nin == 1 ? in->sy : 0;
    s_hal->open(q->tx == NRV_U8);
    for (uint32_t b = 0; b < nb; b++)
        for (uint32_t i1 = 0; i1 < n1; i1++) {
            const nrv_loop_t *ou = by_vec ? N_(q) : M_(q);
            const int nou = by_vec ? q->nn : q->nm;
            const uint8_t *a1 = q->a + off(B_(q), q->nb, b, FA) + off(ou, nou, i1, FA), *x1 = q->x + off(B_(q), q->nb, b, FX) + off(ou, nou, i1, FX);
            const int32_t y1 = off(B_(q), q->nb, b, FY) + off(ou, nou, i1, FY);
            for (uint32_t e = 0; e < K; e += piece) {
                const uint32_t n = K - e < piece ? K - e : piece, words = (n + 3) / 4, sum = add || e;
                const uint8_t *a = a1, *x = x1;
                int32_t y = y1;
                int have_a = 0, have_x = 0;            /* the operand of the outer loop is packed once */
                for (uint32_t i2 = 0; i2 < n2; i2++, a += ia, x += ix, y += iy) {
                    const uint32_t *pa = ba, *px = bx;
                    if (nin > 1) { a = a1 + off(in, nin, i2, FA); x = x1 + off(in, nin, i2, FX); y = y1 + off(in, nin, i2, FY); }
                    if (here_a) pa = (const uint32_t *)(const void *)(a + e);
                    else if (by_vec || !have_a) {
                        sink_t o = { ba, 1, 0, 1, q->axor ? 0x80808080u : 0, 0, 0 };
                        pack(&o, a, K_(q), &m->as, e, 4 * words, 0, K, q->axor ? 0x80u : 0, 1, 0);
                        have_a = 1;
                    }
                    if (here_x) px = (const uint32_t *)(const void *)(x + e);
                    else if (!by_vec || !have_x) {
                        sink_t o = { bx, 1, 0, 1, q->tx == NRV_U8 ? 0x80808080u : 0, 0, 0 };
                        pack(&o, x, K_(q), &m->xs, e, 4 * words, 0, K, 0, 1, 0);
                        have_x = 1;
                    }
                    const int32_t v = s_hal->cfu_dot(pa, px, words);
                    if (wide || q->sh)
                        k_sums(q, y, 0, &v, 1, sum);
                    else {
                        y32_t *p = (y32_t *)(void *)q->y + y;
                        *p = (int32_t)(sum ? (uint32_t)*p + (uint32_t)v : (uint32_t)v);
                    }
                }
            }
        }
}

#endif

/* =============================================================== top level */
/* ------------------------------ optional: 16-bit and unsigned operands */
/* does the data (x) window of some output overlap the window of its neighbour? */
static int has_window(const nest_t *q)
{
    for (int i = 0; i < q->nn; i++)
        for (int j = 0; j < q->nk; j++)
            if (slides(&N_(q)[i], &K_(q)[j]) == 2)
                return 1;
    return 0;
}

/* Byte x byte partial nest number i of q; returns 0 when there is no such part.
 * A 16-bit operand is 256 * (signed high byte) + (unsigned low byte). Weights are signed bytes, so an
 * unsigned one is used as  a * x = (a - 128) * x  +  128 * x,  the last term being a part of its own.
 * (u8 * i8 can also run with the roles swapped, but not if that would lose a sliding window.) */
static int part_of(nest_t *p, const nest_t *q, int i)
{
    int wa = q->ta == NRV_I16, wx = q->tx == NRV_I16, np = (wa + 1) * (wx + 1), window = q->ta != NRV_I8 && has_window(q), sum = i >= np;
    int ta, tx, lo_a, lo_x;
    for (int k = sum ? 0 : i; ; k++) {
        if (k >= np) return 0;
        lo_a = wa && k >= np / 2; lo_x = wx && (k & 1);
        ta = wa ? (lo_a ? NRV_U8 : NRV_I8) : q->ta;
        tx = wx ? (lo_x ? NRV_U8 : NRV_I8) : q->tx;
        if (!sum || (ta == NRV_U8 && (tx == NRV_U8 || window) && i-- == np)) break;
    }
    copy_nest(p, q);
    p->ta = (uint8_t)ta; p->tx = (uint8_t)tx;
    if (wa && !lo_a) { p->a++; p->sh = 8; }            /* little endian: the high byte is the second */
    if (wx && !lo_x) { p->x++; p->sh = (uint8_t)(p->sh + 8); }
    p->axor = !sum && ta == NRV_U8 && (tx == NRV_U8 || window);
    if (sum) {
        nrv_loop_t t[NRV_MAX_LOOPS];
        int nd = q->nb + q->nm + q->nn + q->nk;
        for (int k = 0; k < nd; k++) { set(&t[k], &q->d[k]); t[k].sa = 0; }
        p->a = (const uint8_t *)&k_one; p->ta = NRV_I8; p->sh = (uint8_t)(p->sh + 7);
        canon(p, t, nd);
    }
    return 1;
}

void nrv__use_split(void)
{
    if (!s_part) forget();                             /* plans made without it may differ */
    s_part = part_of; s_window = has_window;
}

static uint32_t cpu_cost(const nest_t *q)
{
    const nrv_loop_t *k = K_(q);
    uint32_t outs = count(q->d, q->nb + q->nm + q->nn), runs = count(k, q->nk ? q->nk - 1 : 0);
    uint32_t n = q->nk ? (uint32_t)k[q->nk - 1].n : 1;
    int fast = q->ta == NRV_I8 && q->tx == NRV_I8 && q->ty == NRV_Y32;
    return addsat(outs * runs * (mul16(n, fast ? s_cost.cpu_mac : s_cost.cpu_mac_slow + (q->ty == NRV_Y64 ? 48u : 0u)) + (s_cost.cpu_out >> 5)), outs * (s_cost.cpu_out >> 4));
}

static void extents(plan_t *e, const nrv_nest_t *u)
{
    int es[3] = { u->ty == NRV_Y64 ? 8 : 4, esize(u->ta), esize(u->tx) };
    for (int j = 0; j < 3; j++) {
        e->lo[j] = 0; e->hi[j] = es[j];
        for (int i = 0; i < u->nd; i++) {
            intptr_t t = (intptr_t)(u->d[i].n - 1) * fld(&u->d[i], j) * es[j];
            if (t < 0) e->lo[j] += t; else e->hi[j] += t;
        }
    }
}

static int overlap(const plan_t *e, const nrv_nest_t *u)
{
    const char *y = (const char *)u->y, *p[3] = { 0, (const char *)u->a, (const char *)u->x };
    for (int j = 1; j < 3; j++)
        if (y + e->lo[0] < p[j] + e->hi[j] && p[j] + e->lo[j] < y + e->hi[0])
            return 1;
    return 0;
}

/* the caller's nest with byte strides (sw = 1: a and x exchanged) */
static void load_as(nest_t *q, const nrv_nest_t *u, int sw)
{
    nrv_loop_t d[NRV_MAX_LOOPS];
    int ta = sw ? u->tx : u->ta, tx = sw ? u->ta : u->tx;
    q->y = (uint8_t *)u->y; q->a = (const uint8_t *)(sw ? u->x : u->a); q->x = (const uint8_t *)(sw ? u->a : u->x);
    q->ty = u->ty; q->ta = (uint8_t)ta; q->tx = (uint8_t)tx; q->sh = 0; q->axor = 0; q->w4 = 0;
    for (int i = 0; i < u->nd; i++) {
        const nrv_loop_t *l = &u->d[i];
        d[i].n = l->n; d[i].sy = l->sy;
        d[i].sa = (sw ? l->sx : l->sa) * esize(ta);
        d[i].sx = (sw ? l->sa : l->sx) * esize(tx);
    }
    canon(q, d, u->nd);
}
/* Of the two operands only signed bytes can become weights by swapping later; so if a, not x, has the
 * sliding window, exchange them now. Returns 1 if exchanged. */
static int load_nest(nest_t *q, const nrv_nest_t *u)
{
    load_as(q, u, 0);
    if (u->tx == NRV_I8 || !s_window || s_window(q))
        return 0;
    load_as(q, u, 1);
    if (s_window(q))
        return 1;
    load_as(q, u, 0);
    return 0;
}

static int same_shape(const plan_t *p, const nrv_nest_t *u, uint32_t meta)
{
    if (p->meta != meta)
        return 0;
    const int32_t *a = &p->d[0].n, *b = &u->d[0].n;
    for (int i = 4 * u->nd; i; i--)
        if (*a++ != *b++)
            return 0;
    return 1;
}

static plan_t *find(const nrv_nest_t *u, uint32_t meta)
{
    for (int i = 0; i < NRV_PLANS; i++)
        if (same_shape(&s_plan[i], u, meta))
            return &s_plan[i];
    return 0;
}

/* Plan partial nest t. The low and the high bytes of a 16-bit x want the same weights in the same
 * layout: if *m is the plan of that neighbour (`like` = 1), keep it and only exchange the data. */
static int plan_part(map_t *m, const nest_t *t, int like)
{
    if (like && !m->swapped && m->est != INF && m->q.a == t->a && m->q.axor == t->axor) {
        m->q.x = t->x; m->q.tx = t->tx; m->q.sh = t->sh;
        size_up(m);
        return 1;
    }
    plan(m, t);
    return 0;
}

/* signed x any byte (or, by swapping, unsigned x signed) needs no splitting */
static int is_simple(const nest_t *q)
{
    return (q->ta == NRV_I8 && q->tx != NRV_I16) || (!s_part && q->ta == NRV_U8 && q->tx == NRV_I8);
}

/* plan part i (0 = also decide where the whole nest runs) */
static plan_t *make(const nrv_nest_t *u, uint32_t meta, int i, int where)
{
    plan_t *p = &s_plan[s_victim], *last = i ? find(u, meta - (1u << 28)) : 0;
    nest_t q, t;
    int same = 0;
    s_victim = (uint8_t)(s_victim + 1u == NRV_PLANS ? 0 : s_victim + 1u);
    p->meta = 0;
    for (int k = 0; k < u->nd; k++) set(&p->d[k], &u->d[k]);
    int flip = load_nest(&q, u), simple = is_simple(&q);   /* one part: q itself */
    if (i == 0) {
        extents(p, u);
        uint32_t c = p->cpu_est = cpu_cost(&q), K = count(K_(&q), q.nk), sum[2] = { s_cost.call, s_cost.call };
        p->parts = 0;
        p->where = NRV_ON_CPU;
        p->est = c;
        if ((simple || s_part) && (q.ty == NRV_Y32 || K <= 65000u)) {      /* partial sums must fit 32 bits */
            for (; simple ? !p->parts : s_part(&t, &q, p->parts); p->parts++) {
#if NRV_USE_CFU
                uint32_t e = s_hw.has_cfu ? plan_cfu(&p->m, simple ? &q : &t) : INF;
                sum[1] = e == INF ? INF : addsat(sum[1], count(B_(&p->m.q), p->m.q.nb) * e);
#else
                sum[1] = INF;
#endif
            }
            /* planning takes longer than a small job: first see whether the runs alone would lose already */
            uint32_t outs = count(q.d, q.nb + q.nm + q.nn), L = s_hw.n, few = 0;
            if ((uint64_t)outs * K < 1u << 22)
                few = outs * p->parts * (K / (L * L) * (L + 3) + ((s_cost.out + (q.ty == NRV_Y32 && p->parts == 1 ? 0u : s_cost.sum)) >> 4));
            if (s_hw.has_array && (s_force == NRV_ON_ARRAY || few < c))
                for (int j = p->parts - 1; j >= 0; j--) {  /* part 0 last: its map stays in this entry */
                    if (sum[0] >= c && s_force != NRV_ON_ARRAY)
                        break;                         /* lost, however good the rest is */
                    if (!simple) s_part(&t, &q, j);
                    if (plan_part(&p->m, simple ? &q : &t, j != p->parts - 1) && p->m.est != INF)
                        p->m.est -= p->m.load;         /* same weights as the part before: loaded once */
                    sum[0] = p->m.est == INF ? INF : addsat(sum[0] + (j ? s_cost.call / 2u : 0u), count(B_(&p->m.q), p->m.q.nb) * p->m.est);
                }
            else
                sum[0] = INF;
            if (sum[0] != INF && s_force != NRV_ON_CFU && (sum[0] < c || s_force == NRV_ON_ARRAY)) { p->where = NRV_ON_ARRAY; c = p->est = sum[0]; }
            if (sum[1] != INF && s_force != NRV_ON_ARRAY && (sum[1] < c || s_force == NRV_ON_CFU)) { p->where = NRV_ON_CFU; p->est = sum[1]; }
            if (p->where == NRV_ON_CFU && !simple) s_part(&t, &q, 0);
        }
    } else {
        s_part(&t, &q, i);
        p->where = (uint8_t)where;
        if (where == NRV_ON_CFU)
            ;
        else if (last && last != p) {
            p->m = last->m;
            p->m.swapped ^= (uint8_t)flip;
        }
        if (where == NRV_ON_ARRAY)
            same = plan_part(&p->m, &t, last && last != p);
    }
#if NRV_USE_CFU
    if (p->where == NRV_ON_CFU)
        (void)plan_cfu(&p->m, simple ? &q : &t);
#endif
    if (p->where != NRV_ON_CPU) {
        p->m.swapped ^= (uint8_t)flip;
        p->da = p->m.q.a == (const uint8_t *)&k_one ? 0x7FFFFFFF    /* the constant 1, not the caller's data */
              : (int32_t)(p->m.q.a - (const uint8_t *)(p->m.swapped ? u->x : u->a));
        p->dx = (int32_t)(p->m.q.x - (const uint8_t *)(p->m.swapped ? u->a : u->x));
        p->dy = (int32_t)(p->m.q.y - (uint8_t *)u->y);
    }
    if (!same) p->m.serial = ++s_serial;               /* equal serial = equal weights in equal places */
    p->meta = meta;
    return p;
}

/* mode 1: until mode 0, the operands do not change from call to call (one loop nest, cut into pieces) */
void nrv__hold(int mode)
{
    if (mode == 1) evict();                            /* what is loaded may be older than the arrays now */
    s_hold = (uint8_t)(mode != 0);
}

int nrv__go(const nrv_nest_t *u)
{
    nrv_begin();
    if (!u || !u->y || !u->a || !u->x || u->nd > NRV_MAX_LOOPS || (u->ty != NRV_Y32 && u->ty != NRV_Y64) ||
        u->ta < NRV_I8 || u->ta > NRV_I16 || u->tx < NRV_I8 || u->tx > NRV_I16)
        return NRV_LIB_E_ARG;
    uint32_t macs = 1;
    for (int i = 0; i < u->nd; i++) {
        if (u->d[i].n < 0)
            return NRV_LIB_E_ARG;
        uint64_t t = (uint64_t)macs * (uint32_t)u->d[i].n;
        macs = t >> 31 ? 0x7FFFFFFFu : (uint32_t)t;
    }
    s_info.where = NRV_ON_CPU;
    s_info.macs = macs;
    s_info.cpu_estimate = s_info.estimate = s_info.cycles = s_info.planning = 0;
    s_info.swapped = s_info.shared = s_info.shifted = s_info.resident = s_info.seen = 0;
    s_info.w_words = s_info.x_words = s_info.jobs = 0;
    if (s_force == NRV_ON_CPU || !(s_hw.has_array | s_hw.has_cfu) || (s_force < 0 && macs < s_min_macs) || !macs)
        return 0;
    const uint8_t *a = (const uint8_t *)u->a, *x = (const uint8_t *)u->x;
    uint32_t meta = 0x80000000u | (uint32_t)(s_force + 1) << 24 | (uint32_t)u->nd << 20 | (uint32_t)u->ty << 16 |
                    (uint32_t)u->ta << 12 | (uint32_t)u->tx << 8 | (uint32_t)((uintptr_t)a & 3u) << 6 | (uint32_t)((uintptr_t)x & 3u) << 4 |
                    (uint32_t)is_kept(a, a) << 3 | (uint32_t)is_kept(x, x) << 2;
    uint32_t t0 = s_hal->cycles ? s_hal->cycles() : 0;
    plan_t *p = find(u, meta);
    if (!p && s_force < 0 && mul16(macs, s_cost.cpu_mac) < 2u * s_cost.plan) {
        /* a small job seen for the first time: planning would cost more than it can save, and if the shape
         * never comes back it would be wasted. Run it in C and only remember the shape. */
        p = &s_plan[s_victim];
        s_victim = (uint8_t)(s_victim + 1u == NRV_PLANS ? 0 : s_victim + 1u);
        for (int k = 0; k < u->nd; k++) set(&p->d[k], &u->d[k]);
        p->meta = meta; p->where = NRV_SEEN;
        s_info.cpu_estimate = mul16(macs, s_cost.cpu_mac);
        s_info.seen = 1;
        return 0;
    }
    if (!p || p->where == NRV_SEEN) {
        if (p) { s_victim = (uint8_t)(p - s_plan); p->meta = 0; }
        p = make(u, meta, 0, 0);
        if (s_hal->cycles) s_info.planning = s_hal->cycles() - t0;
    }
    if (overlap(p, u))
        return NRV_LIB_E_OVERLAP;
    s_info.cpu_estimate = p->cpu_est;
    s_info.estimate = p->est;
    if (p->where == NRV_ON_CPU)
        return 0;
    s_info.where = p->where;
    int parts = p->parts, rc = 1;
    uint32_t serial = 0;
    /* constant memory is re-checked on every call, over the whole operand */
    int ka = is_kept(a + p->lo[1], a + p->hi[1] - 1), kx = is_kept(x + p->lo[2], x + p->hi[2] - 1);
    ka |= s_hold; kx |= s_hold;
    for (int i = 0; i < parts; i++) {              /* one part per pair of bytes */
        if (i) {
            p = find(u, meta | (uint32_t)i << 28);
            if (!p) p = make(u, meta | (uint32_t)i << 28, i, s_info.where);
        }
        map_t *m = &p->m;
        m->q.a = p->da == 0x7FFFFFFF ? (const uint8_t *)&k_one : (m->swapped ? x : a) + p->da;
        m->q.x = (m->swapped ? a : x) + p->dx;
        m->kept = (uint8_t)(m->swapped ? kx : ka);
        m->q.y = (uint8_t *)u->y + p->dy;
        s_info.swapped = m->swapped; s_info.shared = m->shared; s_info.shifted = m->R > 1 ? m->R : 0;
#if NRV_USE_CFU
        if (p->where == NRV_ON_CFU) {
            run_cfu(m, u->add || i);
            continue;
        }
#endif
        /* two parts in a row with the same weights: load them once */
        int again = i && m->serial == serial && m->wl == 1 && m->S == 1 && !m->q.nb;
        serial = m->serial;
        if (run_array(m, u->add || i, again)) {
            s_hw.has_array = 0;                    /* not trusted again until nrv_set_hal() */
            forget();
            s_info.where = NRV_ON_CPU;
            rc = u->add ? NRV_LIB_E_HW : 0;        /* y = ...: the caller's loop writes everything again */
            break;
        }
    }
    s_info.cycles = s_hal->cycles ? s_hal->cycles() - t0 : 0;
    if (s_checker && rc == 1 && !u->add)
        s_checker(u);
    return rc;
}

int nrv_offload(const nrv_nest_t *u)
{
    nrv__use_split();
    nrv__use_columns();
    return nrv__go(u);
}

static void compare(const nrv_nest_t *u)
{
    nest_t q;
    load_as(&q, u, 0);
    s_check_err += run_cpu(&q, 0, 1);
}

void nrv_check(int on) { s_checker = on ? compare : 0; s_check_err = 0; }

int nrv_mac(const nrv_nest_t *u)
{
    int rc = nrv_offload(u);
    if (rc)
        return rc < 0 ? rc : NRV_LIB_OK;
    nrv_nest_t v = *u;
    static const int16_t zero = 0;
    for (int i = 0; i < v.nd; i++)
        if (v.d[i].n == 0) {
            if (v.d[i].sy) return NRV_LIB_OK;          /* no outputs */
            v.d[i].n = 1; v.a = v.x = &zero;           /* sum over nothing: 0 */
            for (int j = 0; j < v.nd; j++) v.d[j].sa = v.d[j].sx = 0;
        }
    plan_t e;
    extents(&e, &v);
    if (overlap(&e, &v))
        return NRV_LIB_E_OVERLAP;
    nest_t q;
    load_as(&q, &v, 0);
    run_cpu(&q, v.add, 0);
    return NRV_LIB_OK;
}

/* ------------------------------------------ packed 4-bit matrix x vectors */
void nrv_matmul_p4(const uint8_t *P, const int8_t *x, int xstep, int count, int32_t *acc, int rows, int cols)
{
    nrv_begin();
    if (rows <= 0 || cols <= 0 || count <= 0)
        return;
    uint32_t macs = (uint32_t)rows * (uint32_t)cols * (uint32_t)count;
    if (s_hw.has_array && s_force != NRV_ON_CPU && macs >= s_min_macs) {
        /* remembered like any other shape: the top bits of meta mark the packed format */
        nrv_nest_t u = { acc, P, x, NRV_Y32, NRV_I8, NRV_I8, 0, 3, {{ (rows + 1) / 2, rows, cols, 0 }, { count, rows, 0, xstep }, { cols, 0, 1, 1 }} };
        uint32_t meta = 0xC0000000u | (uint32_t)((uintptr_t)P & 3u) << 6 | (uint32_t)((uintptr_t)x & 3u) << 4 | (uint32_t)is_kept(P, P) << 3;
        plan_t *p = find(&u, meta);
        if (!p) {
            nest_t q;
            p = &s_plan[s_victim];
            s_victim = (uint8_t)(s_victim + 1u == NRV_PLANS ? 0 : s_victim + 1u);
            for (int i = 0; i < 3; i++) set(&p->d[i], &u.d[i]);
            q.y = (uint8_t *)acc; q.a = P; q.x = (const uint8_t *)x;
            q.ty = NRV_Y32; q.ta = q.tx = NRV_I8; q.sh = 0; q.axor = 0; q.w4 = 1;
            q.nb = 0; q.nm = 1; q.nn = count > 1; q.nk = 1;      /* the one-row and one-column loops stay */
            set(&q.d[0], &u.d[0]);
            set(&q.d[1], &u.d[1]);
            set(&q.d[1 + q.nn], &u.d[2]);
            plan(&p->m, &q);
            p->m.serial = ++s_serial;
            p->meta = meta;
            p->where = p->m.est != INF && p->m.est + s_cost.call < mul16(macs, s_cost.cpu_mac_slow) ? NRV_ON_ARRAY : NRV_ON_CPU;
        }
        if (p->where == NRV_ON_ARRAY) {
            p->m.kept = (uint8_t)is_kept(P, P + (size_t)((rows + 1) / 2) * (size_t)cols - 1);
            p->m.q.a = P; p->m.q.x = (const uint8_t *)x; p->m.q.y = (uint8_t *)acc;
            if (run_array(&p->m, 0, 0) == 0)
                return;
            s_hw.has_array = 0;                        /* not trusted again until nrv_set_hal() */
            forget();
        }
    }
    for (; count; count--, x += xstep, acc += rows)
        for (int r = 0; r < rows; r += 2) {
            const uint8_t *p = P + (size_t)(r >> 1) * (size_t)cols;
            uint32_t a0 = 0, a1 = 0;
            for (int c = 0; c < cols; c++) {
                a0 += (uint32_t)(((int8_t)(uint8_t)(p[c] << 4) >> 4) * x[c]);
                a1 += (uint32_t)(((int8_t)p[c] >> 4) * x[c]);
            }
            acc[r] = (int32_t)a0;
            if (r + 1 < rows)
                acc[r + 1] = (int32_t)a1;
        }
}
