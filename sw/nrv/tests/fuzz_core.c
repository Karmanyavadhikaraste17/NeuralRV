/* Random loop nests against the obvious C loops, on every array size / memory size / back-end.
 *   fuzz_core [cases per profile] [seed] */
#include <time.h>
#include "mock_hw.h"

static uint64_t rs = 88172645463325252ull;
static uint32_t rnd(void) { rs ^= rs << 13; rs ^= rs >> 7; rs ^= rs << 17; return (uint32_t)(rs >> 11); }
static int ri(int lo, int hi) { return lo + (int)(rnd() % (uint32_t)(hi - lo + 1)); }

static int32_t get(const void *p, int t, long i)
{
    return t == NRV_I8 ? ((const int8_t *)p)[i] : t == NRV_U8 ? ((const uint8_t *)p)[i] : ((const int16_t *)p)[i];
}
static void ref(const nrv_nest_t *q, int lvl, long y, long a, long x)
{
    if (lvl == q->nd) {
        int64_t v = (int64_t)get(q->a, q->ta, a) * get(q->x, q->tx, x);
        if (q->ty == NRV_Y64) ((uint64_t *)q->y)[y] += (uint64_t)v;
        else ((uint32_t *)q->y)[y] += (uint32_t)v;
        return;
    }
    const nrv_loop_t *l = &q->d[lvl];
    for (int i = 0; i < l->n; i++) ref(q, lvl + 1, y + (long)i * l->sy, a + (long)i * l->sa, x + (long)i * l->sx);
}
/* exactly sized heap block so that AddressSanitizer sees any stray access */
static void *block(long lo, long hi, int es, long *shift, int misalign)
{
    size_t n = (size_t)(hi - lo + 1) * (size_t)es;
    uint8_t *p = (uint8_t *)malloc(n + (size_t)misalign);
    for (size_t i = 0; i < n + (size_t)misalign; i++) p[i] = (uint8_t)(rnd() % 7 == 0 ? (rnd() & 1 ? 0x80 : 0x7F) : rnd() % 5 == 0 ? 0 : rnd());
    *shift = -lo;
    return p + misalign;
}
static void range(const nrv_nest_t *q, int f, long *lo, long *hi)
{
    *lo = *hi = 0;
    for (int i = 0; i < q->nd; i++) {
        long s = f == 0 ? q->d[i].sy : f == 1 ? q->d[i].sa : q->d[i].sx, e = (long)(q->d[i].n - 1) * s;
        if (e < 0) *lo += e; else *hi += e;
    }
}

enum { MATMUL, CONV1, CONV2, DEPTH, RANDOM, DOTP, KINDS };
static void make(nrv_nest_t *q, int kind)
{
    memset(q, 0, sizeof *q);
    int pad = rnd() % 3 ? 0 : ri(1, 5);
    if (kind == MATMUL) {
        int M = ri(1, 24), N = ri(1, 24), K = rnd() % 4 ? ri(1, 70) : ri(1, 700), t = rnd() & 1, ty = rnd() & 1;
        q->nd = 3;
        q->d[0] = (nrv_loop_t){ M, ty ? N + pad : 1, K + pad, 0 };
        q->d[1] = (nrv_loop_t){ N, ty ? 1 : M + pad, 0, t ? 1 : K + pad };
        q->d[2] = (nrv_loop_t){ K, 0, 1, t ? N + pad : 1 };
    } else if (kind == CONV1) {
        int F = ri(1, 9), T = ri(1, 40), C = ri(1, 5), L = ri(1, 90), s = ri(1, 3), rev = rnd() & 1;
        q->nd = 4;
        q->d[0] = (nrv_loop_t){ F, L, T * C, 0 };
        q->d[1] = (nrv_loop_t){ L, 1, 0, s * C };
        q->d[2] = (nrv_loop_t){ T, 0, rev ? -C : C, C };
        q->d[3] = (nrv_loop_t){ C, 0, 1, 1 };
    } else if (kind == CONV2) {
        int M = ri(1, 10), KH = ri(1, 5), KW = ri(1, 5), C = ri(1, 4), H = ri(1, 9), W = ri(1, 12), sw = ri(1, 2), iw = W * sw + KW + pad;
        q->nd = 6;
        q->d[0] = (nrv_loop_t){ M, 1, KH * KW * C, 0 };
        q->d[1] = (nrv_loop_t){ H, W * M, 0, iw * C };
        q->d[2] = (nrv_loop_t){ W, M, 0, sw * C };
        q->d[3] = (nrv_loop_t){ KH, 0, KW * C, iw * C };
        q->d[4] = (nrv_loop_t){ KW, 0, C, C };
        q->d[5] = (nrv_loop_t){ C, 0, 1, 1 };
    } else if (kind == DEPTH) {
        int C = ri(1, 7), KH = ri(1, 4), KW = ri(1, 4), H = ri(1, 7), W = ri(1, 9), iw = W + KW - 1 + pad;
        q->nd = 5;
        q->d[0] = (nrv_loop_t){ C, 1, KH * KW, 1 };
        q->d[1] = (nrv_loop_t){ H, W * C, 0, iw * C };
        q->d[2] = (nrv_loop_t){ W, C, 0, C };
        q->d[3] = (nrv_loop_t){ KH, 0, KW, iw * C };
        q->d[4] = (nrv_loop_t){ KW, 0, 1, C };
    } else if (kind == DOTP) {
        q->nd = 1;
        q->d[0] = (nrv_loop_t){ ri(1, 3000), 0, rnd() & 1 ? 1 : ri(-3, 3), rnd() & 1 ? 1 : ri(-3, 3) };
    } else {                        /* arbitrary strides, any sign, output addresses kept distinct */
        q->nd = (uint8_t)ri(0, 5);
        int span = 1, budget = 20000;
        for (int i = 0; i < q->nd; i++) {
            int n = ri(1, 12);
            if (n > budget) n = 1;
            budget /= n;
            int out = rnd() % 3 != 0, sy = 0;
            if (out) { sy = span; span *= n; if (rnd() & 1) sy = -sy; }
            q->d[i] = (nrv_loop_t){ n, sy, rnd() % 3 ? ri(-9, 9) : 0, rnd() % 3 ? ri(-9, 9) : 0 };
        }
    }
    for (int i = q->nd - 1; i > 0; i--) {   /* order of the loops must not matter */
        int j = ri(0, i);
        nrv_loop_t t = q->d[i]; q->d[i] = q->d[j]; q->d[j] = t;
    }
    q->ta = (uint8_t)(rnd() % 3 ? NRV_I8 : ri(NRV_I8, NRV_I16));
    q->tx = (uint8_t)(rnd() % 3 ? NRV_I8 : ri(NRV_I8, NRV_I16));
    q->ty = rnd() % 4 ? NRV_Y32 : NRV_Y64;
    q->add = rnd() % 3 == 0;
}

static unsigned long on[3], n_shift, n_share, n_swap, n_slab, n_res, n_case;

/* one nest with its data and the reference result */
typedef struct {
    nrv_nest_t q;
    uint8_t *a, *x, *y, *y2;
    size_t na, nx, ny;                  /* bytes */
    long y0;                            /* index of y[0] */
    int ma, mx, kind, kept;
} case_t;

static void scramble(uint8_t *p, size_t n) { for (size_t i = 0; i < n; i++) p[i] = (uint8_t)(rnd() % 6 == 0 ? (rnd() & 1 ? 0x80 : 0x7F) : rnd()); }

/* expected result by the plain loops, into y2; y itself starts from garbage */
static void reference(case_t *c)
{
    nrv_nest_t r = c->q;
    scramble(c->y, c->ny);
    memcpy(c->y2, c->y, c->ny);
    r.y = c->y2 + c->y0 * (r.ty == NRV_Y64 ? 8 : 4);
    if (!r.add) {                       /* ref() accumulates: clear exactly the addressed outputs */
        int idx[NRV_MAX_LOOPS] = {0};
        long p = 0;
        for (;;) {
            if (r.ty == NRV_Y64) ((int64_t *)r.y)[p] = 0; else ((int32_t *)r.y)[p] = 0;
            int i = r.nd - 1;
            for (; i >= 0; i--) { if (++idx[i] < r.d[i].n) { p += r.d[i].sy; break; } p -= (long)(r.d[i].n - 1) * r.d[i].sy; idx[i] = 0; }
            if (i < 0) break;
        }
    }
    ref(&r, 0, 0, 0, 0);
}
static void open_case(case_t *c)
{
    nrv_nest_t *q = &c->q;
    c->kind = ri(0, KINDS - 1);
    make(q, c->kind);
    long lo[3], hi[3], sh[3];
    for (int f = 0; f < 3; f++) range(q, f, &lo[f], &hi[f]);
    int ea = q->ta == NRV_I16 ? 2 : 1, ex = q->tx == NRV_I16 ? 2 : 1, ey = q->ty == NRV_Y64 ? 8 : 4;
    c->ma = ea == 1 && rnd() % 3 == 0 ? ri(1, 3) : 0; c->mx = ex == 1 && rnd() % 3 == 0 ? ri(1, 3) : 0;
    c->a = block(lo[1], hi[1], ea, &sh[1], c->ma); c->x = block(lo[2], hi[2], ex, &sh[2], c->mx);
    c->y = block(lo[0], hi[0], ey, &sh[0], 0);
    c->na = (size_t)(hi[1] - lo[1] + 1) * (size_t)ea; c->nx = (size_t)(hi[2] - lo[2] + 1) * (size_t)ex; c->ny = (size_t)(hi[0] - lo[0] + 1) * (size_t)ey;
    c->y2 = (uint8_t *)malloc(c->ny);
    c->y0 = sh[0];
    c->kept = 0;
    q->a = c->a + sh[1] * ea; q->x = c->x + sh[2] * ex; q->y = c->y + sh[0] * ey;
}
static void close_case(case_t *c) { free(c->a - c->ma); free(c->x - c->mx); free(c->y); free(c->y2); }
static int check(case_t *c, int force)
{
    reference(c);
    nrv_force(force);
    int rc = nrv_mac(&c->q);
    const nrv_info_t *in = nrv_last();
    const nrv_nest_t *q = &c->q;
    on[in->where]++; n_case++;
    n_shift += in->shifted > 1; n_share += in->shared; n_swap += in->swapped; n_res += in->resident;
    n_slab += in->where == NRV_ON_ARRAY && in->macs > 0 && in->w_words * 4 > hw.wb;
    if (rc == 0 && memcmp(c->y, c->y2, c->ny) == 0)
        return 0;
    printf("MISMATCH rc=%d kind=%d N=%u w=%u x=%u force=%d types a%d x%d y%d add=%d kept=%d where=%d swap=%d shared=%d shifted=%d res=%d\n",
           rc, c->kind, hw.n, hw.wb, hw.xb, force, q->ta, q->tx, q->ty, q->add, c->kept, in->where, in->swapped, in->shared, in->shifted, in->resident);
    for (int i = 0; i < q->nd; i++) printf("   loop n=%d sy=%d sa=%d sx=%d\n", q->d[i].n, q->d[i].sy, q->d[i].sa, q->d[i].sx);
    return 1;
}
static int one(int force)
{
    case_t c;
    open_case(&c);
    int bad = check(&c, force);
    close_case(&c);
    return bad;
}
/* packed 4-bit weights, several vectors, each shape called three times (planned, remembered, resident) */
static int packed(int force)
{
    int rows = ri(1, 40), cols = rnd() % 5 ? ri(1, 90) : ri(1, 400), count = ri(1, 9), step = rnd() % 3 ? cols : cols + ri(1, 5);
    size_t np = (size_t)((rows + 1) / 2) * (size_t)cols, nx = (size_t)step * (size_t)(count - 1) + (size_t)cols, ny = (size_t)(rows * count);
    int mp = ri(0, 3), mx = ri(0, 3), bad = 0, keep = rnd() & 1;
    uint8_t *P = (uint8_t *)malloc(np + (size_t)mp) + mp, *x = (uint8_t *)malloc(nx + (size_t)mx) + mx;
    int32_t *y = (int32_t *)malloc(ny * 4);
    scramble(P, np);
    if (keep) nrv_keep(P, np);
    nrv_force(force);
    for (int k = 0; k < 3 && !bad; k++) {
        if (!keep) scramble(P, np);
        scramble(x, nx);
        nrv_matmul_p4(P, (const int8_t *)x, step, count, y, rows, cols);
        n_case++;
        for (int v = 0; v < count; v++) for (int r = 0; r < rows; r++) {
            int32_t s = 0;
            for (int c = 0; c < cols; c++) {
                int b = P[(r / 2) * cols + c], w = r & 1 ? b >> 4 : b & 15;
                s += (w > 7 ? w - 16 : w) * (int8_t)x[v * step + c];
            }
            bad |= y[v * rows + r] != s;
        }
    }
    if (bad) printf("MISMATCH packed4 rows=%d cols=%d count=%d step=%d force=%d N=%u\n", rows, cols, count, step, force, hw.n);
    nrv_unkeep(NULL);
    free(P - mp); free(x - mx); free(y);
    return bad;
}
/* A program that keeps calling the same few shapes: remembered plans, constant tables that stay in the
 * array, and data that changes between calls, in random order. Shape 1 is shape 0 with other arrays. */
static int mix(int force)
{
    case_t c[4];
    int bad = 0;
    for (int i = 0; i < 4; i++) {
        open_case(&c[i]);
        if (i == 1) {
            close_case(&c[1]);
            c[1] = c[0];
#define COPY(p, n, m) do { uint8_t *t_ = (uint8_t *)malloc(c[1].n + (size_t)(m)) + (m); c[1].q.p = t_ + ((const uint8_t *)c[1].q.p - c[1].p); c[1].p = t_; scramble(t_, c[1].n); } while (0)
            COPY(a, na, c[1].ma); COPY(x, nx, c[1].mx); COPY(y, ny, 0);
            c[1].y2 = (uint8_t *)malloc(c[1].ny);
        }
    }
    for (int k = 0; k < 14 && !bad; k++) {
        case_t *p = &c[ri(0, 3)];
        if (rnd() % 4 == 0 && !(p->kept & 1)) { nrv_keep(p->a, p->na); p->kept |= 1; }
        if (rnd() % 6 == 0 && !(p->kept & 2)) { nrv_keep(p->x, p->nx); p->kept |= 2; }
        if (rnd() % 8 == 0) { nrv_unkeep(NULL); for (int i = 0; i < 4; i++) c[i].kept = 0; }
        if (!(p->kept & 1)) scramble(p->a, p->na);
        if (!(p->kept & 2)) scramble(p->x, p->nx);
        bad = check(p, force);
    }
    nrv_unkeep(NULL);
    for (int i = 0; i < 4; i++) close_case(&c[i]);
    return bad;
}

int main(int argc, char **argv)
{
    int cases = argc > 1 ? atoi(argv[1]) : 3000;
    if (argc > 2) rs ^= (uint64_t)strtoull(argv[2], 0, 10) * 0x9E3779B97F4A7C15ull;
    static const struct { uint32_t n, w, x; int arr, cfu, dma; const char *name; } prof[] = {
        { 4, 1024, 1024, 1, 0, 1, "NeuralRV SoC, 4x4, 1 KB + 1 KB, DMA" },
        { 8, 1024, 1024, 1, 0, 1, "8x8 array, 1 KB + 1 KB, DMA" },
        { 16, 1024, 1024, 1, 0, 0, "16x16 array, 1 KB + 1 KB" },
        { 16, 16384, 4096, 1, 0, 1, "16x16 array, 16 KB + 4 KB, DMA" },
        { 4, 4096, 1024, 1, 1, 0, "LiteX: 4x4 array + CFU" },
        { 4, 256, 128, 1, 0, 1, "tiny 4x4 array, 256 B + 128 B" },
        { 4, 0, 0, 0, 1, 0, "CFU only" },
        { 0, 0, 0, 0, 0, 0, "no accelerator" },
        { 32, 4096, 4096, 1, 0, 0, "unsupported 32x32 array (must fall back to C)" } };
    int bad = 0;
    for (unsigned p = 0; p < sizeof prof / sizeof prof[0]; p++) {
        mock_setup(prof[p].n, prof[p].w, prof[p].x, prof[p].arr, prof[p].cfu, prof[p].dma);
        memset(on, 0, sizeof on); n_shift = n_share = n_swap = n_slab = n_res = n_case = 0;
        int b = 0;
        for (int i = 0; i < cases && b < 3; i++) {
            int force = i % 3 == 0 ? -1 : prof[p].arr && i % 3 == 1 ? NRV_ON_ARRAY : prof[p].cfu ? NRV_ON_CFU : -1;
            b += i % 8 == 7 ? mix(force) : i % 8 == 3 ? packed(force) : one(force);
        }
        printf("%s %-46s %6lu runs: C %lu, array %lu (shifted %lu, shared %lu, swapped %lu, resident %lu, re-loaded %lu), CFU %lu\n",
               b ? "FAIL" : "PASS", prof[p].name, n_case, on[0], on[1], n_shift, n_share, n_swap, n_res, n_slab, on[2]);
        bad += b;
    }
    printf(bad ? "NRV CORE FUZZ FAILED\n" : "NRV CORE FUZZ PASSED\n");
    return bad != 0;
}
