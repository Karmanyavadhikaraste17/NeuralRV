/*
 * nrv_core.h - the one primitive under libnrv, and the porting interface.
 *
 * You do NOT need this file to use the library: include "nrv.h".
 *
 * THE PRIMITIVE.  Every kernel in libnrv is one multiply-accumulate loop nest:
 *
 *     for (i0 < n0) for (i1 < n1) ...
 *         y[i0*sy0 + i1*sy1 + ..]  +=  a[i0*sa0 + i1*sa1 + ..] * x[i0*sx0 + i1*sx1 + ..];
 *
 * i.e. one trip count and three strides (in elements) per loop. nrv_mac() takes that
 * description and decides at run time how to execute it: which operand sits in the array as
 * weights, whether neighbouring outputs share one sliding window, how to cut the job into
 * pieces that fit the local memories, DMA or CPU copy, or plain C when that is faster.
 * The result is always the exact integer result of the loops above (modulo 2^32 or 2^64).
 */
#ifndef NRV_CORE_H
#define NRV_CORE_H
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

/* ------------------------------------------------------------------ status */
#define NRV_LIB_OK          0
#define NRV_LIB_E_ARG      -1   /* null pointer, bad size, type not supported */
#define NRV_LIB_E_OVERLAP  -2   /* the output overlaps an input */
#define NRV_LIB_E_HW       -3   /* accelerator stopped answering while accumulating into y */

/* ----------------------------------------------------------- element types */
#define NRV_NONE 0
#define NRV_I8   1
#define NRV_U8   2
#define NRV_I16  3
#define NRV_Y32  4              /* 32-bit output, wraps like C unsigned arithmetic */
#define NRV_Y64  5              /* 64-bit output */

/* ------------------------------------------------------------ the loop nest */
#define NRV_MAX_LOOPS 6
typedef struct { int32_t n, sy, sa, sx; } nrv_loop_t;
typedef struct {
    void       *y;              /* int32_t or int64_t */
    const void *a, *x;
    uint8_t     ty, ta, tx;     /* NRV_Y32/Y64, NRV_I8/U8/I16 */
    uint8_t     add;            /* 0: y = sum, 1: y += sum */
    uint8_t     nd;             /* loops used in d[] (any order) */
    nrv_loop_t  d[NRV_MAX_LOOPS];
} nrv_nest_t;

/* Execute the nest. With add = 0 every (output loop) index must address a different y. */
int nrv_mac(const nrv_nest_t *nest);

/* Same, but only if the hardware is predicted to beat plain C. Returns 1 = done, 0 = not done
 * (y untouched: run your own loop), < 0 = error. The easy functions and nrvcc use this, so the
 * slow path is always the ordinary C loop. */
int nrv_offload(const nrv_nest_t *nest);

/* The pieces nrv_offload() consists of. nrv.h uses them so that a program links only what it needs:
 * _split: 16-bit and unsigned x unsigned operands; _columns: fast path for 2-D image windows. */
int  nrv__go(const nrv_nest_t *nest);
void nrv__hold(int mode);
void nrv__use_split(void);
void nrv__use_columns(void);

/* ------------------------------------------------- what the library decided */
#define NRV_ON_CPU   0
#define NRV_ON_ARRAY 1          /* bus-attached N x N array (NPU v2) */
#define NRV_ON_CFU   2          /* custom instruction inside the CPU (LiteX/VexRiscv) */
typedef struct {
    uint8_t  where;             /* NRV_ON_* */
    uint8_t  swapped;           /* 1: x sits in the array as weights, a streams */
    uint8_t  shared;            /* 1: neighbouring outputs share one loaded window */
    uint8_t  shifted;           /* rows used as shifted copies of one filter (0/1 = none) */
    uint8_t  resident;          /* 1: weights were still in the array from an earlier call */
    uint8_t  seen;              /* 1: small job, first call of this shape: ran in C without planning */
    uint32_t macs;              /* multiply-accumulates in the nest */
    uint32_t cpu_estimate;      /* predicted cycles for plain C */
    uint32_t estimate;          /* predicted cycles for the choice made */
    uint32_t cycles;            /* measured cycles of the whole call (0 without a cycle counter) */
    uint32_t planning;          /* of these, spent on working out how to do it: first call of a shape only */
    uint32_t w_words, x_words, jobs;
} nrv_info_t;
const nrv_info_t *nrv_last(void);

/* ----------------------------------------------------------------- control */
void nrv_begin(void);                          /* optional: probe the hardware now */
void nrv_force(int where);                     /* tests: NRV_ON_CPU, NRV_ON_ARRAY, NRV_ON_CFU, -1 = automatic */
void nrv_check(int on);                        /* recompute every output in plain C and compare */
uint32_t nrv_check_errors(void);
int  nrv_keep(const void *p, size_t bytes);    /* promise: this memory does not change */
void nrv_evict(void);                          /* call after writing the memories of the array yourself */
void nrv_unkeep(const void *p);                /* end of the promise (NULL = all) */

/* ------------------------------------------------------- porting interface */
typedef struct {
    uint8_t  has_array, has_cfu;
    uint8_t  n;                 /* the array is n x n: n rows, n bytes per row and step (4, 8, 16) */
    uint32_t w_bytes, x_bytes;  /* local weight / data memory */
    volatile uint32_t *w, *x;   /* where the CPU sees them */
} nrv_hw_t;
const nrv_hw_t *nrv_hw(void);

typedef struct {                /* costs in 1/16 cycle, measured on the target */
    uint16_t cpu_mac, cpu_mac_slow, cpu_out;   /* plain C: per product (int8, contiguous / other), per output */
    uint16_t word;              /* copy one aligned word into the array memories */
    uint16_t pack, seg;         /* one word from unaligned contiguous bytes; start of one such piece */
    uint16_t byte, strided;     /* one byte of a short run; of a long run with gaps (16-bit data, columns) ... */
    uint16_t miss;              /* ... plus this per byte of gap up to 16: the bytes lie on different cache lines */
    uint16_t trans;             /* one word of a 4x4 byte transpose (2-D windows) */
    uint16_t dma, dma_row;      /* DMA: per word, per row */
    uint16_t row;               /* per weight row */
    uint16_t job, out;          /* per job, per result read back */
    uint16_t sum;               /* extra per result when it is shifted / added to a 64-bit output by the CPU */
    uint16_t load;              /* per data (re)load */
    /* the last three in whole cycles: */
    uint16_t general;           /* extra per row / vector that needs the general packing routine */
    uint16_t call, slab;        /* per call; per piece of a long sum */
    uint16_t plan;              /* working out how to do a new shape */
    uint16_t cfu_op, cfu_row;
} nrv_cost_t;
const nrv_cost_t *nrv_cost(void);
void nrv_set_cost(const nrv_cost_t *c);

typedef int32_t __attribute__((may_alias)) nrv_y32_t;

/* `count` jobs in a row. Job c: for every array row r in `rows`
 *     acc[r] = (clear ? 0 : acc[r]) + sum over kt steps of n bytes of  weight * data
 * weights start at row-word w + c*wstep, data at step x + c*xstep (at most one of the two steps
 * is not 0); then, unless n_out = 0,
 *     y[c*gy + i*ys] (+)= acc[i]   for i < n_out.
 * The whole burst repeats `reps` times with x += xrep, y += yrep.                          */
typedef struct {
    uint32_t   w, x, kt, rows, count, xstep, wstep, reps, xrep;
    nrv_y32_t *y;
    int32_t    gy, ys, yrep;
    uint8_t    n_out, clear, add, w4;
} nrv_run_t;

/* Fill this in to run libnrv on another accelerator (PORTING.md). */
typedef struct {
    int  (*probe)(nrv_hw_t *hw);
    void (*open)(int data_is_u8);                       /* before the first run of a call */
    int  (*run)(const nrv_run_t *r);                    /* 0 = ok, else hardware error */
    int  (*dma)(volatile uint32_t *dst, uint32_t step,  /* or NULL: n rows of `run` words, dst += step */
                const uint32_t *src, uint32_t run, uint32_t n);
    int32_t (*cfu_dot)(const uint32_t *w, const uint32_t *x, uint32_t words);  /* or NULL */
    uint32_t (*cycles)(void);                                                   /* or NULL */
} nrv_hal_t;
void nrv_set_hal(const nrv_hal_t *hal);        /* NULL = built-in */
extern const nrv_hal_t nrv_builtin_hal;
extern const nrv_cost_t nrv_builtin_cost;

/* Packed 4-bit weights (sw/nrv_nn, docs/CONTRACTS.md section 2): one byte holds row 2p (low nibble) and
 * row 2p+1 (high nibble). acc[v*rows + r] = sum_c W[r][c] * x[v*xstep + c] for `count` vectors. */
void nrv_matmul_p4(const uint8_t *packed, const int8_t *x, int xstep, int count, int32_t *acc, int rows, int cols);

#ifdef __cplusplus
}
#endif
#endif
