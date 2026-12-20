/**
 * @file nrv_sys.c
 * @brief Portable C99 implementation of the NeuralRV zero-RTL systolic runtime.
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

/* ---- Tunables calibrated from litex/RESULTS_v2.md & Dec 2026 audit ---- */
#define NRV_LRU_SLOTS         4
#define NRV_VMM_TIMEOUT       1000000u
#define NRV_VMM_FIXED_N       4
#define NRV_GEMM_N_BLK        8
#define NRV_K_SLAB_ELEMS      128
#define NRV_IM2COL_STACK      256

#define NRV_HYB_LOOSE_MIN_COLS   32
#define NRV_HYB_DMA_MIN_WEIGHTS  16384
#define NRV_OWN_VMM_MIN_MACS     64

typedef struct {
    const void *ptr;
    int         rows;
    int         cols;
    int         stride;
    int         w4;
    uint32_t    base;
    uint32_t    words;
    uint32_t    stamp;
} nrv_wmem_slot_t;

static nrv_sys_caps_t  s_caps;
static int             s_inited = 0;
static nrv_dispatch_t  s_policy = NRV_DISPATCH_AUTO;
static nrv_wmem_slot_t s_lru[NRV_LRU_SLOTS];
static uint32_t        s_lru_clk = 1u;

#if !defined(__riscv) || defined(NRV_SYS_ENABLE_MOCK_HAL)
static nrv_sys_hal_t s_custom_hal;
static int           s_use_custom_hal = 0;
#endif

static const nrv_sys_hal_t *active_hal(void);

/* ========================================================================= */
/* Portable bit/rounding/unpack helpers                                      */
/* ========================================================================= */

static inline int32_t nib_lo_s(uint8_t b)
{
    return (int32_t)((int8_t)(uint8_t)(b << 4) >> 4);
}

static inline int32_t nib_hi_s(uint8_t b)
{
    return (int32_t)((int8_t)b >> 4);
}

static inline int64_t rshift_arith_s64(int64_t v, int s)
{
    if (s <= 0)
        return v;
    if (s >= 63)
        return (v < 0) ? -1 : 0;
    if (v >= 0)
        return (int64_t)((uint64_t)v >> s);
    return (int64_t)(~((~(uint64_t)v) >> s));
}

static inline int8_t quant_clamp_s8(int32_t acc, int rshift, int32_t out_min, int32_t out_max)
{
    int64_t v = acc;
    if (rshift > 0) {
        v += ((int64_t)1 << (rshift - 1));
        v = rshift_arith_s64(v, rshift);
    } else if (rshift < 0) {
        int ls = -rshift;
        if (ls < 31)
            v = (int64_t)((uint64_t)v << ls);
    }
    if (v < out_min)
        v = out_min;
    if (v > out_max)
        v = out_max;
    return (int8_t)v;
}

static inline uint32_t pack_s8_tile_word(const int8_t *row, int k0, int cols)
{
    uint32_t w = 0u;
    if (!row)
        return 0u;
    if (k0 + 4 <= cols) {
        memcpy(&w, row + k0, 4);
        return w;
    }
    for (int j = 0; j < 4; j++) {
        int k = k0 + j;
        if (k < cols)
            w |= (uint32_t)(uint8_t)row[k] << (8 * j);
    }
    return w;
}

static inline uint32_t pack_w4_tile_word(const uint8_t *pair_row, int k0, int cols)
{
    uint32_t w = 0u;
    if (!pair_row)
        return 0u;
    if (k0 + 4 <= cols) {
        memcpy(&w, pair_row + k0, 4);
        return w;
    }
    for (int j = 0; j < 4; j++) {
        int k = k0 + j;
        if (k < cols)
            w |= (uint32_t)pair_row[k] << (8 * j);
    }
    return w;
}

/* ========================================================================= */
/* Portable C reference engines (always available, zero hardware deps)       */
/* ========================================================================= */

static void cpu_matvec_strided(const void *W, int stride, const int8_t *x,
                               const int32_t *bias, int32_t *y,
                               int rows, int cols, int wbits, int add_to_y)
{
    if (wbits == 4) {
        const uint8_t *P = (const uint8_t *)W;
        for (int r = 0; r < rows; r += 2) {
            const uint8_t *pr = P + (size_t)(r >> 1) * (size_t)stride;
            int32_t a0 = bias ? bias[r] : 0;
            int32_t a1 = (bias && r + 1 < rows) ? bias[r + 1] : 0;
            if (add_to_y) {
                a0 += y[r];
                if (r + 1 < rows)
                    a1 += y[r + 1];
            }
            for (int c = 0; c < cols; c++) {
                int32_t xv = x[c];
                uint8_t b = pr[c];
                a0 += nib_lo_s(b) * xv;
                a1 += nib_hi_s(b) * xv;
            }
            y[r] = a0;
            if (r + 1 < rows)
                y[r + 1] = a1;
        }
        return;
    }

    const int8_t *S = (const int8_t *)W;
    for (int r = 0; r < rows; r++) {
        const int8_t *wr = S + (size_t)r * (size_t)stride;
        int32_t acc = (add_to_y ? y[r] : 0) + (bias ? bias[r] : 0);
        for (int c = 0; c < cols; c++)
            acc += (int32_t)wr[c] * (int32_t)x[c];
        y[r] = acc;
    }
}

/* ========================================================================= */
/* Target hardware backends (Own SoC / LiteX VexRiscv / Host Mock)           */
/* ========================================================================= */

#if defined(__riscv) && !defined(NRV_TARGET_LITEX)

static int own_probe(nrv_sys_caps_t *c)
{
    /* Probe NPU v2/v2.1 at slot 4 first before touching legacy NPU registers at same base. */
    uint32_t id = NRV_VMM_REG(NRV_ID);
    uint32_t info = NRV_VMM_REG(NRV_INFO);
    uint32_t n = (info >> 24) & 0xFFu;
    if (id == NRV_VMM_ID_VALUE && n >= 4u && n <= 16u) {
        c->has_vmm = 1;
        c->vmm_n = (uint16_t)n;
        c->vmm_wmem_words = (uint16_t)((info >> 12) & 0xFFFu);
        c->vmm_xmem_words = (uint16_t)(info & 0xFFFu);
        uint32_t feat = NRV_VMM_REG(NRV_FEATURES);
        c->has_vmm_bp = (uint8_t)(((feat >> 24) >= 0x21u) && (feat & 1u));
        c->vmm_pd = (uint16_t)((feat >> 16) & 0x3Fu);
        c->primary_hw = c->has_vmm_bp ? NRV_HW_VMM_V2_1 : NRV_HW_VMM_V2;
        NRV_VMM_REG(NRV_XZP) = 0u;
        NRV_VMM_REG(NRV_XBASE) = 0u;
    } else {
        /* Slot 4 may be legacy 4x4 INT8 systolic array: confirm with an identity pass. */
        static const int8_t id4[NRV_NPU_DIM][NRV_NPU_DIM] = {
            {1, 0, 0, 0}, {0, 1, 0, 0}, {0, 0, 1, 0}, {0, 0, 0, 1}
        };
        static const int8_t vec4[NRV_NPU_DIM] = {1, -2, 3, -4};
        int32_t out4[NRV_NPU_DIM] = {0, 0, 0, 0};
        nrv_npu_init();
        if (nrv_npu_tile4(id4, vec4, NULL, out4) == NRV_NPU_OK &&
            out4[0] == 1 && out4[1] == -2 && out4[2] == 3 && out4[3] == -4) {
            c->has_legacy_npu = 1;
            c->primary_hw = NRV_HW_LEGACY_NPU;
        }
    }
    return 0;
}

static void own_vmm_write_wmem(uint32_t base, const uint32_t *src, size_t words)
{
    volatile uint32_t *d = (volatile uint32_t *)NRV_VMM_WMEM + base;
    for (size_t i = 0; i < words; i++)
        d[i] = src[i];
}

static void own_vmm_write_xmem(uint32_t base, const uint32_t *src, size_t words)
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
    uint32_t ctrl = NRV_CTRL_START;
    if (clear_acc)
        ctrl |= NRV_CTRL_CLEAR_ACC;
    if (w4)
        ctrl |= NRV_CTRL_MODE_W4;
    if (zskip)
        ctrl |= NRV_CTRL_ZSKIP;
    NRV_VMM_REG(NRV_CTRL) = ctrl;
    uint32_t t = 0u;
    while (!(NRV_VMM_REG(NRV_STATUS) & NRV_ST_DONE)) {
        if (++t > NRV_VMM_TIMEOUT)
            return -1;
    }
    if (acc_out) {
        for (int i = 0; i < n_acc; i++)
            acc_out[i] = (int32_t)NRV_VMM_REG(NRV_ACC(i));
    }
    NRV_VMM_REG(NRV_STATUS) = NRV_ST_DONE;
    return 0;
}

static int own_legacy_matvec(const int8_t *W, int stride, const int8_t *x,
                             const int32_t *bias, int32_t *y, int M, int K)
{
    if (stride == K)
        return nrv_npu_matvec(W, x, bias, y, M, K) == NRV_NPU_OK ? 0 : -1;
    int8_t  tile[NRV_NPU_DIM][NRV_NPU_DIM];
    int8_t  xt[NRV_NPU_DIM];
    int32_t part[NRV_NPU_DIM];
    for (int m0 = 0; m0 < M; m0 += NRV_NPU_DIM) {
        int32_t acc[NRV_NPU_DIM] = {0, 0, 0, 0};
        for (int k0 = 0; k0 < K; k0 += NRV_NPU_DIM) {
            for (int r = 0; r < NRV_NPU_DIM; r++) {
                xt[r] = (k0 + r < K) ? x[k0 + r] : 0;
                for (int c = 0; c < NRV_NPU_DIM; c++)
                    tile[r][c] = (m0 + r < M && k0 + c < K) ? W[(size_t)(m0 + r) * (size_t)stride + k0 + c] : 0;
            }
            if (nrv_npu_tile4((const int8_t (*)[NRV_NPU_DIM])tile, xt, NULL, part) != NRV_NPU_OK)
                return -1;
            for (int r = 0; r < NRV_NPU_DIM; r++)
                acc[r] += part[r];
        }
        for (int r = 0; r < NRV_NPU_DIM && m0 + r < M; r++)
            y[m0 + r] = acc[r] + (bias ? bias[m0 + r] : 0);
    }
    return 0;
}

static const nrv_sys_hal_t s_builtin_hal = {
    own_probe, own_vmm_write_wmem, own_vmm_write_xmem, NULL,
    own_vmm_run_raw, NULL, own_legacy_matvec
};

#elif defined(__riscv) && defined(NRV_TARGET_LITEX)

#ifdef VMM_BASE
#define LITEX_MEMWIN ((uint32_t)NRV_SOC_VMM_MEMWIN)
#define LITEX_WMEM   ((volatile uint32_t *)(NRV_VMM_BASE + 1u * LITEX_MEMWIN))
#define LITEX_XMEM   ((volatile uint32_t *)(NRV_VMM_BASE + 2u * LITEX_MEMWIN))
#endif

static int litex_probe(nrv_sys_caps_t *c)
{
#if defined(NRV_HAS_CFU)
    if (cfu_id() == 0x4E524346u) {
        c->has_cfu = 1;
        c->cfu_wbuf_words = 256u;
        (void)cfu_set_xzp(0);
        (void)cfu_set_acc(0, 0);
        c->primary_hw = NRV_HW_CFU;
    }
#endif
#ifdef VMM_BASE
    if (NRV_VMM_REG(NRV_ID) == 0x4E525632u) {
        uint32_t info = NRV_VMM_REG(NRV_INFO);
        uint32_t feat = NRV_VMM_REG(NRV_FEATURES);
        c->has_vmm = 1;
        c->vmm_n = (uint16_t)((info >> 24) & 0xFFu);
        c->vmm_wmem_words = (uint16_t)((info >> 12) & 0xFFFu);
        c->vmm_xmem_words = (uint16_t)(info & 0xFFFu);
        c->has_vmm_bp = (uint8_t)(((feat >> 24) >= 0x21u) && (feat & 1u));
        c->vmm_pd = (uint16_t)((feat >> 16) & 0x3Fu);
#ifdef CSR_NRV_DMA_READER_BASE_ADDR
        c->has_dma = 1;
#endif
        NRV_VMM_REG(NRV_XZP) = 0u;
        NRV_VMM_REG(NRV_XBASE) = 0u;
        NRV_VMM_REG(NRV_STATUS) = NRV_ST_DONE;
        c->primary_hw = c->has_vmm_bp ? NRV_HW_VMM_V2_1 : NRV_HW_VMM_V2;
    }
#endif
    return 0;
}

static void litex_vmm_write_wmem(uint32_t base, const uint32_t *src, size_t words)
{
#ifdef VMM_BASE
    volatile uint32_t *d = LITEX_WMEM + base;
    for (size_t i = 0; i < words; i++)
        d[i] = src[i];
#else
    (void)base; (void)src; (void)words;
#endif
}

static void litex_vmm_write_xmem(uint32_t base, const uint32_t *src, size_t words)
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
static void litex_vmm_dma_wmem(uint32_t base, const uint32_t *src, size_t words)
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
    uint32_t ctrl = NRV_CTRL_START;
    if (clear_acc)
        ctrl |= NRV_CTRL_CLEAR_ACC;
    if (w4)
        ctrl |= NRV_CTRL_MODE_W4;
    if (zskip)
        ctrl |= NRV_CTRL_ZSKIP;
    NRV_VMM_REG(NRV_CTRL) = ctrl;
    while (!(NRV_VMM_REG(NRV_STATUS) & NRV_ST_DONE)) { }
    if (acc_out) {
        for (int i = 0; i < n_acc; i++)
            acc_out[i] = (int32_t)NRV_VMM_REG(NRV_ACC(i));
    }
    NRV_VMM_REG(NRV_STATUS) = NRV_ST_DONE;
    return 0;
#else
    (void)wbase; (void)xbase; (void)kt; (void)row_en; (void)w4;
    (void)clear_acc; (void)zskip; (void)acc_out; (void)n_acc;
    return -1;
#endif
}

#if defined(NRV_HAS_CFU)
static const void *s_cfu_wptr;
static int         s_cfu_wrows, s_cfu_wcols, s_cfu_wstride;
#endif

static void litex_cfu_matvec(const void *W, int stride, const int8_t *x, int32_t *acc,
                             int rows, int cols, int wbits, int reuse)
{
#if defined(NRV_HAS_CFU)
    int kt = (cols + 3) >> 2;
    if (wbits == 4) {
        const uint8_t *P = (const uint8_t *)W;
        for (int p = 0; p < (rows + 1) / 2; p++) {
            const uint8_t *row = P + (size_t)p * (size_t)stride;
            (void)cfu_set_acc(0, 0);
            for (int k = 0; k < kt; k++) {
                uint32_t xv = pack_s8_tile_word(x, 4 * k, cols);
                uint32_t wv = pack_w4_tile_word(row, 4 * k, cols);
                (void)cfu_mac4_w4(xv, wv);
            }
            acc[2 * p] = (int32_t)cfu_get_acc0();
            if (2 * p + 1 < rows)
                acc[2 * p + 1] = (int32_t)cfu_get_acc1();
        }
        return;
    }

    const int8_t *S = (const int8_t *)W;
    if (reuse > 1 && rows * kt <= 256) {
        if (s_cfu_wptr != W || s_cfu_wrows != rows || s_cfu_wcols != cols || s_cfu_wstride != stride) {
            int idx = 0;
            for (int r = 0; r < rows; r++) {
                const int8_t *wr = S + (size_t)r * (size_t)stride;
                for (int k = 0; k < kt; k++, idx++)
                    (void)cfu_wbuf_write(idx, pack_s8_tile_word(wr, 4 * k, cols));
            }
            s_cfu_wptr = W;
            s_cfu_wrows = rows;
            s_cfu_wcols = cols;
            s_cfu_wstride = stride;
        }
        (void)cfu_wbuf_setptr(0);
        for (int r = 0; r < rows; r++) {
            uint32_t sum = cfu_mac4_buf_first(pack_s8_tile_word(x, 0, cols));
            for (int k = 1; k < kt; k++)
                sum = cfu_mac4_buf(pack_s8_tile_word(x, 4 * k, cols));
            acc[r] = (int32_t)sum;
        }
        return;
    }

    for (int r = 0; r < rows; r++) {
        const int8_t *wr = S + (size_t)r * (size_t)stride;
        uint32_t sum = 0u;
        (void)cfu_set_acc(0, 0);
        for (int k = 0; k < kt; k++)
            sum = cfu_mac4(pack_s8_tile_word(x, 4 * k, cols),
                           pack_s8_tile_word(wr, 4 * k, cols));
        acc[r] = (int32_t)sum;
    }
#else
    (void)reuse;
    cpu_matvec_strided(W, stride, x, NULL, acc, rows, cols, wbits, 0);
#endif
}

static const nrv_sys_hal_t s_builtin_hal = {
    litex_probe, litex_vmm_write_wmem, litex_vmm_write_xmem,
#ifdef CSR_NRV_DMA_READER_BASE_ADDR
    litex_vmm_dma_wmem,
#else
    NULL,
#endif
    litex_vmm_run_raw, litex_cfu_matvec, NULL
};

#else  /* Host / generic fallback */

static int host_probe(nrv_sys_caps_t *c)
{
    c->primary_hw = NRV_HW_CPU;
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
/* Lifecycle, telemetry & LRU WMEM cache                                     */
/* ========================================================================= */

void nrv_sys_invalidate(void)
{
    memset(s_lru, 0, sizeof(s_lru));
    s_lru_clk = 1u;
#if defined(__riscv) && defined(NRV_TARGET_LITEX) && defined(NRV_HAS_CFU)
    s_cfu_wptr = NULL;
    s_cfu_wrows = 0;
    s_cfu_wcols = 0;
    s_cfu_wstride = 0;
#endif
}

void nrv_sys_reset_stats(void)
{
    s_caps.cpu_calls = 0u;
    s_caps.cfu_calls = 0u;
    s_caps.vmm_calls = 0u;
    s_caps.legacy_calls = 0u;
    s_caps.cache_hits = 0u;
    s_caps.cache_misses = 0u;
    s_caps.vmm_uploads = 0u;
}

int nrv_sys_init(nrv_sys_caps_t *caps_out)
{
    if (!s_inited) {
        memset(&s_caps, 0, sizeof(s_caps));
        nrv_sys_invalidate();
        const nrv_sys_hal_t *hal = active_hal();
        if (hal && hal->probe)
            (void)hal->probe(&s_caps);
        if (s_caps.has_vmm && s_caps.vmm_n == 0u)
            s_caps.vmm_n = NRV_VMM_FIXED_N;
        s_inited = 1;
    }
    if (caps_out)
        *caps_out = s_caps;
    return (int)s_caps.primary_hw;
}

const nrv_sys_caps_t *nrv_sys_caps(void)
{
    if (!s_inited)
        (void)nrv_sys_init(NULL);
    return &s_caps;
}

void nrv_sys_set_dispatch(nrv_dispatch_t policy) { s_policy = policy; }
nrv_dispatch_t nrv_sys_get_dispatch(void) { return s_policy; }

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
    s_inited = 0;
    (void)nrv_sys_init(NULL);
}
#endif

const char *nrv_sys_hw_name(nrv_hw_t hw)
{
    static const char *const names[] = {
        "CPU", "LEGACY_NPU_4x4", "VEXRISCV_CFU", "NPU_V2", "NPU_V2_1"
    };
    return ((unsigned)hw < 5u) ? names[hw] : "UNKNOWN";
}

const char *nrv_sys_dispatch_name(nrv_dispatch_t d)
{
    static const char *const names[] = {
        "AUTO", "CPU", "SYSTOLIC", "CFU", "VMM", "LEGACY_NPU"
    };
    return ((unsigned)d < 6u) ? names[d] : "UNKNOWN";
}

/* ========================================================================= */
/* Calibrated workload-aware cost model                                      */
/* ========================================================================= */

nrv_dispatch_t nrv_sys_choose(int rows, int cols, int calls_hint, int packed_w4)
{
    if (!s_inited)
        (void)nrv_sys_init(NULL);

    int calls = calls_hint > 0 ? calls_hint : 1;
    int macs = rows * cols;
    int kt = (cols + 3) >> 2;
    int mrows = packed_w4 ? ((rows + 1) >> 1) : rows;

    if (s_policy == NRV_DISPATCH_CPU)
        return NRV_DISPATCH_CPU;
    if (s_policy == NRV_DISPATCH_CFU)
        return s_caps.has_cfu ? NRV_DISPATCH_CFU : NRV_DISPATCH_CPU;
    if (s_policy == NRV_DISPATCH_VMM)
        return s_caps.has_vmm ? NRV_DISPATCH_VMM : NRV_DISPATCH_CPU;
    if (s_policy == NRV_DISPATCH_LEGACY_NPU)
        return s_caps.has_legacy_npu ? NRV_DISPATCH_LEGACY_NPU : NRV_DISPATCH_CPU;
    if (s_policy == NRV_DISPATCH_SYSTOLIC) {
        if (s_caps.has_vmm)
            return NRV_DISPATCH_VMM;
        if (s_caps.has_cfu)
            return NRV_DISPATCH_CFU;
        if (s_caps.has_legacy_npu)
            return NRV_DISPATCH_LEGACY_NPU;
        return NRV_DISPATCH_CPU;
    }

    /* NRV_DISPATCH_AUTO: prevent small-matrix slowdowns established in Dec 2026 & RESULTS_v2 */
    if (!s_caps.has_cfu && !s_caps.has_vmm && !s_caps.has_legacy_npu)
        return NRV_DISPATCH_CPU;

    if (s_caps.has_cfu && s_caps.has_vmm) {
        int n = s_caps.vmm_n ? (int)s_caps.vmm_n : NRV_VMM_FIXED_N;
        int tile_words = ((mrows + n - 1) / n) * kt * n;
        if (packed_w4) {
            /* Fixed RESULTS_v2 policy gap: CFU lacks W4 WBUF -> reused packed W4 favors VMM */
            if (calls > 1 && tile_words <= (int)s_caps.vmm_wmem_words && kt <= (int)s_caps.vmm_xmem_words)
                return NRV_DISPATCH_VMM;
            return (macs >= 32) ? NRV_DISPATCH_CFU : NRV_DISPATCH_CPU;
        }
        if (calls > 1 && rows * kt <= (int)s_caps.cfu_wbuf_words && cols < NRV_HYB_LOOSE_MIN_COLS)
            return NRV_DISPATCH_CFU;
        if (calls > 1 && tile_words <= (int)s_caps.vmm_wmem_words && cols >= NRV_HYB_LOOSE_MIN_COLS)
            return NRV_DISPATCH_VMM;
        if (macs >= NRV_HYB_DMA_MIN_WEIGHTS)
            return NRV_DISPATCH_VMM;
        return (macs >= 24) ? NRV_DISPATCH_CFU : NRV_DISPATCH_CPU;
    }

    if (s_caps.has_cfu)
        return (macs >= 24) ? NRV_DISPATCH_CFU : NRV_DISPATCH_CPU;

    if (s_caps.has_vmm) {
        /* Avoid bus setup overhead on tiny single-use vectors (DHT 2x16 / tiny FC). */
        if (macs < NRV_OWN_VMM_MIN_MACS && (calls < 4 || macs < 32))
            return NRV_DISPATCH_CPU;
        return NRV_DISPATCH_VMM;
    }

    /* Legacy MMIO 4x4 array is 0.73x slower on 16x16 GEMV due to per-tile PIO setup; keep AUTO on CPU
     * unless caller explicitly selects NRV_DISPATCH_LEGACY_NPU / NRV_DISPATCH_SYSTOLIC. */
    return NRV_DISPATCH_CPU;
}

/* ========================================================================= */
/* Matrix descriptors & offline/scratch packing                              */
/* ========================================================================= */

size_t nrv_mat_pack_words(int rows, int cols, int wbits)
{
    int n = s_caps.vmm_n ? (int)s_caps.vmm_n : NRV_VMM_FIXED_N;
    int mrows = (wbits == 4) ? ((rows + 1) >> 1) : rows;
    int kt = (cols + 3) >> 2;
    return (size_t)((mrows + n - 1) / n) * (size_t)kt * (size_t)n;
}

nrv_mat_t nrv_mat_bind(const int8_t *W, int rows, int cols, int calls_hint)
{
    nrv_mat_t m;
    m.data = W;
    m.rows = rows;
    m.cols = cols;
    m.wbits = 8;
    m.calls_hint = calls_hint > 0 ? calls_hint : 1;
    m.pack_buf = NULL;
    m.pack_words = 0u;
    return m;
}

nrv_mat_t nrv_mat_bind_packed4(const uint8_t *W_packed, int rows, int cols, int calls_hint)
{
    nrv_mat_t m;
    m.data = W_packed;
    m.rows = rows;
    m.cols = cols;
    m.wbits = 4;
    m.calls_hint = calls_hint > 0 ? calls_hint : 1;
    m.pack_buf = NULL;
    m.pack_words = 0u;
    return m;
}

int nrv_mat_prepare(nrv_mat_t *mat, uint32_t *scratch, size_t scratch_words)
{
    if (!mat || !mat->data || !scratch)
        return -1;
    size_t need = nrv_mat_pack_words(mat->rows, mat->cols, mat->wbits);
    if (scratch_words < need)
        return -1;
    int n = s_caps.vmm_n ? (int)s_caps.vmm_n : NRV_VMM_FIXED_N;
    int mrows = (mat->wbits == 4) ? ((mat->rows + 1) >> 1) : mat->rows;
    int kt = (mat->cols + 3) >> 2;
    int nb = (mrows + n - 1) / n;
    uint32_t *d = scratch;
    if (mat->wbits == 4) {
        const uint8_t *P = (const uint8_t *)mat->data;
        for (int b = 0; b < nb; b++)
            for (int k = 0; k < kt; k++)
                for (int r = 0; r < n; r++) {
                    int mr = b * n + r;
                    const uint8_t *row = (mr < mrows) ? (P + (size_t)mr * (size_t)mat->cols) : NULL;
                    *d++ = pack_w4_tile_word(row, 4 * k, mat->cols);
                }
    } else {
        const int8_t *S = (const int8_t *)mat->data;
        for (int b = 0; b < nb; b++)
            for (int k = 0; k < kt; k++)
                for (int r = 0; r < n; r++) {
                    int mr = b * n + r;
                    const int8_t *row = (mr < mrows) ? (S + (size_t)mr * (size_t)mat->cols) : NULL;
                    *d++ = pack_s8_tile_word(row, 4 * k, mat->cols);
                }
    }
    mat->pack_buf = scratch;
    mat->pack_words = need;
    return 0;
}

/* ========================================================================= */
/* NPU v2/v2.1 VMM execution engine (resident LRU + arbitrary M & K tiling)  */
/* ========================================================================= */

static void vmm_upload_x_slice(const nrv_sys_hal_t *hal, const int8_t *x, int k_off, int k_end)
{
    int len = k_end - k_off;
    int kt = (len + 3) >> 2;
    uint32_t buf[64];
    int pos = 0;
    uint32_t xbase = 0u;
    const int8_t *xp = x + k_off;
    for (int k = 0; k < kt; k++) {
        buf[pos++] = pack_s8_tile_word(xp, 4 * k, len);
        if (pos == 64 || k + 1 == kt) {
            hal->vmm_write_xmem(xbase, buf, (size_t)pos);
            xbase += (uint32_t)pos;
            pos = 0;
        }
    }
}

static void vmm_upload_w_block(const nrv_sys_hal_t *hal, const void *W, int stride,
                               int w4, int b, int n, int mrows,
                               int k0_idx, int kt_here, int k_valid_cols,
                               uint32_t wbase, const uint32_t *prepack_blk)
{
    if (prepack_blk && hal->vmm_dma_wmem && k0_idx == 0) {
        hal->vmm_dma_wmem(wbase, prepack_blk, (size_t)(kt_here * n));
        s_caps.vmm_uploads++;
        return;
    }
    uint32_t buf[64];
    int pos = 0;
    uint32_t dst = wbase;
    int k_byte_off = 4 * k0_idx;
    if (w4) {
        const uint8_t *P = (const uint8_t *)W;
        for (int k = 0; k < kt_here; k++) {
            for (int r = 0; r < n; r++) {
                int mr = b * n + r;
                const uint8_t *row = (mr < mrows) ? (P + (size_t)mr * (size_t)stride + k_byte_off) : NULL;
                buf[pos++] = pack_w4_tile_word(row, 4 * k, k_valid_cols - k_byte_off);
                if (pos == 64) {
                    hal->vmm_write_wmem(dst, buf, 64u);
                    dst += 64u;
                    pos = 0;
                }
            }
        }
    } else {
        const int8_t *S = (const int8_t *)W;
        for (int k = 0; k < kt_here; k++) {
            for (int r = 0; r < n; r++) {
                int mr = b * n + r;
                const int8_t *row = (mr < mrows) ? (S + (size_t)mr * (size_t)stride + k_byte_off) : NULL;
                buf[pos++] = pack_s8_tile_word(row, 4 * k, k_valid_cols - k_byte_off);
                if (pos == 64) {
                    hal->vmm_write_wmem(dst, buf, 64u);
                    dst += 64u;
                    pos = 0;
                }
            }
        }
    }
    if (pos > 0)
        hal->vmm_write_wmem(dst, buf, (size_t)pos);
    s_caps.vmm_uploads++;
}

static int vmm_lru_find_or_load(const nrv_sys_hal_t *hal, const nrv_mat_t *mat,
                                int stride, int nb, int kt, int n, int mrows, uint32_t total_words)
{
    int wdepth = (int)s_caps.vmm_wmem_words;
    int w4 = (mat->wbits == 4) ? 1 : 0;
    for (int i = 0; i < NRV_LRU_SLOTS; i++) {
        if (s_lru[i].words && s_lru[i].ptr == mat->data && s_lru[i].rows == mat->rows &&
            s_lru[i].cols == mat->cols && s_lru[i].stride == stride && s_lru[i].w4 == w4) {
            s_lru[i].stamp = ++s_lru_clk;
            s_caps.cache_hits++;
            return (int)s_lru[i].base;
        }
    }
    s_caps.cache_misses++;

    /* Check bump top across valid slots; if out of space or full, evict all slots cleanly. */
    uint32_t top = 0u;
    int free_idx = -1;
    for (int i = 0; i < NRV_LRU_SLOTS; i++) {
        if (s_lru[i].words) {
            uint32_t end = s_lru[i].base + s_lru[i].words;
            if (end > top)
                top = end;
        } else if (free_idx < 0) {
            free_idx = i;
        }
    }
    if (free_idx < 0 || top + total_words > (uint32_t)wdepth) {
        memset(s_lru, 0, sizeof(s_lru));
        top = 0u;
        free_idx = 0;
    }

    if (mat->pack_buf && hal->vmm_dma_wmem && mat->pack_words >= total_words) {
        hal->vmm_dma_wmem(top, mat->pack_buf, total_words);
        s_caps.vmm_uploads++;
    } else {
        for (int b = 0; b < nb; b++) {
            const uint32_t *pre_blk = mat->pack_buf ? (mat->pack_buf + (size_t)b * (size_t)(kt * n)) : NULL;
            vmm_upload_w_block(hal, mat->data, stride, w4, b, n, mrows, 0, kt, mat->cols,
                               top + (uint32_t)(b * kt * n), pre_blk);
        }
    }

    s_lru[free_idx].ptr = mat->data;
    s_lru[free_idx].rows = mat->rows;
    s_lru[free_idx].cols = mat->cols;
    s_lru[free_idx].stride = stride;
    s_lru[free_idx].w4 = w4;
    s_lru[free_idx].base = top;
    s_lru[free_idx].words = total_words;
    s_lru[free_idx].stamp = ++s_lru_clk;
    return (int)top;
}

static int vmm_matvec_exec(const nrv_sys_hal_t *hal, const nrv_mat_t *mat, int stride,
                           const int8_t *x, const int32_t *bias, int32_t *y, int add_to_y)
{
    int n = s_caps.vmm_n ? (int)s_caps.vmm_n : NRV_VMM_FIXED_N;
    int wdepth = (int)s_caps.vmm_wmem_words;
    int xdepth = (int)s_caps.vmm_xmem_words;
    int w4 = (mat->wbits == 4) ? 1 : 0;
    int mrows = w4 ? ((mat->rows + 1) >> 1) : mat->rows;
    int nb = (mrows + n - 1) / n;
    int kt_total = (mat->cols + 3) >> 2;
    int opt = w4 ? (2 * n) : n;

    if (kt_total == 0 || mat->rows <= 0)
        return 0;

    int32_t tmp[32];  /* 2*N <= 32 channels max per pass (N <= 16) */
    uint32_t total_words = (uint32_t)nb * (uint32_t)kt_total * (uint32_t)n;

    /* Fast path: full matrix fits in WMEM and full vector fits in XMEM -> LRU resident. */
    if (total_words <= (uint32_t)wdepth && kt_total <= xdepth) {
        int base = vmm_lru_find_or_load(hal, mat, stride, nb, kt_total, n, mrows, total_words);
        vmm_upload_x_slice(hal, x, 0, mat->cols);
        for (int b = 0; b < nb; b++) {
            int rin = mrows - n * b;
            if (rin > n)
                rin = n;
            uint32_t row_en = (1u << rin) - 1u;
            int o0 = b * opt;
            int nout = mat->rows - o0;
            if (nout > opt)
                nout = opt;
            if (hal->vmm_run_raw((uint32_t)(base + b * kt_total * n), 0u, (uint32_t)kt_total,
                                 row_en, w4, 1, 1, tmp, nout))
                return -1;
            for (int i = 0; i < nout; i++) {
                int o = o0 + i;
                int32_t base_v = (add_to_y ? y[o] : 0) + (bias ? bias[o] : 0);
                y[o] = base_v + tmp[i];
            }
        }
        return 0;
    }

    /* Streaming / multi-K-slab path: unlimited M and K via WMEM[0..] + XMEM[0..]. */
    memset(s_lru, 0, sizeof(s_lru));   /* streaming reuses WMEM from word 0 */
    int slab_max_kt = wdepth / n;
    if (xdepth < slab_max_kt)
        slab_max_kt = xdepth;
    if (slab_max_kt <= 0)
        return -1;

    if (kt_total <= xdepth) {
        /* Vector fits in XMEM completely: upload x ONCE and step XBASE per K-slab. */
        vmm_upload_x_slice(hal, x, 0, mat->cols);
        for (int b = 0; b < nb; b++) {
            int rin = mrows - n * b;
            if (rin > n)
                rin = n;
            uint32_t row_en = (1u << rin) - 1u;
            int o0 = b * opt;
            int nout = mat->rows - o0;
            if (nout > opt)
                nout = opt;
            for (int k0 = 0; k0 < kt_total; k0 += slab_max_kt) {
                int rem = kt_total - k0;
                int kt_here = rem < slab_max_kt ? rem : slab_max_kt;
                int k_valid = 4 * (k0 + kt_here);
                if (k_valid > mat->cols)
                    k_valid = mat->cols;
                int is_first = (k0 == 0);
                int is_last = (k0 + kt_here >= kt_total);
                vmm_upload_w_block(hal, mat->data, stride, w4, b, n, mrows,
                                   k0, kt_here, k_valid, 0u, NULL);
                if (hal->vmm_run_raw(0u, (uint32_t)k0, (uint32_t)kt_here,
                                     row_en, w4, is_first, 1, is_last ? tmp : NULL, nout))
                    return -1;
            }
            for (int i = 0; i < nout; i++) {
                int o = o0 + i;
                int32_t base_v = (add_to_y ? y[o] : 0) + (bias ? bias[o] : 0);
                y[o] = base_v + tmp[i];
            }
        }
    } else {
        /* Both W and x exceed SRAM: outer K-slab (uploads x once per slab), inner row tiles. */
        if (!add_to_y) {
            for (int r = 0; r < mat->rows; r++)
                y[r] = bias ? bias[r] : 0;
        } else if (bias) {
            for (int r = 0; r < mat->rows; r++)
                y[r] += bias[r];
        }
        for (int k0 = 0; k0 < kt_total; k0 += slab_max_kt) {
            int rem = kt_total - k0;
            int kt_here = rem < slab_max_kt ? rem : slab_max_kt;
            int k_valid = 4 * (k0 + kt_here);
            if (k_valid > mat->cols)
                k_valid = mat->cols;
            vmm_upload_x_slice(hal, x, 4 * k0, k_valid);
            for (int b = 0; b < nb; b++) {
                int rin = mrows - n * b;
                if (rin > n)
                    rin = n;
                uint32_t row_en = (1u << rin) - 1u;
                int o0 = b * opt;
                int nout = mat->rows - o0;
                if (nout > opt)
                    nout = opt;
                vmm_upload_w_block(hal, mat->data, stride, w4, b, n, mrows,
                                   k0, kt_here, k_valid, 0u, NULL);
                if (hal->vmm_run_raw(0u, 0u, (uint32_t)kt_here,
                                     row_en, w4, 1, 1, tmp, nout))
                    return -1;
                for (int i = 0; i < nout; i++)
                    y[o0 + i] += tmp[i];
            }
        }
    }
    return 0;
}

/* ========================================================================= */
/* Unified internal dispatcher                                               */
/* ========================================================================= */

static void apply_bias_add(const int32_t *src, const int32_t *bias, int32_t *y, int rows, int add_to_y)
{
    for (int r = 0; r < rows; r++) {
        int32_t b = bias ? bias[r] : 0;
        y[r] = (add_to_y ? y[r] : 0) + b + src[r];
    }
}

static void dispatch_matvec_strided(const nrv_mat_t *mat, int stride,
                                    const int8_t *x, const int32_t *bias,
                                    int32_t *y, int add_to_y)
{
    if (!mat || !mat->data || !x || !y || mat->rows <= 0 || mat->cols <= 0)
        return;

    nrv_dispatch_t target = nrv_sys_choose(mat->rows, mat->cols, mat->calls_hint, mat->wbits == 4);
    const nrv_sys_hal_t *hal = active_hal();

    if (target == NRV_DISPATCH_VMM && hal->vmm_run_raw && hal->vmm_write_wmem && hal->vmm_write_xmem) {
        if (vmm_matvec_exec(hal, mat, stride, x, bias, y, add_to_y) == 0) {
            s_caps.vmm_calls++;
            return;
        }
    }

    if (target == NRV_DISPATCH_CFU && hal->cfu_matvec) {
        int32_t buf[32];
        if (add_to_y || bias) {
            for (int r0 = 0; r0 < mat->rows; r0 += 32) {
                int n = mat->rows - r0;
                if (n > 32)
                    n = 32;
                const void *wp = (mat->wbits == 4)
                    ? (const void *)((const uint8_t *)mat->data + (size_t)(r0 >> 1) * (size_t)stride)
                    : (const void *)((const int8_t *)mat->data + (size_t)r0 * (size_t)stride);
                hal->cfu_matvec(wp, stride, x, buf, n, mat->cols, mat->wbits, mat->calls_hint);
                apply_bias_add(buf, bias ? (bias + r0) : NULL, y + r0, n, add_to_y);
            }
        } else {
            hal->cfu_matvec(mat->data, stride, x, y, mat->rows, mat->cols, mat->wbits, mat->calls_hint);
        }
        s_caps.cfu_calls++;
        return;
    }

    if (target == NRV_DISPATCH_LEGACY_NPU && hal->legacy_matvec && mat->wbits == 8) {
        if (add_to_y) {
            for (int r0 = 0; r0 < mat->rows; r0 += 32) {
                int32_t buf[32];
                int n = mat->rows - r0;
                if (n > 32)
                    n = 32;
                if (hal->legacy_matvec((const int8_t *)mat->data + (size_t)r0 * (size_t)stride,
                                       stride, x, NULL, buf, n, mat->cols) != 0)
                    goto cpu_fallback;
                apply_bias_add(buf, bias ? (bias + r0) : NULL, y + r0, n, 1);
            }
        } else if (hal->legacy_matvec((const int8_t *)mat->data, stride, x, bias, y,
                                      mat->rows, mat->cols) != 0) {
            goto cpu_fallback;
        }
        s_caps.legacy_calls++;
        return;
    }

cpu_fallback:
    cpu_matvec_strided(mat->data, stride, x, bias, y, mat->rows, mat->cols, mat->wbits, add_to_y);
    s_caps.cpu_calls++;
}

void nrv_matvec_mat(const nrv_mat_t *W, const int8_t *x, const int32_t *bias, int32_t *y)
{
    if (!W)
        return;
    dispatch_matvec_strided(W, W->cols, x, bias, y, 0);
}

void nrv_matvec_i8(const int8_t *W, const int8_t *x, const int32_t *bias,
                   int32_t *y, int rows, int cols, int calls_hint)
{
    nrv_mat_t m = nrv_mat_bind(W, rows, cols, calls_hint);
    nrv_matvec_mat(&m, x, bias, y);
}

void nrv_gemv_q8(const nrv_mat_t *W, const int8_t *x, const int32_t *bias,
                 int8_t *y, int rshift, int32_t out_min, int32_t out_max)
{
    if (!W || !y || W->rows <= 0)
        return;
    int32_t buf[32];
    int n = s_caps.vmm_n ? (int)s_caps.vmm_n : NRV_VMM_FIXED_N;
    for (int r0 = 0; r0 < W->rows; r0 += 32) {
        int chunk = W->rows - r0;
        if (chunk > 32)
            chunk = 32;
        nrv_mat_t sub = *W;
        sub.rows = chunk;
        sub.data = (W->wbits == 4)
            ? (const void *)((const uint8_t *)W->data + (size_t)(r0 >> 1) * (size_t)W->cols)
            : (const void *)((const int8_t *)W->data + (size_t)r0 * (size_t)W->cols);
        if (sub.pack_buf && W->wbits == 8) {
            int kt = (W->cols + 3) >> 2;
            sub.pack_buf = W->pack_buf + (size_t)(r0 / n) * (size_t)(kt * n);
            sub.pack_words = W->pack_words - (size_t)(sub.pack_buf - W->pack_buf);
        } else {
            sub.pack_buf = NULL;
        }
        dispatch_matvec_strided(&sub, W->cols, x, bias ? (bias + r0) : NULL, buf, 0);
        for (int i = 0; i < chunk; i++)
            y[r0 + i] = quant_clamp_s8(buf[i], rshift, out_min, out_max);
    }
}

/* ========================================================================= */
/* General Batched GEMM (2D Weight-Stationary Blocking across N columns)     */
/* ========================================================================= */

static void gemm_init_bias(int M, int N, const int32_t *bias_m, int32_t *C, int ldc)
{
    for (int m = 0; m < M; m++) {
        int32_t b = bias_m ? bias_m[m] : 0;
        int32_t *cr = C + (size_t)m * (size_t)ldc;
        for (int n = 0; n < N; n++)
            cr[n] = b;
    }
}

void nrv_gemm_i8(int M, int N, int K,
                 const int8_t *A, int lda,
                 const int8_t *B, int ldb,
                 const int32_t *bias_m,
                 int32_t *C, int ldc)
{
    if (M <= 0 || N <= 0 || K <= 0 || !A || !B || !C)
        return;

    nrv_dispatch_t target = nrv_sys_choose(M, K, N, 0);
    if (target == NRV_DISPATCH_CPU) {
        gemm_init_bias(M, N, bias_m, C, ldc);
        for (int m = 0; m < M; m++) {
            const int8_t *ar = A + (size_t)m * (size_t)lda;
            int32_t *cr = C + (size_t)m * (size_t)ldc;
            for (int k = 0; k < K; k++) {
                int32_t av = (int32_t)ar[k];
                const int8_t *br = B + (size_t)k * (size_t)ldb;
                for (int n = 0; n < N; n++)
                    cr[n] += av * (int32_t)br[n];
            }
        }
        s_caps.cpu_calls += (uint32_t)N;
        return;
    }

    const nrv_sys_hal_t *hal = active_hal();
    gemm_init_bias(M, N, bias_m, C, ldc);

    /* Choose (bm, bk) sub-tiles of A that stay resident inside WMEM/WBUF across all N columns. */
    int n_arr = s_caps.vmm_n ? (int)s_caps.vmm_n : NRV_VMM_FIXED_N;
    int sram_words = (target == NRV_DISPATCH_VMM && s_caps.has_vmm)
        ? (int)s_caps.vmm_wmem_words
        : (s_caps.has_cfu ? (int)s_caps.cfu_wbuf_words : 64);
    int k_cap = NRV_K_SLAB_ELEMS;
    if (target == NRV_DISPATCH_VMM && s_caps.has_vmm && (int)s_caps.vmm_xmem_words * 4 < k_cap)
        k_cap = (int)s_caps.vmm_xmem_words * 4;

    int8_t  xcol[NRV_K_SLAB_ELEMS];
    int32_t c_acc[32];

    for (int k0 = 0; k0 < K; k0 += k_cap) {
        int bk = K - k0;
        if (bk > k_cap)
            bk = k_cap;
        int kt_bk = (bk + 3) >> 2;
        int max_rows = (sram_words / (kt_bk * n_arr)) * n_arr;
        if (max_rows < n_arr)
            max_rows = n_arr;
        if (max_rows > 32)
            max_rows = 32;

        for (int m0 = 0; m0 < M; m0 += max_rows) {
            int bm = M - m0;
            if (bm > max_rows)
                bm = max_rows;
            nrv_mat_t tile = nrv_mat_bind(A + (size_t)m0 * (size_t)lda + k0, bm, bk, N);
            (void)hal;
            for (int n = 0; n < N; n++) {
                for (int k = 0; k < bk; k++)
                    xcol[k] = B[(size_t)(k0 + k) * (size_t)ldb + n];
                memset(c_acc, 0, (size_t)bm * sizeof(int32_t));
                dispatch_matvec_strided(&tile, lda, xcol, NULL, c_acc, 0);
                for (int m = 0; m < bm; m++)
                    C[(size_t)(m0 + m) * (size_t)ldc + n] += c_acc[m];
            }
        }
    }
}

void nrv_gemm_q8(int M, int N, int K,
                 const int8_t *A, int lda,
                 const int8_t *B, int ldb,
                 const int32_t *bias_m,
                 int8_t *C, int ldc,
                 int rshift, int32_t out_min, int32_t out_max)
{
    if (M <= 0 || N <= 0 || K <= 0 || !A || !B || !C)
        return;

    int32_t blk[16 * 8];
    for (int m0 = 0; m0 < M; m0 += 16) {
        int bm = M - m0;
        if (bm > 16)
            bm = 16;
        for (int n0 = 0; n0 < N; n0 += 8) {
            int bn = N - n0;
            if (bn > 8)
                bn = 8;
            nrv_gemm_i8(bm, bn, K,
                        A + (size_t)m0 * (size_t)lda, lda,
                        B + n0, ldb,
                        bias_m ? (bias_m + m0) : NULL,
                        blk, bn);
            for (int m = 0; m < bm; m++)
                for (int n = 0; n < bn; n++)
                    C[(size_t)(m0 + m) * (size_t)ldc + (n0 + n)] =
                        quant_clamp_s8(blk[m * bn + n], rshift, out_min, out_max);
        }
    }
}

/* ========================================================================= */
/* DSP & Spatial Workloads (Causal FIR, 1D Correlation, 2D Convolution)      */
/* ========================================================================= */

static void fir_exec(const int8_t *x, int x_len,
                     const int8_t *taps_ch_first, int n_ch, int n_taps,
                     const int32_t *bias, int32_t *y32, int8_t *y8, int rshift)
{
    if (!x || !taps_ch_first || (!y32 && !y8) || x_len <= 0 || n_ch <= 0 || n_taps <= 0)
        return;

    if (nrv_sys_choose(n_ch, n_taps, x_len, 0) == NRV_DISPATCH_CPU) {
        for (int ch = 0; ch < n_ch; ch++) {
            const int8_t *h = taps_ch_first + (size_t)ch * (size_t)n_taps;
            int32_t b = bias ? bias[ch] : 0;
            for (int t = 0; t < x_len; t++) {
                int32_t acc = b;
                int klim = t + 1 < n_taps ? t + 1 : n_taps;
                for (int k = 0; k < klim; k++)
                    acc += (int32_t)h[k] * (int32_t)x[t - k];
                size_t idx = (size_t)ch * (size_t)x_len + (size_t)t;
                if (y32)
                    y32[idx] = acc;
                else
                    y8[idx] = quant_clamp_s8(acc, rshift, -128, 127);
            }
        }
        s_caps.cpu_calls += (uint32_t)x_len;
        return;
    }

    int8_t  xtap[NRV_K_SLAB_ELEMS];
    int32_t ycol[32];

    if (y32) {
        for (int ch = 0; ch < n_ch; ch++) {
            int32_t b = bias ? bias[ch] : 0;
            int32_t *yo = y32 + (size_t)ch * (size_t)x_len;
            for (int t = 0; t < x_len; t++)
                yo[t] = b;
        }
        for (int ch0 = 0; ch0 < n_ch; ch0 += 32) {
            int bm = n_ch - ch0;
            if (bm > 32)
                bm = 32;
            for (int k0 = 0; k0 < n_taps; k0 += NRV_K_SLAB_ELEMS) {
                int bk = n_taps - k0;
                if (bk > NRV_K_SLAB_ELEMS)
                    bk = NRV_K_SLAB_ELEMS;
                nrv_mat_t sub = nrv_mat_bind(taps_ch_first + (size_t)ch0 * (size_t)n_taps + k0,
                                             bm, bk, x_len);
                for (int t = 0; t < x_len; t++) {
                    for (int k = 0; k < bk; k++) {
                        int xi = t - (k0 + k);
                        xtap[k] = (xi >= 0) ? x[xi] : 0;
                    }
                    dispatch_matvec_strided(&sub, n_taps, xtap, NULL, ycol, 0);
                    for (int m = 0; m < bm; m++)
                        y32[(size_t)(ch0 + m) * (size_t)x_len + t] += ycol[m];
                }
            }
        }
        return;
    }

    /* INT8 FIR: keep output accumulators in a bounded 16x8 block across K-slabs */
    int32_t blk[16 * 8];
    for (int ch0 = 0; ch0 < n_ch; ch0 += 16) {
        int bm = n_ch - ch0;
        if (bm > 16)
            bm = 16;
        for (int t0 = 0; t0 < x_len; t0 += 8) {
            int bt = x_len - t0;
            if (bt > 8)
                bt = 8;
            for (int m = 0; m < bm; m++) {
                int32_t b = bias ? bias[ch0 + m] : 0;
                for (int j = 0; j < bt; j++)
                    blk[m * bt + j] = b;
            }
            for (int k0 = 0; k0 < n_taps; k0 += NRV_K_SLAB_ELEMS) {
                int bk = n_taps - k0;
                if (bk > NRV_K_SLAB_ELEMS)
                    bk = NRV_K_SLAB_ELEMS;
                nrv_mat_t sub = nrv_mat_bind(taps_ch_first + (size_t)ch0 * (size_t)n_taps + k0,
                                             bm, bk, bt);
                for (int j = 0; j < bt; j++) {
                    for (int k = 0; k < bk; k++) {
                        int xi = (t0 + j) - (k0 + k);
                        xtap[k] = (xi >= 0) ? x[xi] : 0;
                    }
                    dispatch_matvec_strided(&sub, n_taps, xtap, NULL, ycol, 0);
                    for (int m = 0; m < bm; m++)
                        blk[m * bt + j] += ycol[m];
                }
            }
            for (int m = 0; m < bm; m++)
                for (int j = 0; j < bt; j++)
                    y8[(size_t)(ch0 + m) * (size_t)x_len + (t0 + j)] =
                        quant_clamp_s8(blk[m * bt + j], rshift, -128, 127);
        }
    }
}

void nrv_fir_i32(const int8_t *x, int x_len,
                 const int8_t *taps_ch_first, int n_ch, int n_taps,
                 const int32_t *bias, int32_t *y_ch_first)
{
    fir_exec(x, x_len, taps_ch_first, n_ch, n_taps, bias, y_ch_first, NULL, 0);
}

void nrv_fir_i8(const int8_t *x, int x_len,
                const int8_t *taps_ch_first, int n_ch, int n_taps,
                const int32_t *bias, int8_t *y_ch_first, int rshift)
{
    fir_exec(x, x_len, taps_ch_first, n_ch, n_taps, bias, NULL, y_ch_first, rshift);
}

void nrv_corr1d_i32(const int8_t *sig, int sig_len,
                    const int8_t *tmpl, int n_tmpl, int tmpl_len,
                    int32_t *out)
{
    if (!sig || !tmpl || !out || sig_len < tmpl_len || n_tmpl <= 0 || tmpl_len <= 0)
        return;
    int out_len = sig_len - tmpl_len + 1;
    nrv_mat_t W = nrv_mat_bind(tmpl, n_tmpl, tmpl_len, out_len);
    for (int m = 0; m < n_tmpl; m++)
        for (int s = 0; s < out_len; s++)
            out[(size_t)m * (size_t)out_len + s] = 0;

    if (n_tmpl <= 32) {
        int32_t ycol[32];
        for (int s = 0; s < out_len; s++) {
            dispatch_matvec_strided(&W, tmpl_len, sig + s, NULL, ycol, 0);
            for (int m = 0; m < n_tmpl; m++)
                out[(size_t)m * (size_t)out_len + s] = ycol[m];
        }
        return;
    }

    for (int m0 = 0; m0 < n_tmpl; m0 += 32) {
        int bm = n_tmpl - m0;
        if (bm > 32)
            bm = 32;
        nrv_mat_t sub = nrv_mat_bind(tmpl + (size_t)m0 * (size_t)tmpl_len, bm, tmpl_len, out_len);
        int32_t ycol[32];
        for (int s = 0; s < out_len; s++) {
            dispatch_matvec_strided(&sub, tmpl_len, sig + s, NULL, ycol, 0);
            for (int m = 0; m < bm; m++)
                out[(size_t)(m0 + m) * (size_t)out_len + s] = ycol[m];
        }
    }
}

static void fill_conv2d_slab(const int8_t *x, const nrv_conv2d_spec_t *s,
                             int oy, int ox, int k0, int bk, int8_t *dst)
{
    int kw_c = s->k_w * s->in_c;
    for (int i = 0; i < bk; i++) {
        int idx = k0 + i;
        int ky = idx / kw_c;
        int rem = idx - ky * kw_c;
        int kx = rem / s->in_c;
        int c  = rem - kx * s->in_c;
        int iy = oy * s->s_h - s->pad_h + ky;
        int ix = ox * s->s_w - s->pad_w + kx;
        if (iy < 0 || iy >= s->in_h || ix < 0 || ix >= s->in_w)
            dst[i] = 0;
        else
            dst[i] = x[((size_t)iy * (size_t)s->in_w + (size_t)ix) * (size_t)s->in_c + c];
    }
}

static void conv2d_exec(const int8_t *x, const nrv_conv2d_spec_t *s,
                        const int8_t *W_ohwi, const int32_t *bias,
                        int32_t *y32, int8_t *y8,
                        int rshift, int32_t out_min, int32_t out_max)
{
    if (!x || !s || !W_ohwi || s->in_h <= 0 || s->in_w <= 0 || s->in_c <= 0 ||
        s->out_c <= 0 || s->k_h <= 0 || s->k_w <= 0 || s->s_h <= 0 || s->s_w <= 0)
        return;

    int oh = (s->in_h + 2 * s->pad_h - s->k_h) / s->s_h + 1;
    int ow = (s->in_w + 2 * s->pad_w - s->k_w) / s->s_w + 1;
    if (oh <= 0 || ow <= 0)
        return;

    int K = s->k_h * s->k_w * s->in_c;
    int n_pix = oh * ow;
    int8_t col[NRV_IM2COL_STACK];
    int zero_copy_1x1 = (s->k_h == 1 && s->k_w == 1 && s->pad_h == 0 && s->pad_w == 0);
    int32_t tmp32[32];

    for (int oy = 0; oy < oh; oy++) {
        for (int ox = 0; ox < ow; ox++) {
            size_t pix = (size_t)oy * (size_t)ow + (size_t)ox;
            size_t yoff = pix * (size_t)s->out_c;
            if (K <= NRV_IM2COL_STACK) {
                const int8_t *xp;
                if (zero_copy_1x1) {
                    xp = x + ((size_t)(oy * s->s_h) * (size_t)s->in_w + (size_t)(ox * s->s_w)) * (size_t)s->in_c;
                } else {
                    fill_conv2d_slab(x, s, oy, ox, 0, K, col);
                    xp = col;
                }
                nrv_mat_t W = nrv_mat_bind(W_ohwi, s->out_c, K, n_pix);
                if (y32) {
                    nrv_matvec_mat(&W, xp, bias, y32 + yoff);
                } else {
                    nrv_gemv_q8(&W, xp, bias, y8 + yoff, rshift, out_min, out_max);
                }
            } else {
                for (int oc0 = 0; oc0 < s->out_c; oc0 += 32) {
                    int bm = s->out_c - oc0;
                    if (bm > 32)
                        bm = 32;
                    int32_t *acc_dst = y32 ? (y32 + yoff + oc0) : tmp32;
                    for (int m = 0; m < bm; m++)
                        acc_dst[m] = bias ? bias[oc0 + m] : 0;
                    for (int k0 = 0; k0 < K; k0 += NRV_IM2COL_STACK) {
                        int bk = K - k0;
                        if (bk > NRV_IM2COL_STACK)
                            bk = NRV_IM2COL_STACK;
                        fill_conv2d_slab(x, s, oy, ox, k0, bk, col);
                        nrv_mat_t sub = nrv_mat_bind(W_ohwi + (size_t)oc0 * (size_t)K + k0, bm, bk, n_pix);
                        dispatch_matvec_strided(&sub, K, col, NULL, acc_dst, 1);
                    }
                    if (y8) {
                        for (int m = 0; m < bm; m++)
                            y8[yoff + oc0 + m] = quant_clamp_s8(acc_dst[m], rshift, out_min, out_max);
                    }
                }
            }
        }
    }
}

void nrv_conv2d_raw_i32(const int8_t *x, const nrv_conv2d_spec_t *spec,
                        const int8_t *W_ohwi, const int32_t *bias, int32_t *y)
{
    conv2d_exec(x, spec, W_ohwi, bias, y, NULL, 0, -128, 127);
}

void nrv_conv2d_raw_i8(const int8_t *x, const nrv_conv2d_spec_t *spec,
                       const int8_t *W_ohwi, const int32_t *bias, int8_t *y,
                       int rshift, int32_t out_min, int32_t out_max)
{
    conv2d_exec(x, spec, W_ohwi, bias, NULL, y, rshift, out_min, out_max);
}
