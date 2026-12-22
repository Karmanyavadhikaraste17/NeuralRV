/**
 * @file nrv_sys.c
 * @brief Zero-RTL, contract-enforced C99 systolic runtime (NeuralRV NPU v2/v2.1, CFU, Legacy NPU, CPU).
 */
#include "nrv_sys.h"
#include <string.h>

#if defined(__riscv) && !defined(NRV_TARGET_LITEX)
#include "neuralrv_regs.h"
#include "nrv_npu.h"
#include "nrv_vmm.h"
#elif defined(__riscv) && defined(NRV_TARGET_LITEX)
#include <generated/soc.h>
#include <generated/mem.h>
#include <generated/csr.h>
#ifdef VMM_BASE
#define NRV_VMM_BASE ((uint32_t)VMM_BASE)
#endif
#include "nrv_vmm_regs.h"
#endif

#ifndef NRV_SYS_DEFAULT_ARENA_WORDS
#define NRV_SYS_DEFAULT_ARENA_WORDS 512u
#endif
#define NRV_ARENA_MAX_SLOTS 16
#define NRV_VMM_TIMEOUT     1000000u
#define NRV_VMM_FIXED_N     4
#define NRV_PLAN_MAGIC      0x4E504C32u

/* ------------------------------------------------------------------ global runtime state */
typedef struct {
    size_t  off;
    size_t  bytes;
    uint8_t used;
} nrv_arena_slot_t;

typedef struct {
    uint32_t      magic;
    uint32_t      plan_id;
    const void   *A;
    uint32_t     *packed_w;
    uint32_t     *packed_lo;
    size_t        arena_off;
    size_t        arena_bytes;
    int32_t       M, K, lda, n_hint;
    uint32_t      wflags, prec;
    nrv_backend_t backend;
    uint16_t      m_blocks, k_slabs, slab_words, cols_per_chunk, bpr;
    uint32_t      pred_first, pred_next;
    uint32_t      pred_w_words, pred_x_words, pred_jobs, pred_acc_reads;
    uint8_t       loop_w_stat, bp_exact, use_incore;
} nrv_plan_impl_t;

typedef char nrv_plan_size_chk[(sizeof(nrv_plan_impl_t) <= sizeof(nrv_plan_t)) ? 1 : -1];

static uint32_t         s_default_arena[NRV_SYS_DEFAULT_ARENA_WORDS];
static uint8_t         *s_arena_ptr = NULL;
static size_t           s_arena_cap = 0u;
static size_t           s_arena_top = 0u;
static nrv_arena_slot_t s_arena_slots[NRV_ARENA_MAX_SLOTS];

static nrv_caps_t       s_caps;
static nrv_stats_t      s_stats;
static nrv_cost_t       s_cost;
static uint32_t         s_flags = 0u;
static uint32_t       (*s_cyc_fn)(void) = NULL;
static int              s_inited = 0;
static uint32_t         s_next_plan_id = 1u;
static uint32_t         s_wmem_owner_id = 0u;
static uint32_t         s_cfu_owner_id = 0u;

#if !defined(__riscv) || defined(NRV_SYS_ENABLE_MOCK_HAL)
static nrv_sys_hal_t    s_custom_hal;
static int              s_use_custom_hal = 0;
#endif

/* ========================================================================= */
/* Helpers: timing, packing, wrapping, arena                                 */
/* ========================================================================= */

static uint32_t read_cyc(void)
{
    if (s_cyc_fn)
        return s_cyc_fn();
#ifdef __riscv
    uint32_t c;
    __asm__ volatile("csrr %0, mcycle" : "=r"(c));
    return c;
#else
    return 0u;
#endif
}

static inline int32_t nib_lo_s(uint8_t b) { return (int32_t)((int8_t)(uint8_t)(b << 4) >> 4); }
static inline int32_t nib_hi_s(uint8_t b) { return (int32_t)((int8_t)b >> 4); }

static inline int32_t wrap_add32(int32_t a, int32_t b)
{
    return (int32_t)((uint32_t)a + (uint32_t)b);
}

static inline int32_t wrap_shl4_add32(int32_t hi, int32_t lo)
{
    return (int32_t)(((uint32_t)hi << 4) + (uint32_t)lo);
}

static inline uint32_t pack_s8_4(const int8_t *row, int k0, int k_end)
{
    uint32_t w = 0u;
    if (!row || k0 >= k_end)
        return 0u;
    if (k0 + 4 <= k_end) {
        memcpy(&w, row + k0, 4);
        return w;
    }
    for (int j = 0; j < 4; j++) {
        int k = k0 + j;
        if (k < k_end)
            w |= (uint32_t)(uint8_t)row[k] << (8 * j);
    }
    return w;
}

static inline uint32_t pack_u8_4(const uint8_t *row, int k0, int k_end)
{
    uint32_t w = 0u;
    if (!row || k0 >= k_end)
        return 0u;
    if (k0 + 4 <= k_end) {
        memcpy(&w, row + k0, 4);
        return w;
    }
    for (int j = 0; j < 4; j++) {
        int k = k0 + j;
        if (k < k_end)
            w |= (uint32_t)row[k] << (8 * j);
    }
    return w;
}

static void arena_reset(void *buf, size_t bytes)
{
    if (buf) {
        uintptr_t p = (uintptr_t)buf;
        uintptr_t aligned = (p + 3u) & ~(uintptr_t)3u;
        size_t trim = (size_t)(aligned - p);
        s_arena_ptr = (uint8_t *)aligned;
        s_arena_cap = (bytes > trim) ? ((bytes - trim) & ~(size_t)3u) : 0u;
    } else {
        s_arena_ptr = (uint8_t *)s_default_arena;
        s_arena_cap = sizeof(s_default_arena);
    }
    s_arena_top = 0u;
    memset(s_arena_slots, 0, sizeof(s_arena_slots));
}

static void *arena_alloc(size_t bytes, size_t *off_out, size_t *bytes_out)
{
    size_t sz = (bytes + 3u) & ~(size_t)3u;
    if (sz == 0u || s_arena_top + sz > s_arena_cap)
        return NULL;
    int slot = -1;
    for (int i = 0; i < NRV_ARENA_MAX_SLOTS; i++) {
        if (!s_arena_slots[i].used && s_arena_slots[i].bytes == 0u) {
            slot = i;
            break;
        }
    }
    if (slot < 0)
        return NULL;
    size_t off = s_arena_top;
    s_arena_slots[slot].off = off;
    s_arena_slots[slot].bytes = sz;
    s_arena_slots[slot].used = 1u;
    s_arena_top += sz;
    if (off_out)   *off_out = off;
    if (bytes_out) *bytes_out = sz;
    return (void *)(s_arena_ptr + off);
}

static void arena_free(size_t off, size_t bytes)
{
    if (bytes == 0u)
        return;
    for (int i = 0; i < NRV_ARENA_MAX_SLOTS; i++) {
        if (s_arena_slots[i].used && s_arena_slots[i].off == off && s_arena_slots[i].bytes == bytes) {
            s_arena_slots[i].used = 0u;
            break;
        }
    }
    /* Reclaim any contiguous dead tail back down toward zero. */
    int shrunk = 1;
    while (shrunk) {
        shrunk = 0;
        for (int i = 0; i < NRV_ARENA_MAX_SLOTS; i++) {
            if (!s_arena_slots[i].used && s_arena_slots[i].bytes > 0u &&
                s_arena_slots[i].off + s_arena_slots[i].bytes == s_arena_top) {
                s_arena_top = s_arena_slots[i].off;
                s_arena_slots[i].off = 0u;
                s_arena_slots[i].bytes = 0u;
                shrunk = 1;
            }
        }
    }
}

static size_t arena_avail(void)
{
    return (s_arena_cap > s_arena_top) ? (s_arena_cap - s_arena_top) : 0u;
}

/* ========================================================================= */
/* Reference CPU kernels (G1 exact mod-2^32 two's complement)                */
/* ========================================================================= */

static void cpu_matvec(const void *W, int32_t stride, const int8_t *x, int32_t *y,
                       int32_t rows, int32_t cols, uint32_t prec)
{
    if (prec == NRV_PREC_PACKED4) {
        const uint8_t *P = (const uint8_t *)W;
        for (int32_t r = 0; r < rows; r += 2) {
            const uint8_t *pr = P + (size_t)(r >> 1) * (size_t)stride;
            uint32_t a0 = 0u, a1 = 0u;
            for (int32_t c = 0; c < cols; c++) {
                int32_t xv = x[c];
                uint8_t b = pr[c];
                a0 += (uint32_t)(nib_lo_s(b) * xv);
                a1 += (uint32_t)(nib_hi_s(b) * xv);
            }
            y[r] = (int32_t)a0;
            if (r + 1 < rows)
                y[r + 1] = (int32_t)a1;
        }
        return;
    }
    const int8_t *S = (const int8_t *)W;
    for (int32_t r = 0; r < rows; r++) {
        const int8_t *wr = S + (size_t)r * (size_t)stride;
        uint32_t acc = 0u;
        for (int32_t c = 0; c < cols; c++)
            acc += (uint32_t)((int32_t)wr[c] * (int32_t)x[c]);
        y[r] = (int32_t)acc;
    }
}

/* ========================================================================= */
/* Hardware Abstraction Layer (Own SoC / LiteX VexRiscv / Host Sim)          */
/* ========================================================================= */

#if defined(__riscv) && !defined(NRV_TARGET_LITEX)

static int own_probe(nrv_caps_t *c)
{
    uint32_t id = NRV_VMM_REG(NRV_ID);
    uint32_t info = NRV_VMM_REG(NRV_INFO);
    uint32_t n = (info >> 24) & 0xFFu;
    if (id == NRV_VMM_ID_VALUE && n >= 4u && n <= 16u) {
        uint32_t feat = NRV_VMM_REG(NRV_FEATURES);
        c->has_vmm = 1u;
        c->vmm_n = (uint8_t)n;
        c->vmm_wmem_words = (uint16_t)((info >> 12) & 0xFFFu);
        c->vmm_xmem_words = (uint16_t)(info & 0xFFFu);
        c->has_bp = (uint8_t)(((feat >> 24) >= 0x21u) && (feat & 1u));
        c->bp_pd = (uint8_t)((feat >> 16) & 0x3Fu);
        NRV_VMM_REG(NRV_XZP) = 0u;
        NRV_VMM_REG(NRV_XBASE) = 0u;
        NRV_VMM_REG(NRV_STATUS) = NRV_ST_DONE;
    } else {
        static const int8_t id4[NRV_NPU_DIM][NRV_NPU_DIM] = {
            {1, 0, 0, 0}, {0, 1, 0, 0}, {0, 0, 1, 0}, {0, 0, 0, 1}
        };
        static const int8_t v4[NRV_NPU_DIM] = {1, -2, 3, -4};
        int32_t o4[NRV_NPU_DIM] = {0, 0, 0, 0};
        nrv_npu_init();
        if (nrv_npu_tile4(id4, v4, NULL, o4) == NRV_NPU_OK &&
            o4[0] == 1 && o4[1] == -2 && o4[2] == 3 && o4[3] == -4)
            c->has_legacy_npu = 1u;
    }
    return 0;
}

static void own_write_wmem(uint32_t base, const uint32_t *src, size_t words)
{
    volatile uint32_t *d = (volatile uint32_t *)NRV_VMM_WMEM + base;
    for (size_t i = 0; i < words; i++)
        d[i] = src[i];
}

static void own_write_xmem(uint32_t base, const uint32_t *src, size_t words)
{
    volatile uint32_t *d = (volatile uint32_t *)NRV_VMM_XMEM + base;
    for (size_t i = 0; i < words; i++)
        d[i] = src[i];
}

static int own_vmm_run_raw(uint32_t wbase, uint32_t xbase, uint32_t kt,
                           uint32_t row_en, int w4, int clear_acc, int zskip,
                           int32_t *acc_out, int n_acc)
{
    NRV_VMM_REG(NRV_STATUS) = NRV_ST_DONE;
    NRV_VMM_REG(NRV_KT) = kt;
    NRV_VMM_REG(NRV_XBASE) = xbase;
    NRV_VMM_REG(NRV_XZP) = 0u;
    NRV_VMM_REG(NRV_WBASE_A) = wbase;
    NRV_VMM_REG(NRV_ROWEN_A) = row_en;
    NRV_VMM_REG(NRV_NOUT_A) = (uint32_t)n_acc;
    uint32_t ctrl = NRV_CTRL_START | (clear_acc ? NRV_CTRL_CLEAR_ACC : 0u) |
                    (w4 ? NRV_CTRL_MODE_W4 : 0u) | (zskip ? NRV_CTRL_ZSKIP : 0u);
    NRV_VMM_REG(NRV_CTRL) = ctrl;
    uint32_t t = 0u;
    while (!(NRV_VMM_REG(NRV_STATUS) & NRV_ST_DONE))
        if (++t > NRV_VMM_TIMEOUT)
            return -1;
    if (acc_out)
        for (int i = 0; i < n_acc; i++)
            acc_out[i] = (int32_t)NRV_VMM_REG(NRV_ACC(i));
    NRV_VMM_REG(NRV_STATUS) = NRV_ST_DONE;
    return 0;
}

static int own_legacy_mv(const int8_t *W, int stride, const int8_t *x,
                         const int32_t *bias, int32_t *y, int M, int K)
{
    int8_t  tile[NRV_NPU_DIM][NRV_NPU_DIM];
    int8_t  xt[NRV_NPU_DIM];
    int32_t part[NRV_NPU_DIM];
    for (int m0 = 0; m0 < M; m0 += NRV_NPU_DIM) {
        uint32_t acc[NRV_NPU_DIM] = {0u, 0u, 0u, 0u};
        for (int k0 = 0; k0 < K; k0 += NRV_NPU_DIM) {
            for (int r = 0; r < NRV_NPU_DIM; r++) {
                xt[r] = (k0 + r < K) ? x[k0 + r] : 0;
                for (int c = 0; c < NRV_NPU_DIM; c++)
                    tile[r][c] = (m0 + r < M && k0 + c < K) ? W[(size_t)(m0 + r) * (size_t)stride + k0 + c] : 0;
            }
            if (nrv_npu_tile4((const int8_t (*)[NRV_NPU_DIM])tile, xt, NULL, part) != NRV_NPU_OK)
                return -1;
            for (int r = 0; r < NRV_NPU_DIM; r++)
                acc[r] += (uint32_t)part[r];
        }
        for (int r = 0; r < NRV_NPU_DIM && m0 + r < M; r++)
            y[m0 + r] = (int32_t)(acc[r] + (uint32_t)(bias ? bias[m0 + r] : 0));
    }
    return 0;
}

static const nrv_sys_hal_t s_builtin_hal = {
    own_probe, own_write_wmem, own_write_xmem, NULL, own_vmm_run_raw, NULL, own_legacy_mv
};

#elif defined(__riscv) && defined(NRV_TARGET_LITEX)

#ifdef VMM_BASE
#define LITEX_MEMWIN ((uint32_t)NRV_SOC_VMM_MEMWIN)
#define LITEX_WMEM   ((volatile uint32_t *)(NRV_VMM_BASE + 1u * LITEX_MEMWIN))
#define LITEX_XMEM   ((volatile uint32_t *)(NRV_VMM_BASE + 2u * LITEX_MEMWIN))
#endif

static int litex_probe(nrv_caps_t *c)
{
#if defined(NRV_HAS_CFU)
    if (cfu_id() == 0x4E524346u) {
        c->has_cfu = 1u;
        c->cfu_wbuf_words = 256u;
        (void)cfu_set_xzp(0);
        (void)cfu_set_acc(0, 0);
    }
#endif
#ifdef VMM_BASE
    if (NRV_VMM_REG(NRV_ID) == 0x4E525632u) {
        uint32_t info = NRV_VMM_REG(NRV_INFO);
        uint32_t feat = NRV_VMM_REG(NRV_FEATURES);
        c->has_vmm = 1u;
        c->vmm_n = (uint8_t)((info >> 24) & 0xFFu);
        c->vmm_wmem_words = (uint16_t)((info >> 12) & 0xFFFu);
        c->vmm_xmem_words = (uint16_t)(info & 0xFFFu);
        c->has_bp = (uint8_t)(((feat >> 24) >= 0x21u) && (feat & 1u));
        c->bp_pd = (uint8_t)((feat >> 16) & 0x3Fu);
#ifdef CSR_NRV_DMA_READER_BASE_ADDR
        c->has_dma = 1u;
#endif
        NRV_VMM_REG(NRV_XZP) = 0u;
        NRV_VMM_REG(NRV_XBASE) = 0u;
        NRV_VMM_REG(NRV_STATUS) = NRV_ST_DONE;
    }
#endif
    return 0;
}

static void litex_write_wmem(uint32_t base, const uint32_t *src, size_t words)
{
#ifdef VMM_BASE
    volatile uint32_t *d = LITEX_WMEM + base;
    for (size_t i = 0; i < words; i++)
        d[i] = src[i];
#else
    (void)base; (void)src; (void)words;
#endif
}

static void litex_write_xmem(uint32_t base, const uint32_t *src, size_t words)
{
#ifdef VMM_BASE
    volatile uint32_t *d = LITEX_XMEM + base;
    for (size_t i = 0; i < words; i++)
        d[i] = src[i];
#else
    (void)base; (void)src; (void)words;
#endif
}

#ifdef CSR_NRV_DMA_READER_BASE_ADDR
static void litex_dma_wmem(uint32_t base, const uint32_t *src, size_t words)
{
#ifdef VMM_BASE
    nrv_dma_writer_enable_write(0);
    nrv_dma_reader_enable_write(0);
    nrv_dma_writer_base_write((uint64_t)(NRV_VMM_BASE + LITEX_MEMWIN + 4u * base));
    nrv_dma_writer_length_write((uint32_t)words * 4u);
    nrv_dma_writer_enable_write(1);
    nrv_dma_reader_base_write((uint64_t)(uintptr_t)src);
    nrv_dma_reader_length_write((uint32_t)words * 4u);
    nrv_dma_reader_enable_write(1);
    while (!nrv_dma_writer_done_read()) { }
    nrv_dma_writer_enable_write(0);
    nrv_dma_reader_enable_write(0);
#else
    (void)base; (void)src; (void)words;
#endif
}
#endif

static int litex_vmm_run_raw(uint32_t wbase, uint32_t xbase, uint32_t kt,
                             uint32_t row_en, int w4, int clear_acc, int zskip,
                             int32_t *acc_out, int n_acc)
{
#ifdef VMM_BASE
    NRV_VMM_REG(NRV_STATUS) = NRV_ST_DONE;
    NRV_VMM_REG(NRV_KT) = kt;
    NRV_VMM_REG(NRV_XBASE) = xbase;
    NRV_VMM_REG(NRV_XZP) = 0u;
    NRV_VMM_REG(NRV_WBASE_A) = wbase;
    NRV_VMM_REG(NRV_ROWEN_A) = row_en;
    NRV_VMM_REG(NRV_NOUT_A) = (uint32_t)n_acc;
    uint32_t ctrl = NRV_CTRL_START | (clear_acc ? NRV_CTRL_CLEAR_ACC : 0u) |
                    (w4 ? NRV_CTRL_MODE_W4 : 0u) | (zskip ? NRV_CTRL_ZSKIP : 0u);
    NRV_VMM_REG(NRV_CTRL) = ctrl;
    while (!(NRV_VMM_REG(NRV_STATUS) & NRV_ST_DONE)) { }
    if (acc_out)
        for (int i = 0; i < n_acc; i++)
            acc_out[i] = (int32_t)NRV_VMM_REG(NRV_ACC(i));
    NRV_VMM_REG(NRV_STATUS) = NRV_ST_DONE;
    return 0;
#else
    (void)wbase; (void)xbase; (void)kt; (void)row_en; (void)w4;
    (void)clear_acc; (void)zskip; (void)acc_out; (void)n_acc;
    return -1;
#endif
}

static void litex_cfu_mv(const void *W, int stride, const int8_t *x, int32_t *acc,
                         int rows, int cols, int wbits, int reuse)
{
#if defined(NRV_HAS_CFU)
    int kt = (cols + 3) >> 2;
    if (wbits == 4) {
        const uint8_t *P = (const uint8_t *)W;
        for (int p = 0; p < (rows + 1) / 2; p++) {
            const uint8_t *row = P + (size_t)p * (size_t)stride;
            (void)cfu_set_acc(0, 0);
            for (int k = 0; k < kt; k++)
                (void)cfu_mac4_w4(pack_s8_4(x, 4 * k, cols), pack_u8_4(row, 4 * k, cols));
            acc[2 * p] = (int32_t)cfu_get_acc0();
            if (2 * p + 1 < rows)
                acc[2 * p + 1] = (int32_t)cfu_get_acc1();
        }
        return;
    }
    const int8_t *S = (const int8_t *)W;
    /* Note: reuse > 1 here is gated strictly by explicit NRV_W_CONST plan_id check in caller. */
    if (reuse > 0 && rows * kt <= 256) {
        if (reuse == 2) {
            int idx = 0;
            for (int r = 0; r < rows; r++) {
                const int8_t *wr = S + (size_t)r * (size_t)stride;
                for (int k = 0; k < kt; k++, idx++)
                    (void)cfu_wbuf_write(idx, pack_s8_4(wr, 4 * k, cols));
            }
        }
        (void)cfu_wbuf_setptr(0);
        for (int r = 0; r < rows; r++) {
            uint32_t sum = cfu_mac4_buf_first(pack_s8_4(x, 0, cols));
            for (int k = 1; k < kt; k++)
                sum = cfu_mac4_buf(pack_s8_4(x, 4 * k, cols));
            acc[r] = (int32_t)sum;
        }
        return;
    }
    for (int r = 0; r < rows; r++) {
        const int8_t *wr = S + (size_t)r * (size_t)stride;
        uint32_t sum = 0u;
        (void)cfu_set_acc(0, 0);
        for (int k = 0; k < kt; k++)
            sum = cfu_mac4(pack_s8_4(x, 4 * k, cols), pack_s8_4(wr, 4 * k, cols));
        acc[r] = (int32_t)sum;
    }
#else
    (void)reuse;
    cpu_matvec(W, stride, x, acc, rows, cols, wbits == 4 ? NRV_PREC_PACKED4 : NRV_PREC_EXACT);
#endif
}

static const nrv_sys_hal_t s_builtin_hal = {
    litex_probe, litex_write_wmem, litex_write_xmem,
#ifdef CSR_NRV_DMA_READER_BASE_ADDR
    litex_dma_wmem,
#else
    NULL,
#endif
    litex_vmm_run_raw, litex_cfu_mv, NULL
};

#else

static int host_probe(nrv_caps_t *c)
{
    (void)c;
    return 0;
}

static const nrv_sys_hal_t s_builtin_hal = {
    host_probe, NULL, NULL, NULL, NULL, NULL, NULL
};

#endif

static const nrv_sys_hal_t *active_hal(void)
{
#if !defined(__riscv) || defined(NRV_SYS_ENABLE_MOCK_HAL)
    if (s_use_custom_hal)
        return &s_custom_hal;
#endif
    return &s_builtin_hal;
}

/* ========================================================================= */
/* Cost model & calibration (fit.py ranking features)                        */
/* ========================================================================= */

static void load_default_cost(nrv_cost_t *c)
{
    /* Calibrated defaults grounded on litex/RESULTS_v2.md & evidence/fit.py (scaled x16). */
    c->cpu_per_mac_x16    = 170u;   /* ~10.6 cyc/MAC scalar RV32IM C loop */
    c->cfu_per_mac_x16    = 34u;    /* ~2.1 cyc/MAC streamed CFU (4 MAC/inst) */
    c->cfu_ragged_x16     = 234u;   /* ~14.6 cyc/MAC unaligned/ragged CFU penalty */
    c->vmm_per_job        = 180u;   /* START + poll + ACC read + loop overhead */
    c->vmm_per_w_word_pio = 18u;
    c->vmm_per_w_word_dma = 6u;
    c->vmm_dma_setup      = 120u;
    c->vmm_per_x_word     = 36u;
    c->fixed_cpu          = 40u;
    c->fixed_cfu          = 160u;
    c->fixed_vmm          = 350u;
}

const nrv_cost_t *nrv_sys_cost(void)
{
    return &s_cost;
}

void nrv_sys_set_cost(const nrv_cost_t *c)
{
    if (c)
        s_cost = *c;
}

const nrv_stats_t *nrv_sys_stats(void)
{
    return &s_stats;
}

void nrv_sys_stats_clear(void)
{
    memset(&s_stats, 0, sizeof(s_stats));
}

const char *nrv_sys_backend_name(nrv_backend_t b)
{
    static const char *const names[] = { "AUTO", "CPU", "TIGHT", "LOOSE" };
    return ((unsigned)b < 4u) ? names[b] : "UNKNOWN";
}

/* ========================================================================= */
/* Lifecycle & calibration                                                   */
/* ========================================================================= */

nrv_status_t nrv_sys_init(const nrv_cfg_t *cfg)
{
    memset(&s_caps, 0, sizeof(s_caps));
    memset(&s_stats, 0, sizeof(s_stats));
    load_default_cost(&s_cost);
    s_wmem_owner_id = 0u;
    s_cfu_owner_id = 0u;
    s_flags = cfg ? cfg->flags : 0u;
    s_cyc_fn = cfg ? cfg->cycle_counter : NULL;
    arena_reset(cfg ? cfg->arena : NULL, cfg ? cfg->arena_bytes : 0u);

    const nrv_sys_hal_t *hal = active_hal();
    if (hal && hal->probe)
        (void)hal->probe(&s_caps);
    if (s_caps.has_vmm && s_caps.vmm_n == 0u)
        s_caps.vmm_n = NRV_VMM_FIXED_N;
    s_inited = 1;

    if (s_flags & NRV_F_CALIBRATE)
        (void)nrv_sys_calibrate();
    return NRV_OK;
}

const nrv_caps_t *nrv_sys_caps(void)
{
    if (!s_inited)
        (void)nrv_sys_init(NULL);
    return &s_caps;
}

#if !defined(__riscv) || defined(NRV_SYS_ENABLE_MOCK_HAL)
void nrv_sys_set_hal(const nrv_sys_hal_t *hal)
{
    if (hal) {
        s_custom_hal = *hal;
        s_use_custom_hal = 1;
    } else {
        memset(&s_custom_hal, 0, sizeof(s_custom_hal));
        s_use_custom_hal = 0;
    }
    (void)nrv_sys_init(NULL);
}
#endif

nrv_status_t nrv_sys_calibrate(void)
{
    if (!s_inited)
        return NRV_E_STATE;
    if (s_flags & NRV_F_CPU_ONLY)
        return NRV_OK;

    static const int8_t pA[16 * 16] = { 1, -2, 3, -4, 5 };
    static const int8_t pX[16] = { 2, 1, -1, 3 };
    int32_t pY[16];

    uint32_t t0 = read_cyc();
    cpu_matvec(pA, 16, pX, pY, 16, 16, NRV_PREC_EXACT);
    uint32_t t_cpu = read_cyc() - t0;
    /* Reject absent, stub, or impossibly coarse counters (<1 cyc/MAC for 256 MACs). */
    if (t_cpu < 256u)
        return NRV_OK;

    uint32_t per_mac_x16 = (t_cpu * 16u) / 256u;
    if (per_mac_x16 >= 16u)
        s_cost.cpu_per_mac_x16 = per_mac_x16;

    const nrv_sys_hal_t *hal = active_hal();
    if (s_caps.has_cfu && hal->cfu_matvec) {
        t0 = read_cyc();
        hal->cfu_matvec(pA, 16, pX, pY, 16, 16, 8, 0);
        uint32_t t_cfu = read_cyc() - t0;
        uint32_t cfu_x16 = (t_cfu * 16u) / 256u;
        if (cfu_x16 >= 4u)
            s_cost.cfu_per_mac_x16 = cfu_x16;

        t0 = read_cyc();
        hal->cfu_matvec(pA, 16, pX, pY, 16, 15, 8, 0);
        uint32_t t_rag = read_cyc() - t0;
        uint32_t rag_x16 = (t_rag * 16u) / 240u;
        if (rag_x16 >= 4u)
            s_cost.cfu_ragged_x16 = rag_x16;
    }

    if (s_caps.has_vmm && hal->vmm_write_wmem && hal->vmm_write_xmem && hal->vmm_run_raw) {
        uint32_t zw[16];
        uint32_t zx[4];
        memset(zw, 0, sizeof(zw));
        memset(zx, 0, sizeof(zx));
        s_wmem_owner_id = 0u;
        t0 = read_cyc();
        hal->vmm_write_wmem(0u, zw, 16u);
        uint32_t tw = read_cyc() - t0;
        t0 = read_cyc();
        hal->vmm_write_xmem(0u, zx, 4u);
        uint32_t tx = read_cyc() - t0;
        t0 = read_cyc();
        (void)hal->vmm_run_raw(0u, 0u, 4u, 0xFu, 0, 1, 0, pY, 4);
        uint32_t tj = read_cyc() - t0;
        if (tw > 0u) s_cost.vmm_per_w_word_pio = (tw + 8u) / 16u;
        if (tx > 0u) s_cost.vmm_per_x_word     = (tx + 2u) / 4u;
        if (tj > 28u) s_cost.vmm_per_job       = tj - 28u;
    }
    return NRV_OK;
}

/* ========================================================================= */
/* Bit-exact packing primitives                                              */
/* ========================================================================= */

static int scan_bp_range_ok(const int8_t *A, int32_t M, int32_t K, int32_t lda)
{
    for (int32_t m = 0; m < M; m++) {
        const int8_t *row = A + (size_t)m * (size_t)lda;
        for (int32_t k = 0; k < K; k++) {
            int v = row[k];
            if (v < -119 || v > 119)
                return 0;
        }
    }
    return 1;
}

static inline uint8_t split_bp_pair(int w0, int w1, int hi_plane)
{
    int h0 = (w0 + 8) >> 4, h1 = (w1 + 8) >> 4;
    if (hi_plane)
        return (uint8_t)(((uint32_t)(h1 & 0xF) << 4) | (uint32_t)(h0 & 0xF));
    int l0 = w0 - 16 * h0, l1 = w1 - 16 * h1;
    return (uint8_t)(((uint32_t)(l1 & 0xF) << 4) | (uint32_t)(l0 & 0xF));
}

static void pack_vmm_block(const void *A, int32_t lda, int32_t M, int32_t r0,
                           int32_t k0, int32_t k1, int n_arr,
                           int is_p4, int is_bp_split, int hi_plane, uint32_t *dst)
{
    int32_t kt = (k1 - k0 + 3) / 4;
    for (int32_t kt_i = 0; kt_i < kt; kt_i++) {
        for (int r = 0; r < n_arr; r++) {
            uint32_t word = 0u;
            if (is_bp_split) {
                const int8_t *S = (const int8_t *)A;
                int32_t c0 = r0 * 2 + 2 * r;
                int32_t c1 = c0 + 1;
                for (int j = 0; j < 4; j++) {
                    int32_t c = k0 + 4 * kt_i + j;
                    if (c < k1) {
                        int w0 = (c0 < M) ? S[(size_t)c0 * (size_t)lda + c] : 0;
                        int w1 = (c1 < M) ? S[(size_t)c1 * (size_t)lda + c] : 0;
                        word |= (uint32_t)split_bp_pair(w0, w1, hi_plane) << (8 * j);
                    }
                }
            } else if (is_p4) {
                const uint8_t *P = (const uint8_t *)A;
                int32_t mrows = (M + 1) / 2;
                int32_t mr = r0 + r;
                if (mr < mrows)
                    word = pack_u8_4(P + (size_t)mr * (size_t)lda, k0 + 4 * kt_i, k1);
            } else {
                const int8_t *S = (const int8_t *)A;
                int32_t mr = r0 + r;
                if (mr < M)
                    word = pack_s8_4(S + (size_t)mr * (size_t)lda, k0 + 4 * kt_i, k1);
            }
            dst[kt_i * n_arr + r] = word;
        }
    }
}

static void write_w_block_to_vmm(const nrv_sys_hal_t *hal, const void *A, int32_t lda, int32_t M,
                                 int32_t r0, int32_t k0, int32_t k1, int n_arr,
                                 int is_p4, int is_bp_split, int hi_plane, uint32_t wbase)
{
    uint32_t buf[64];
    int32_t kt = (k1 - k0 + 3) / 4;
    int32_t max_kt = (int32_t)(sizeof(buf) / sizeof(buf[0])) / n_arr;
    int32_t off = 0;
    while (off < kt) {
        int32_t chunk_kt = kt - off;
        if (chunk_kt > max_kt)
            chunk_kt = max_kt;
        int32_t ck0 = k0 + 4 * off;
        int32_t ck1 = ck0 + 4 * chunk_kt;
        if (ck1 > k1)
            ck1 = k1;
        pack_vmm_block(A, lda, M, r0, ck0, ck1, n_arr, is_p4, is_bp_split, hi_plane, buf);
        hal->vmm_write_wmem(wbase + (uint32_t)(off * n_arr), buf, (size_t)(chunk_kt * n_arr));
        off += chunk_kt;
    }
}

static void write_x_slice_to_vmm(const nrv_sys_hal_t *hal, const int8_t *x, int32_t k0, int32_t k1,
                                 uint32_t xbase)
{
    uint32_t buf[64];
    int32_t kt = (k1 - k0 + 3) / 4;
    int32_t pos = 0;
    uint32_t dst = xbase;
    for (int32_t i = 0; i < kt; i++) {
        buf[pos++] = pack_s8_4(x, k0 + 4 * i, k1);
        if (pos == 64 || i + 1 == kt) {
            hal->vmm_write_xmem(dst, buf, (size_t)pos);
            dst += (uint32_t)pos;
            pos = 0;
        }
    }
}

/* ========================================================================= */
/* Planner: tiling geometry, traffic selector, cost prediction               */
/* ========================================================================= */

static uint32_t sat_u32(uint64_t v) { return v > 0xFFFFFFFFULL ? 0xFFFFFFFFu : (uint32_t)v; }

typedef struct {
    uint16_t m_blocks, k_slabs, slab_words, cb, bpr;
    uint32_t w_words_first, w_words_next, x_words, acc_reads, jobs;
    uint32_t cyc_first, cyc_next;
    uint8_t  w_stat, use_incore;
} loose_model_t;

static void model_loose(int32_t M, int32_t K, int32_t N_vec, int is_const, int use_w4,
                        loose_model_t *m)
{
    memset(m, 0, sizeof(*m));
    int n_arr = s_caps.vmm_n ? (int)s_caps.vmm_n : NRV_VMM_FIXED_N;
    int xcap  = (int)s_caps.vmm_xmem_words;
    int wcap  = (int)s_caps.vmm_wmem_words;
    int mrows = use_w4 ? ((M + 1) / 2) : M;
    int nb    = (mrows + n_arr - 1) / n_arr;
    int kt    = (K + 3) / 4;
    int ks_max = wcap / n_arr;
    if (xcap < ks_max) ks_max = xcap;
    if (ks_max < 1)    ks_max = 1;

    int S = (kt + ks_max - 1) / ks_max;
    int ks_peak = (kt + S - 1) / S;
    int cb = xcap / ks_peak;
    if (cb > N_vec) cb = N_vec;
    if (cb < 1)     cb = 1;
    int bpr = wcap / (n_arr * ks_peak);
    if (bpr < 1) bpr = 1;

    uint64_t jobs_tot   = (uint64_t)S * (uint64_t)nb * (uint64_t)N_vec;
    uint64_t array_cyc  = (uint64_t)kt * (uint64_t)nb * (uint64_t)N_vec * (uint64_t)(n_arr + 3);

    /* Strategy 1: W-stationary host-acc */
    uint64_t n_w_batches = (uint64_t)((nb + bpr - 1) / bpr);
    uint64_t w_w = (uint64_t)nb * (uint64_t)kt * (uint64_t)n_arr;
    uint64_t x_w = n_w_batches * (uint64_t)kt * (uint64_t)N_vec;

    /* Strategy 2: X-stationary host-acc */
    uint64_t n_x_chunks = (uint64_t)((N_vec + cb - 1) / cb);
    uint64_t x_x = (uint64_t)kt * (uint64_t)N_vec;
    uint64_t w_x = n_x_chunks * (uint64_t)nb * (uint64_t)kt * (uint64_t)n_arr;

    uint64_t w_cost = (s_caps.has_dma && is_const) ? s_cost.vmm_per_w_word_dma : s_cost.vmm_per_w_word_pio;
    uint64_t c_w = w_w * w_cost + x_w * s_cost.vmm_per_x_word;
    uint64_t c_x = w_x * w_cost + x_x * s_cost.vmm_per_x_word;

    int pick_w = (c_w <= c_x) ? 1 : 0;
    uint64_t w_first = pick_w ? w_w : w_x;
    uint64_t x_used  = pick_w ? x_w : x_x;
    uint64_t w_next  = (is_const && S == 1 && bpr >= nb) ? 0ULL : w_first;
    uint64_t acc_r   = jobs_tot * (uint64_t)n_arr;

    /* In-core CLEAR_ACC=0 is strictly better only when S > 1, N_vec == 1, nb == 1 (non-W4). */
    int use_ic = (!use_w4 && S > 1 && N_vec == 1 && nb == 1) ? 1 : 0;
    if (use_ic) {
        acc_r = (uint64_t)n_arr;
        pick_w = 1;
        w_first = w_w;
        w_next = w_w;
        x_used = x_x;
    }

    uint64_t dma_fix = (s_caps.has_dma && is_const && w_first > 0u) ? (uint64_t)s_cost.vmm_dma_setup : 0ULL;
    uint64_t base_cyc = (uint64_t)s_cost.fixed_vmm + jobs_tot * s_cost.vmm_per_job +
                        array_cyc + x_used * s_cost.vmm_per_x_word;

    m->m_blocks      = (uint16_t)nb;
    m->k_slabs       = (uint16_t)S;
    m->slab_words    = (uint16_t)ks_peak;
    m->cb            = (uint16_t)cb;
    m->bpr           = (uint16_t)bpr;
    m->w_words_first = sat_u32(w_first);
    m->w_words_next  = sat_u32(w_next);
    m->x_words       = sat_u32(x_used);
    m->acc_reads     = sat_u32(acc_r);
    m->jobs          = sat_u32(jobs_tot);
    m->cyc_first     = sat_u32(base_cyc + dma_fix + w_first * w_cost);
    m->cyc_next      = sat_u32(base_cyc + (w_next > 0u ? (dma_fix + w_next * w_cost) : 0ULL));
    m->w_stat        = (uint8_t)pick_w;
    m->use_incore    = (uint8_t)use_ic;
}

static uint32_t model_cpu_cycles(int32_t M, int32_t K, int32_t N_vec)
{
    uint64_t macs = (uint64_t)M * (uint64_t)K * (uint64_t)N_vec;
    return sat_u32((uint64_t)s_cost.fixed_cpu + (macs * s_cost.cpu_per_mac_x16) / 16ULL);
}

static uint32_t model_tight_cycles(int32_t M, int32_t K, int32_t N_vec, int is_const)
{
    int ragged = ((K & 3) != 0) ? 1 : 0;
    uint64_t macs = (uint64_t)M * (uint64_t)K * (uint64_t)N_vec;
    uint64_t kt = (uint64_t)((K + 3) / 4);
    if (ragged && (!is_const || (uint64_t)M * kt > s_caps.cfu_wbuf_words))
        return sat_u32((uint64_t)s_cost.fixed_cfu + (macs * s_cost.cfu_ragged_x16) / 16ULL);
    return sat_u32((uint64_t)s_cost.fixed_cfu + (macs * s_cost.cfu_per_mac_x16) / 16ULL);
}

nrv_status_t nrv_gemm_plan(nrv_plan_t *plan, const nrv_gemm_desc_t *desc)
{
    if (!s_inited)
        return NRV_E_STATE;
    if (!plan || !desc || !desc->A || desc->M <= 0 || desc->K <= 0 || desc->lda < desc->K)
        return NRV_E_ARG;

    memset(plan, 0, sizeof(*plan));
    nrv_plan_impl_t *p = (nrv_plan_impl_t *)(void *)plan;

    int32_t N_vec = desc->n_hint > 0 ? desc->n_hint : 1;
    int cpu_only  = (s_flags & NRV_F_CPU_ONLY) ? 1 : 0;
    int is_const  = (desc->wflags & NRV_W_CONST) ? 1 : 0;
    int is_p4     = (desc->prec == NRV_PREC_PACKED4) ? 1 : 0;

    /* Precision verification (G6): never silently drop precision. */
    int bp_exact = 0;
    if (desc->prec == NRV_PREC_ALLOW_BP || desc->prec == NRV_PREC_REQUIRE_BP) {
        int hw_bp = (!cpu_only) && ((s_caps.has_vmm && s_caps.has_bp) || s_caps.has_cfu);
        int rng_ok = hw_bp ? scan_bp_range_ok((const int8_t *)desc->A, desc->M, desc->K, desc->lda) : 0;
        if (hw_bp && rng_ok) {
            bp_exact = 1;
        } else if (desc->prec == NRV_PREC_REQUIRE_BP) {
            return NRV_E_UNSUPPORTED;
        }
    }

    int use_w4 = is_p4 || bp_exact;
    loose_model_t lm;
    memset(&lm, 0, sizeof(lm));
    if (s_caps.has_vmm && !cpu_only) {
        model_loose(desc->M, desc->K, N_vec, is_const, use_w4, &lm);
        if (bp_exact) {
            /* Exact BP splits W into hi + lo W4 planes: doubles W words and jobs. */
            lm.w_words_first *= 2u;
            lm.w_words_next *= 2u;
            lm.jobs *= 2u;
            lm.cyc_first = sat_u32((uint64_t)lm.cyc_first * 2u - s_cost.fixed_vmm);
            lm.cyc_next  = sat_u32((uint64_t)lm.cyc_next * 2u - s_cost.fixed_vmm);
            lm.use_incore = 0u;
        }
    }

    uint32_t c_cpu   = model_cpu_cycles(desc->M, desc->K, N_vec);
    uint32_t c_tight = (s_caps.has_cfu && !cpu_only) ? model_tight_cycles(desc->M, desc->K, N_vec, is_const) : 0xFFFFFFFFu;
    uint32_t c_loose = (s_caps.has_vmm && !cpu_only) ? lm.cyc_first : 0xFFFFFFFFu;

    nrv_backend_t picked = NRV_BE_CPU;
    if (desc->force != NRV_BE_AUTO) {
        if (desc->force == NRV_BE_CPU) {
            picked = NRV_BE_CPU;
        } else if (desc->force == NRV_BE_TIGHT) {
            if (!s_caps.has_cfu || cpu_only)
                return NRV_E_UNSUPPORTED;
            picked = NRV_BE_TIGHT;
        } else if (desc->force == NRV_BE_LOOSE) {
            if (!s_caps.has_vmm || cpu_only)
                return NRV_E_UNSUPPORTED;
            picked = NRV_BE_LOOSE;
        } else {
            return NRV_E_ARG;
        }
    } else if (!cpu_only) {
        /* Rank by predicted cycles; apply tiny-shape margin in favor of conservative CPU. */
        uint32_t best = c_cpu;
        picked = NRV_BE_CPU;
        uint64_t macs = (uint64_t)desc->M * (uint64_t)desc->K;
        if (c_tight < best && macs >= 24ULL) {
            best = c_tight;
            picked = NRV_BE_TIGHT;
        }
        /* Fixed RESULTS_v2 insight: reused PACKED4 prefers LOOSE over bufferless CFU W4. */
        if (is_p4 && s_caps.has_vmm && N_vec > 1 && lm.k_slabs == 1 && lm.bpr >= lm.m_blocks) {
            if (c_loose < c_cpu)
                picked = NRV_BE_LOOSE;
        } else if (c_loose < best && (macs >= 48ULL || (N_vec >= 4 && macs >= 32ULL))) {
            best = c_loose;
            picked = NRV_BE_LOOSE;
        }
    }

    p->magic          = NRV_PLAN_MAGIC;
    p->plan_id        = s_next_plan_id++;
    p->A              = desc->A;
    p->M              = desc->M;
    p->K              = desc->K;
    p->lda            = desc->lda;
    p->n_hint         = N_vec;
    p->wflags         = desc->wflags;
    p->prec           = desc->prec;
    p->backend        = picked;
    p->bp_exact       = (uint8_t)bp_exact;

    if (picked == NRV_BE_LOOSE) {
        p->m_blocks       = lm.m_blocks;
        p->k_slabs        = lm.k_slabs;
        p->slab_words     = lm.slab_words;
        p->cols_per_chunk = lm.cb;
        p->bpr            = lm.bpr;
        p->loop_w_stat    = lm.w_stat;
        p->use_incore     = lm.use_incore;
        p->pred_first     = lm.cyc_first;
        p->pred_next      = lm.cyc_next;
        p->pred_w_words   = lm.w_words_first;
        p->pred_x_words   = lm.x_words;
        p->pred_jobs      = lm.jobs;
        p->pred_acc_reads = lm.acc_reads;

        /* NRV_W_CONST: allocate and pack tile layout once in caller arena (zero G5 aliasing). */
        if (is_const) {
            int n_arr = s_caps.vmm_n ? (int)s_caps.vmm_n : NRV_VMM_FIXED_N;
            int kt = (desc->K + 3) / 4;
            size_t plane_words = (size_t)lm.m_blocks * (size_t)kt * (size_t)n_arr;
            size_t need_bytes = (bp_exact ? 2u : 1u) * plane_words * sizeof(uint32_t);
            size_t a_off = 0u, a_sz = 0u;
            uint32_t *mem = (uint32_t *)arena_alloc(need_bytes, &a_off, &a_sz);
            if (!mem) {
                memset(plan, 0, sizeof(*plan));
                return NRV_E_NOMEM;
            }
            p->arena_off   = a_off;
            p->arena_bytes = a_sz;
            p->packed_w    = mem;
            for (int32_t b = 0; b < (int32_t)lm.m_blocks; b++) {
                pack_vmm_block(desc->A, desc->lda, desc->M, b * n_arr, 0, desc->K,
                               n_arr, is_p4, bp_exact, 1, mem + (size_t)b * (size_t)(kt * n_arr));
            }
            if (bp_exact) {
                p->packed_lo = mem + plane_words;
                for (int32_t b = 0; b < (int32_t)lm.m_blocks; b++) {
                    pack_vmm_block(desc->A, desc->lda, desc->M, b * n_arr, 0, desc->K,
                                   n_arr, 0, 1, 0, p->packed_lo + (size_t)b * (size_t)(kt * n_arr));
                }
            }
        }
    } else {
        int n_arr = 4;
        p->m_blocks       = (uint16_t)((desc->M + n_arr - 1) / n_arr);
        p->k_slabs        = 1u;
        p->slab_words     = (uint16_t)((desc->K + 3) / 4);
        p->cols_per_chunk = 1u;
        p->bpr            = 1u;
        p->loop_w_stat    = 1u;
        p->pred_first     = (picked == NRV_BE_TIGHT) ? c_tight : c_cpu;
        p->pred_next      = p->pred_first;
    }

    return NRV_OK;
}

nrv_status_t nrv_plan_info(const nrv_plan_t *plan, nrv_plan_info_t *out)
{
    if (!plan || !out)
        return NRV_E_ARG;
    const nrv_plan_impl_t *p = (const nrv_plan_impl_t *)(const void *)plan;
    if (p->magic != NRV_PLAN_MAGIC)
        return NRV_E_STATE;
    out->backend           = p->backend;
    out->m_blocks          = p->m_blocks;
    out->k_slabs           = p->k_slabs;
    out->slab_words        = p->slab_words;
    out->cols_per_chunk    = p->cols_per_chunk;
    out->arena_bytes       = (uint32_t)p->arena_bytes;
    out->pred_cycles_first = p->pred_first;
    out->pred_cycles_next  = p->pred_next;
    out->loop_order_w_stat = p->loop_w_stat;
    out->bp_exact          = p->bp_exact;
    return NRV_OK;
}

void nrv_plan_release(nrv_plan_t *plan)
{
    if (!plan)
        return;
    nrv_plan_impl_t *p = (nrv_plan_impl_t *)(void *)plan;
    if (p->magic != NRV_PLAN_MAGIC)
        return;
    if (s_wmem_owner_id == p->plan_id)
        s_wmem_owner_id = 0u;
    if (s_cfu_owner_id == p->plan_id)
        s_cfu_owner_id = 0u;
    arena_free(p->arena_off, p->arena_bytes);
    memset(plan, 0, sizeof(*plan));
}

/* ========================================================================= */
/* Plan execution across VMM (tiling_model.py), CFU, and CPU                 */
/* ========================================================================= */

static void upload_slab_w_to_vmm(const nrv_sys_hal_t *hal, const nrv_plan_impl_t *p,
                                 const uint32_t *plane_pre, int32_t b, int32_t s,
                                 int32_t k0, int32_t k1, int hi_plane, uint32_t wbase)
{
    int n_arr = s_caps.vmm_n ? (int)s_caps.vmm_n : NRV_VMM_FIXED_N;
    int is_p4 = (p->prec == NRV_PREC_PACKED4) ? 1 : 0;
    int32_t kt_total = (p->K + 3) / 4;
    int32_t kt_slab  = (k1 - k0 + 3) / 4;
    (void)s;

    if (plane_pre && p->k_slabs == 1u) {
        size_t blk_off = (size_t)b * (size_t)(kt_total * n_arr);
        size_t words   = (size_t)(kt_slab * n_arr);
        if (s_caps.has_dma && hal->vmm_dma_wmem)
            hal->vmm_dma_wmem(wbase, plane_pre + blk_off, words);
        else
            hal->vmm_write_wmem(wbase, plane_pre + blk_off, words);
        s_stats.w_words += (uint32_t)words;
        return;
    }

    write_w_block_to_vmm(hal, p->A, p->lda, p->M, b * n_arr, k0, k1, n_arr,
                         is_p4, p->bp_exact, hi_plane, wbase);
    s_stats.w_words += (uint32_t)(kt_slab * n_arr);
}

static int run_loose_plane(const nrv_sys_hal_t *hal, const nrv_plan_impl_t *p,
                           const uint32_t *plane_pre, int hi_plane, int accum_scale_shl4,
                           int init_zero, const int8_t *X, int32_t ldx, int32_t N_vec,
                           int32_t *Y, int32_t ldy)
{
    int n_arr  = s_caps.vmm_n ? (int)s_caps.vmm_n : NRV_VMM_FIXED_N;
    int use_w4 = (p->prec == NRV_PREC_PACKED4 || p->bp_exact) ? 1 : 0;
    int opt    = use_w4 ? (2 * n_arr) : n_arr;
    int32_t nb = (int32_t)p->m_blocks;
    int32_t S  = (int32_t)p->k_slabs;
    int32_t kt_total = (p->K + 3) / 4;
    int32_t base_k = kt_total / S;
    int32_t rem_k  = kt_total % S;
    int32_t part[32];

    if (init_zero) {
        for (int32_t c = 0; c < N_vec; c++)
            memset(Y + (size_t)c * (size_t)ldy, 0, (size_t)p->M * sizeof(int32_t));
    }

    /* Fast resident path: single K-slab fits entire WMEM and NRV_W_CONST already loaded this plan. */
    if (!p->bp_exact && S == 1 && (uint32_t)p->bpr >= (uint32_t)nb && (p->wflags & NRV_W_CONST) &&
        s_wmem_owner_id == p->plan_id && p->packed_w) {
        int32_t cb = (int32_t)s_caps.vmm_xmem_words / (int32_t)(p->slab_words ? p->slab_words : 1u);
        if (cb > N_vec) cb = N_vec;
        if (cb < 1)     cb = 1;
        for (int32_t c0 = 0; c0 < N_vec; c0 += cb) {
            int32_t cc = N_vec - c0;
            if (cc > cb) cc = cb;
            for (int32_t j = 0; j < cc; j++) {
                write_x_slice_to_vmm(hal, X + (size_t)(c0 + j) * (size_t)ldx, 0, p->K,
                                     (uint32_t)(j * kt_total));
                s_stats.x_words += (uint32_t)kt_total;
            }
            for (int32_t b = 0; b < nb; b++) {
                int32_t mrows = use_w4 ? ((p->M + 1) / 2) : p->M;
                int32_t rin = mrows - b * n_arr;
                if (rin > n_arr) rin = n_arr;
                uint32_t rowen = (1u << rin) - 1u;
                int32_t o0 = b * opt;
                int32_t nout = p->M - o0;
                if (nout > opt) nout = opt;
                for (int32_t j = 0; j < cc; j++) {
                    if (hal->vmm_run_raw((uint32_t)(b * kt_total * n_arr), (uint32_t)(j * kt_total),
                                         (uint32_t)kt_total, rowen, use_w4, 1, 1, part, nout))
                        return -1;
                    s_stats.jobs++;
                    s_stats.acc_reads += (uint32_t)nout;
                    for (int32_t r = 0; r < nout; r++)
                        Y[(size_t)(c0 + j) * (size_t)ldy + o0 + r] =
                            accum_scale_shl4 ? wrap_shl4_add32(part[r], 0) : part[r];
                }
            }
        }
        return 0;
    }

    /* Notice in-core CLEAR_ACC=0 strictly applies when S > 1, N_vec == 1, nb == 1 (non-W4). */
    if (p->use_incore && N_vec == 1 && nb == 1 && !use_w4) {
        s_wmem_owner_id = 0u;
        int32_t rin = p->M;
        uint32_t rowen = (1u << rin) - 1u;
        int32_t k0 = 0;
        for (int32_t s = 0; s < S; s++) {
            int32_t ksw = base_k + (s < rem_k ? 1 : 0);
            int32_t k1  = k0 + 4 * ksw;
            if (k1 > p->K) k1 = p->K;
            upload_slab_w_to_vmm(hal, p, plane_pre, 0, s, k0, k1, hi_plane, 0u);
            write_x_slice_to_vmm(hal, X, k0, k1, 0u);
            s_stats.x_words += (uint32_t)ksw;
            int is_first = (s == 0);
            int is_last  = (s + 1 == S);
            if (hal->vmm_run_raw(0u, 0u, (uint32_t)ksw, rowen, 0, is_first, 1,
                                 is_last ? part : NULL, rin))
                return -1;
            s_stats.jobs++;
            k0 = k1;
        }
        s_stats.acc_reads += (uint32_t)rin;
        for (int32_t r = 0; r < rin; r++)
            Y[r] = part[r];
        return 0;
    }

    /* Standard host mod-2^32 accumulation over equalized slabs S, cb X columns, bpr W batches. */
    s_wmem_owner_id = 0u;
    int32_t cb  = (int32_t)s_caps.vmm_xmem_words / (int32_t)(p->slab_words ? p->slab_words : 1u);
    int32_t bpr = (int32_t)p->bpr;
    if (cb > N_vec) cb = N_vec;
    if (cb < 1)     cb = 1;
    if (bpr < 1)    bpr = 1;

    int32_t k0 = 0;
    for (int32_t s = 0; s < S; s++) {
        int32_t ksw = base_k + (s < rem_k ? 1 : 0);
        int32_t k1  = k0 + 4 * ksw;
        if (k1 > p->K) k1 = p->K;

        if (p->loop_w_stat) {
            for (int32_t b0 = 0; b0 < nb; b0 += bpr) {
                int32_t bn = nb - b0;
                if (bn > bpr) bn = bpr;
                for (int32_t i = 0; i < bn; i++)
                    upload_slab_w_to_vmm(hal, p, plane_pre, b0 + i, s, k0, k1, hi_plane,
                                         (uint32_t)(i * n_arr * ksw));
                for (int32_t c0 = 0; c0 < N_vec; c0 += cb) {
                    int32_t cc = N_vec - c0;
                    if (cc > cb) cc = cb;
                    for (int32_t j = 0; j < cc; j++) {
                        write_x_slice_to_vmm(hal, X + (size_t)(c0 + j) * (size_t)ldx, k0, k1,
                                             (uint32_t)(j * ksw));
                        s_stats.x_words += (uint32_t)ksw;
                    }
                    for (int32_t i = 0; i < bn; i++) {
                        int32_t b = b0 + i;
                        int32_t mrows = use_w4 ? ((p->M + 1) / 2) : p->M;
                        int32_t rin = mrows - b * n_arr;
                        if (rin > n_arr) rin = n_arr;
                        uint32_t rowen = (1u << rin) - 1u;
                        int32_t o0 = b * opt;
                        int32_t nout = p->M - o0;
                        if (nout > opt) nout = opt;
                        for (int32_t j = 0; j < cc; j++) {
                            if (hal->vmm_run_raw((uint32_t)(i * n_arr * ksw), (uint32_t)(j * ksw),
                                                 (uint32_t)ksw, rowen, use_w4, 1, 1, part, nout))
                                return -1;
                            s_stats.jobs++;
                            s_stats.acc_reads += (uint32_t)nout;
                            for (int32_t r = 0; r < nout; r++) {
                                int32_t *dst = &Y[(size_t)(c0 + j) * (size_t)ldy + o0 + r];
                                *dst = accum_scale_shl4 ? wrap_add32(*dst, (int32_t)((uint32_t)part[r] << 4))
                                                        : wrap_add32(*dst, part[r]);
                            }
                        }
                    }
                }
            }
        } else {
            for (int32_t c0 = 0; c0 < N_vec; c0 += cb) {
                int32_t cc = N_vec - c0;
                if (cc > cb) cc = cb;
                for (int32_t j = 0; j < cc; j++) {
                    write_x_slice_to_vmm(hal, X + (size_t)(c0 + j) * (size_t)ldx, k0, k1,
                                         (uint32_t)(j * ksw));
                    s_stats.x_words += (uint32_t)ksw;
                }
                for (int32_t b0 = 0; b0 < nb; b0 += bpr) {
                    int32_t bn = nb - b0;
                    if (bn > bpr) bn = bpr;
                    for (int32_t i = 0; i < bn; i++)
                        upload_slab_w_to_vmm(hal, p, plane_pre, b0 + i, s, k0, k1, hi_plane,
                                             (uint32_t)(i * n_arr * ksw));
                    for (int32_t i = 0; i < bn; i++) {
                        int32_t b = b0 + i;
                        int32_t mrows = use_w4 ? ((p->M + 1) / 2) : p->M;
                        int32_t rin = mrows - b * n_arr;
                        if (rin > n_arr) rin = n_arr;
                        uint32_t rowen = (1u << rin) - 1u;
                        int32_t o0 = b * opt;
                        int32_t nout = p->M - o0;
                        if (nout > opt) nout = opt;
                        for (int32_t j = 0; j < cc; j++) {
                            if (hal->vmm_run_raw((uint32_t)(i * n_arr * ksw), (uint32_t)(j * ksw),
                                                 (uint32_t)ksw, rowen, use_w4, 1, 1, part, nout))
                                return -1;
                            s_stats.jobs++;
                            s_stats.acc_reads += (uint32_t)nout;
                            for (int32_t r = 0; r < nout; r++) {
                                int32_t *dst = &Y[(size_t)(c0 + j) * (size_t)ldy + o0 + r];
                                *dst = accum_scale_shl4 ? wrap_add32(*dst, (int32_t)((uint32_t)part[r] << 4))
                                                        : wrap_add32(*dst, part[r]);
                            }
                        }
                    }
                }
            }
        }
        k0 = k1;
    }

    if (!p->bp_exact && S == 1 && (uint32_t)bpr >= (uint32_t)nb && (p->wflags & NRV_W_CONST) && p->packed_w)
        s_wmem_owner_id = p->plan_id;
    return 0;
}

nrv_status_t nrv_gemm_run(const nrv_plan_t *plan, const int8_t *X, int32_t ldx,
                          int32_t N_vec, int32_t *Y, int32_t ldy)
{
    if (!s_inited || !plan)
        return NRV_E_STATE;
    const nrv_plan_impl_t *p = (const nrv_plan_impl_t *)(const void *)plan;
    if (p->magic != NRV_PLAN_MAGIC)
        return NRV_E_STATE;
    if (!X || !Y || N_vec <= 0 || ldx < p->K || ldy < p->M)
        return NRV_E_ARG;

    const nrv_sys_hal_t *hal = active_hal();
    nrv_backend_t actual = p->backend;
    int is_resident = (p->wflags & NRV_W_CONST) &&
                      ((actual == NRV_BE_LOOSE && s_wmem_owner_id == p->plan_id) ||
                       (actual == NRV_BE_TIGHT && s_cfu_owner_id == p->plan_id));
    uint32_t t0 = read_cyc();
    int hw_err = 0;

    if (actual == NRV_BE_LOOSE && hal->vmm_run_raw && hal->vmm_write_wmem && hal->vmm_write_xmem) {
        if (p->bp_exact) {
            if (run_loose_plane(hal, p, p->packed_w, 1, 1, 1, X, ldx, N_vec, Y, ldy) ||
                run_loose_plane(hal, p, p->packed_lo, 0, 0, 0, X, ldx, N_vec, Y, ldy))
                hw_err = 1;
        } else {
            if (run_loose_plane(hal, p, p->packed_w, 0, 0, 1, X, ldx, N_vec, Y, ldy))
                hw_err = 1;
        }
        if (hw_err) {
            s_wmem_owner_id = 0u;
            actual = NRV_BE_CPU;
            s_stats.cpu_fallbacks++;
        }
    } else if (actual == NRV_BE_TIGHT && hal->cfu_matvec) {
        int reuse = 0;
        if ((p->wflags & NRV_W_CONST) && !p->bp_exact && p->prec != NRV_PREC_PACKED4 &&
            p->M * ((p->K + 3) / 4) <= (int32_t)s_caps.cfu_wbuf_words) {
            reuse = (s_cfu_owner_id == p->plan_id) ? 1 : 2;
            s_cfu_owner_id = p->plan_id;
        }
        if (p->bp_exact) {
            /* Compute exact INT8 mod-2^32 via W8A8 CFU (equivalent bit-exact result). */
            for (int32_t c = 0; c < N_vec; c++)
                hal->cfu_matvec(p->A, p->lda, X + (size_t)c * (size_t)ldx,
                                Y + (size_t)c * (size_t)ldy, p->M, p->K, 8, 0);
        } else {
            int wb = (p->prec == NRV_PREC_PACKED4) ? 4 : 8;
            for (int32_t c = 0; c < N_vec; c++) {
                hal->cfu_matvec(p->A, p->lda, X + (size_t)c * (size_t)ldx,
                                Y + (size_t)c * (size_t)ldy, p->M, p->K, wb, reuse);
                if (reuse == 2) reuse = 1;
            }
        }
    } else {
        actual = NRV_BE_CPU;
    }

    if (actual == NRV_BE_CPU) {
        for (int32_t c = 0; c < N_vec; c++)
            cpu_matvec(p->A, p->lda, X + (size_t)c * (size_t)ldx,
                       Y + (size_t)c * (size_t)ldy, p->M, p->K,
                       (p->prec == NRV_PREC_PACKED4) ? NRV_PREC_PACKED4 : NRV_PREC_EXACT);
    }

    uint32_t dt = (s_flags & NRV_F_TRACE) ? (read_cyc() - t0) : 0u;
    s_stats.runs[actual]++;
    s_stats.cycles[actual] += dt;
    s_stats.pred_cycles[actual] += is_resident ? p->pred_next : p->pred_first;
    return hw_err ? NRV_E_HW : NRV_OK;
}

/* ========================================================================= */
/* One-shot convenience API                                                  */
/* ========================================================================= */

nrv_status_t nrv_gemv_i8(const int8_t *A, int32_t M, int32_t K, int32_t lda,
                         const int8_t *x, int32_t *y)
{
    if (!s_inited)
        return NRV_E_STATE;
    nrv_plan_t plan;
    nrv_gemm_desc_t d = { A, M, K, lda, 1, NRV_W_MUTABLE, NRV_PREC_EXACT, NRV_BE_AUTO };
    nrv_status_t st = nrv_gemm_plan(&plan, &d);
    if (st != NRV_OK)
        return st;
    st = nrv_gemm_run(&plan, x, K, 1, y, M);
    nrv_plan_release(&plan);
    return st;
}

static void cpu_gemm_strided(const int8_t *A, const int8_t *B, int32_t *C,
                             int32_t M, int32_t N, int32_t K,
                             int32_t lda, int32_t ldb, int32_t ldc)
{
    for (int32_t m = 0; m < M; m++) {
        const int8_t *ar = A + (size_t)m * (size_t)lda;
        int32_t *cr = C + (size_t)m * (size_t)ldc;
        for (int32_t n = 0; n < N; n++) {
            uint32_t acc = 0u;
            for (int32_t k = 0; k < K; k++)
                acc += (uint32_t)((int32_t)ar[k] * (int32_t)B[(size_t)k * (size_t)ldb + n]);
            cr[n] = (int32_t)acc;
        }
    }
    s_stats.runs[NRV_BE_CPU]++;
    s_stats.cpu_fallbacks++;
}

nrv_status_t nrv_gemm_i8(const int8_t *A, const int8_t *B, int32_t *C,
                         int32_t M, int32_t N, int32_t K,
                         int32_t lda, int32_t ldb, int32_t ldc)
{
    if (!s_inited)
        return NRV_E_STATE;
    if (!A || !B || !C || M <= 0 || N <= 0 || K <= 0 || lda < K || ldb < N || ldc < N)
        return NRV_E_ARG;

    nrv_plan_t plan;
    nrv_gemm_desc_t d = { A, M, K, lda, N, NRV_W_CONST, NRV_PREC_EXACT, NRV_BE_AUTO };
    nrv_status_t st = nrv_gemm_plan(&plan, &d);
    if (st == NRV_E_NOMEM) {
        d.wflags = NRV_W_MUTABLE;
        st = nrv_gemm_plan(&plan, &d);
    }
    if (st != NRV_OK)
        return st;

    nrv_plan_info_t info;
    memset(&info, 0, sizeof(info));
    if (nrv_plan_info(&plan, &info) != NRV_OK || info.backend == NRV_BE_CPU) {
        nrv_plan_release(&plan);
        cpu_gemm_strided(A, B, C, M, N, K, lda, ldb, ldc);
        return NRV_OK;
    }

    /* Strip B into N_blk columns that fit inside remaining arena for B^T (N_blk*K) + Y^T (N_blk*M*4). */
    size_t per_col = (size_t)K + (size_t)M * sizeof(int32_t) + 8u;
    size_t avail = arena_avail();
    int32_t n_blk = (per_col > 0u) ? (int32_t)(avail / per_col) : 0;
    if (n_blk > N) n_blk = N;
    if (n_blk < 1) {
        nrv_plan_release(&plan);
        cpu_gemm_strided(A, B, C, M, N, K, lda, ldb, ldc);
        return NRV_OK;
    }

    size_t bt_off = 0u, bt_sz = 0u, yt_off = 0u, yt_sz = 0u;
    int8_t  *bt = (int8_t *)arena_alloc((size_t)n_blk * (size_t)K, &bt_off, &bt_sz);
    int32_t *yt = (int32_t *)arena_alloc((size_t)n_blk * (size_t)M * sizeof(int32_t), &yt_off, &yt_sz);
    if (!bt || !yt) {
        if (yt) arena_free(yt_off, yt_sz);
        if (bt) arena_free(bt_off, bt_sz);
        nrv_plan_release(&plan);
        cpu_gemm_strided(A, B, C, M, N, K, lda, ldb, ldc);
        return NRV_OK;
    }

    for (int32_t n0 = 0; n0 < N; n0 += n_blk) {
        int32_t bn = N - n0;
        if (bn > n_blk) bn = n_blk;
        for (int32_t j = 0; j < bn; j++)
            for (int32_t k = 0; k < K; k++)
                bt[(size_t)j * (size_t)K + k] = B[(size_t)k * (size_t)ldb + n0 + j];
        st = nrv_gemm_run(&plan, bt, K, bn, yt, M);
        for (int32_t m = 0; m < M; m++)
            for (int32_t j = 0; j < bn; j++)
                C[(size_t)m * (size_t)ldc + n0 + j] = yt[(size_t)j * (size_t)M + m];
    }

    arena_free(yt_off, yt_sz);
    arena_free(bt_off, bt_sz);
    nrv_plan_release(&plan);
    return st;
}

nrv_status_t nrv_sys_legacy_matvec(const int8_t *A, int32_t M, int32_t K, int32_t lda,
                                   const int8_t *x, int32_t *y)
{
    if (!s_inited)
        return NRV_E_STATE;
    if (!A || !x || !y || M <= 0 || K <= 0 || lda < K)
        return NRV_E_ARG;
    const nrv_sys_hal_t *hal = active_hal();
    if (!s_caps.has_legacy_npu || !hal->legacy_matvec)
        return NRV_E_UNSUPPORTED;
    if (hal->legacy_matvec(A, lda, x, NULL, y, M, K) != 0)
        return NRV_E_HW;
    return NRV_OK;
}

/* ========================================================================= */
/* Banded-Toeplitz 1D correlation / FIR (zero im2col copy via XBASE)         */
/* ========================================================================= */

static void cpu_conv1d(const int8_t *h, int32_t F, int32_t T, int32_t C,
                       const int8_t *x, int32_t stride, int32_t lout,
                       int32_t *y, int32_t ldy, int reverse_taps)
{
    for (int32_t f = 0; f < F; f++) {
        const int8_t *hf = h + (size_t)f * (size_t)T * (size_t)C;
        int32_t *yf = y + (size_t)f * (size_t)ldy;
        for (int32_t n = 0; n < lout; n++) {
            uint32_t acc = 0u;
            const int8_t *xn = x + (size_t)(n * stride) * (size_t)C;
            for (int32_t t = 0; t < T; t++) {
                int32_t ht = reverse_taps ? (T - 1 - t) : t;
                for (int32_t c = 0; c < C; c++)
                    acc += (uint32_t)((int32_t)hf[(size_t)ht * (size_t)C + c] *
                                      (int32_t)xn[(size_t)t * (size_t)C + c]);
            }
            yf[n] = (int32_t)acc;
        }
    }
    s_stats.runs[NRV_BE_CPU]++;
}

static nrv_status_t toep1d_exec(const int8_t *h, int32_t F, int32_t T, int32_t C,
                                const int8_t *x, int32_t L, int32_t stride,
                                int32_t *y, int32_t ldy, int reverse_taps)
{
    if (!s_inited)
        return NRV_E_STATE;
    if (!h || !x || !y || F <= 0 || T <= 0 || C <= 0 || L < T || stride <= 0)
        return NRV_E_ARG;
    int32_t lout = (L - T) / stride + 1;
    if (ldy < lout)
        return NRV_E_ARG;

    const nrv_sys_hal_t *hal = active_hal();
    if ((s_flags & NRV_F_CPU_ONLY) || !s_caps.has_vmm || !hal->vmm_run_raw ||
        !hal->vmm_write_wmem || !hal->vmm_write_xmem) {
        cpu_conv1d(h, F, T, C, x, stride, lout, y, ldy, reverse_taps);
        return NRV_OK;
    }

    int32_t n_arr = s_caps.vmm_n ? (int32_t)s_caps.vmm_n : NRV_VMM_FIXED_N;
    int32_t span = T + (n_arr - 1) * stride;
    int32_t k_toep = span * C;
    int32_t kt_toep = (k_toep + 3) / 4;
    int32_t xcap = (int32_t)s_caps.vmm_xmem_words;
    int32_t wcap = (int32_t)s_caps.vmm_wmem_words;

    /* Fall back to CPU when tiny filters make slot utilization too low (T < 3) or exceed 1-slab SRAM. */
    if (T < 3 || kt_toep > xcap || (kt_toep * n_arr) > wcap || (int64_t)F * lout * T * C < 64) {
        cpu_conv1d(h, F, T, C, x, stride, lout, y, ldy, reverse_taps);
        return NRV_OK;
    }

    s_wmem_owner_id = 0u;
    int32_t n_jobs = (lout + n_arr - 1) / n_arr;
    int32_t j_step_words = stride * C;              /* 4*stride*C bytes / 4 bytes = stride*C words */
    int32_t max_jobs_in_xmem = 1 + (xcap - kt_toep) / j_step_words;
    if (max_jobs_in_xmem < 1) max_jobs_in_xmem = 1;
    int32_t f_per_wmem = wcap / (n_arr * kt_toep);
    if (f_per_wmem < 1) f_per_wmem = 1;
    if (f_per_wmem > F) f_per_wmem = F;

    uint32_t t0 = read_cyc();
    int32_t part[16];
    uint32_t wbuf[64];

    for (int32_t f0 = 0; f0 < F; f0 += f_per_wmem) {
        int32_t bf = F - f0;
        if (bf > f_per_wmem) bf = f_per_wmem;
        /* Pack banded-Toeplitz weights for filters [f0..f0+bf) directly into WMEM. */
        for (int32_t fi = 0; fi < bf; fi++) {
            const int8_t *hf = h + (size_t)(f0 + fi) * (size_t)T * (size_t)C;
            uint32_t wbase = (uint32_t)(fi * n_arr * kt_toep);
            int32_t pos = 0;
            uint32_t wdst = wbase;
            for (int32_t kt = 0; kt < kt_toep; kt++) {
                for (int32_t r = 0; r < n_arr; r++) {
                    int32_t r_lo = r * stride * C;
                    int32_t r_hi = r_lo + T * C;
                    uint32_t w = 0u;
                    for (int32_t j = 0; j < 4; j++) {
                        int32_t col = 4 * kt + j;
                        if (col >= r_lo && col < r_hi) {
                            int32_t off = col - r_lo;
                            int32_t tt = off / C;
                            int32_t cc = off - tt * C;
                            int32_t ht = reverse_taps ? (T - 1 - tt) : tt;
                            w |= (uint32_t)(uint8_t)hf[(size_t)ht * (size_t)C + cc] << (8 * j);
                        }
                    }
                    wbuf[pos++] = w;
                    if (pos == 64 || (kt + 1 == kt_toep && r + 1 == n_arr)) {
                        hal->vmm_write_wmem(wdst, wbuf, (size_t)pos);
                        wdst += (uint32_t)pos;
                        s_stats.w_words += (uint32_t)pos;
                        pos = 0;
                    }
                }
            }
        }

        /* Stream x chunks into XMEM overlapping seamlessly; advance XBASE by stride*C words per job. */
        for (int32_t j0 = 0; j0 < n_jobs; j0 += max_jobs_in_xmem) {
            int32_t jc = n_jobs - j0;
            if (jc > max_jobs_in_xmem) jc = max_jobs_in_xmem;
            int32_t x_byte0 = j0 * n_arr * stride * C;
            int32_t x_need  = ((jc - 1) * n_arr * stride + span) * C;
            int32_t x_len   = L * C - x_byte0;
            if (x_len > x_need) x_len = x_need;
            write_x_slice_to_vmm(hal, x + x_byte0, 0, x_len, 0u);
            s_stats.x_words += (uint32_t)((x_len + 3) / 4);

            for (int32_t fi = 0; fi < bf; fi++) {
                uint32_t wbase = (uint32_t)(fi * n_arr * kt_toep);
                int32_t *yf = y + (size_t)(f0 + fi) * (size_t)ldy;
                for (int32_t ji = 0; ji < jc; ji++) {
                    int32_t out0 = (j0 + ji) * n_arr;
                    int32_t nout = lout - out0;
                    if (nout > n_arr) nout = n_arr;
                    uint32_t rowen = (1u << nout) - 1u;
                    if (hal->vmm_run_raw(wbase, (uint32_t)(ji * j_step_words), (uint32_t)kt_toep,
                                         rowen, 0, 1, 1, part, nout)) {
                        cpu_conv1d(h, F, T, C, x, stride, lout, y, ldy, reverse_taps);
                        return NRV_E_HW;
                    }
                    s_stats.jobs++;
                    s_stats.acc_reads += (uint32_t)nout;
                    for (int32_t r = 0; r < nout; r++)
                        yf[out0 + r] = part[r];
                }
            }
        }
    }

    s_stats.runs[NRV_BE_LOOSE]++;
    if (s_flags & NRV_F_TRACE)
        s_stats.cycles[NRV_BE_LOOSE] += read_cyc() - t0;
    return NRV_OK;
}

nrv_status_t nrv_corr1d_i8(const int8_t *h, int32_t F, int32_t T, int32_t C,
                           const int8_t *x, int32_t L, int32_t stride,
                           int32_t *y, int32_t ldy)
{
    return toep1d_exec(h, F, T, C, x, L, stride, y, ldy, 0);
}

nrv_status_t nrv_fir_i8(const int8_t *h, int32_t F, int32_t T, int32_t C,
                        const int8_t *x, int32_t L, int32_t stride,
                        int32_t *y, int32_t ldy)
{
    return toep1d_exec(h, F, T, C, x, L, stride, y, ldy, 1);
}

/* ========================================================================= */
/* General 2D NHWC convolution / stencil                                     */
/* ========================================================================= */

static void fill_conv2d_patch(const int8_t *x, const nrv_conv2d_geo_t *g,
                              int32_t oy, int32_t ox, int8_t *dst)
{
    for (int32_t ky = 0; ky < g->KH; ky++) {
        int32_t iy = oy * g->stride_h - g->pad_t + ky;
        for (int32_t kx = 0; kx < g->KW; kx++) {
            int32_t ix = ox * g->stride_w - g->pad_l + kx;
            int8_t *dp = dst + ((size_t)ky * (size_t)g->KW + (size_t)kx) * (size_t)g->Cin;
            if (iy < 0 || iy >= g->H || ix < 0 || ix >= g->W) {
                memset(dp, (uint8_t)g->pad_val, (size_t)g->Cin);
            } else {
                const int8_t *xp = x + ((size_t)iy * (size_t)g->W + (size_t)ix) * (size_t)g->Cin;
                memcpy(dp, xp, (size_t)g->Cin);
            }
        }
    }
}

nrv_status_t nrv_conv2d_raw_i8(const nrv_conv2d_geo_t *g, const int8_t *x,
                               const int8_t *k, int32_t *y)
{
    if (!s_inited)
        return NRV_E_STATE;
    if (!g || !x || !k || !y || g->H <= 0 || g->W <= 0 || g->Cin <= 0 || g->Cout <= 0 ||
        g->KH <= 0 || g->KW <= 0 || g->stride_h <= 0 || g->stride_w <= 0 ||
        g->pad_t < 0 || g->pad_l < 0 || g->pad_b < 0 || g->pad_r < 0)
        return NRV_E_ARG;

    int32_t oh = (g->H + g->pad_t + g->pad_b - g->KH) / g->stride_h + 1;
    int32_t ow = (g->W + g->pad_l + g->pad_r - g->KW) / g->stride_w + 1;
    if (oh <= 0 || ow <= 0)
        return NRV_E_ARG;

    int32_t K = g->KH * g->KW * g->Cin;
    int32_t n_pix = oh * ow;

    nrv_plan_t plan;
    nrv_gemm_desc_t d = { k, g->Cout, K, K, n_pix, NRV_W_CONST, NRV_PREC_EXACT, NRV_BE_AUTO };
    nrv_status_t st = nrv_gemm_plan(&plan, &d);
    if (st == NRV_E_NOMEM) {
        d.wflags = NRV_W_MUTABLE;
        st = nrv_gemm_plan(&plan, &d);
    }
    if (st != NRV_OK)
        return st;

    nrv_plan_info_t info;
    memset(&info, 0, sizeof(info));
    if (nrv_plan_info(&plan, &info) != NRV_OK || info.backend == NRV_BE_CPU ||
        arena_avail() < (size_t)K + 8u) {
        nrv_plan_release(&plan);
        for (int32_t oy = 0; oy < oh; oy++) {
            for (int32_t ox = 0; ox < ow; ox++) {
                int32_t *yo = y + ((size_t)oy * (size_t)ow + ox) * (size_t)g->Cout;
                for (int32_t oc = 0; oc < g->Cout; oc++) {
                    uint32_t acc = 0u;
                    const int8_t *ko = k + (size_t)oc * (size_t)K;
                    for (int32_t ky = 0; ky < g->KH; ky++) {
                        int32_t iy = oy * g->stride_h - g->pad_t + ky;
                        for (int32_t kx = 0; kx < g->KW; kx++) {
                            int32_t ix = ox * g->stride_w - g->pad_l + kx;
                            const int8_t *wk = ko + ((size_t)ky * (size_t)g->KW + (size_t)kx) * (size_t)g->Cin;
                            if (iy < 0 || iy >= g->H || ix < 0 || ix >= g->W) {
                                for (int32_t c = 0; c < g->Cin; c++)
                                    acc += (uint32_t)((int32_t)wk[c] * (int32_t)g->pad_val);
                            } else {
                                const int8_t *xp = x + ((size_t)iy * (size_t)g->W + (size_t)ix) * (size_t)g->Cin;
                                for (int32_t c = 0; c < g->Cin; c++)
                                    acc += (uint32_t)((int32_t)wk[c] * (int32_t)xp[c]);
                            }
                        }
                    }
                    yo[oc] = (int32_t)acc;
                }
            }
        }
        s_stats.runs[NRV_BE_CPU]++;
        return NRV_OK;
    }

    size_t c_avail = arena_avail();
    int32_t max_b = (c_avail > 8u) ? (int32_t)((c_avail - 8u) / (size_t)K) : 0;
    if (max_b > (int32_t)info.cols_per_chunk && info.cols_per_chunk > 1u)
        max_b = (int32_t)info.cols_per_chunk;
    if (max_b > n_pix) max_b = n_pix;
    if (max_b < 1)     max_b = 1;

    size_t c_off = 0u, c_sz = 0u;
    int8_t *col = (int8_t *)arena_alloc((size_t)max_b * (size_t)K, &c_off, &c_sz);
    if (!col) {
        nrv_plan_release(&plan);
        return NRV_E_NOMEM;
    }
    int32_t pix = 0;
    while (pix < n_pix) {
        int32_t bp = n_pix - pix;
        if (bp > max_b) bp = max_b;
        for (int32_t j = 0; j < bp; j++) {
            int32_t p = pix + j;
            fill_conv2d_patch(x, g, p / ow, p % ow, col + (size_t)j * (size_t)K);
        }
        st = nrv_gemm_run(&plan, col, K, bp, y + (size_t)pix * (size_t)g->Cout, g->Cout);
        pix += bp;
    }
    arena_free(c_off, c_sz);
    nrv_plan_release(&plan);
    return st;
}
