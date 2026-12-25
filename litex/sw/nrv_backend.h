/*
 * nrv_backend.h -- NeuralRV NN backend hooks (CONTRACTS.md section 6) and the three
 * coupling-specific implementations on the LiteX nrv_soc (litex/nrv_soc.py):
 *
 *   SW     : portable C (identical to the weak default in sw/nrv_nn)          backend_sw.c
 *   TIGHT  : npu_v2 CFU (custom-0 instructions, VexRiscv CfuPlugin)           backend_cfu.c
 *   LOOSE  : npu_v2 nrv_vmm_axil on the bus (programmed I/O or LiteX DMA)     backend_vmm_bus.c
 *   HYBRID : per-call choice from the layer shape                             backend_hybrid.c
 *
 * Exactly one file provides the strong nrv_backend_matvec_s8/_bp, selected at compile time:
 *   -DNRV_BACKEND_CFU | -DNRV_BACKEND_VMM_BUS | -DNRV_BACKEND_HYBRID   (none: nrv_nn weak default)
 * The benchmark (litex/sw/coupling_bench) calls the per-coupling functions directly.
 *
 * Semantics (CONTRACTS.md 6):
 *   nrv_backend_matvec_s8: acc[r] = sum_{c<cols} W[r*cols+c] * x[c]     (raw int32, overwrite)
 *   nrv_backend_matvec_bp: bit-plane (CONTRACTS.md 5). Whi/Wlo are packed two signed nibbles
 *       per byte, byte [p*cols + c] = (plane[2p+1][c] & 0xF) << 4 | (plane[2p][c] & 0xF).
 *       acc_hi[r] = sum hi[r][c]*x[c]; if do_lo, acc_lo[r] = sum lo[r][c]*x[c].
 *       (Rows are padded to an even count in the packed arrays: rows_p = (rows+1)/2 bytes-rows.)
 */
#ifndef NRV_BACKEND_H
#define NRV_BACKEND_H
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* ---- the CONTRACTS.md section 6 hooks ---- */
void nrv_backend_matvec_s8(const int8_t *W, const int8_t *x, int32_t *acc, int rows, int cols);
void nrv_backend_matvec_bp(const uint8_t *Whi_packed, const uint8_t *Wlo_packed, const int8_t *x,
                           int32_t *acc_hi, int32_t *acc_lo, int rows, int cols, int do_lo);

/* ---- SW (portable reference, -O2) ---- */
void nrv_sw_matvec_s8(const int8_t *W, const int8_t *x, int32_t *acc, int rows, int cols);
void nrv_sw_matvec_bp(const uint8_t *Whi, const uint8_t *Wlo, const int8_t *x,
                      int32_t *acc_hi, int32_t *acc_lo, int rows, int cols, int do_lo);

/* ---- TIGHT: CFU ----
 * nrv_cfu_matvec_s8      : streams W from memory, 1 x lw + 1 w lw + 1 cfu per 4 MACs
 * nrv_cfu_matvec_s8_buf  : W kept in the CFU weight buffer (WBUF, 256 words) when it fits and
 *                          the same W is called again (conv / im2col); falls back to streaming.
 * nrv_cfu_matvec_bp      : MAC4_W4 on packed nibble pairs (2 output rows per instruction). */
void nrv_cfu_init(void);
void nrv_cfu_matvec_s8(const int8_t *W, const int8_t *x, int32_t *acc, int rows, int cols);
void nrv_cfu_matvec_s8_buf(const int8_t *W, const int8_t *x, int32_t *acc, int rows, int cols);
void nrv_cfu_matvec_bp(const uint8_t *Whi, const uint8_t *Wlo, const int8_t *x,
                       int32_t *acc_hi, int32_t *acc_lo, int rows, int cols, int do_lo);
void nrv_cfu_invalidate(void);          /* forget WBUF contents (cold start) */
int  nrv_cfu_wbuf_words(void);

/* ---- LOOSE: VMM on the bus ----
 * mode NRV_VMM_PIO     : W uploaded by CPU stores on every call
 * mode NRV_VMM_RESIDENT: W uploaded once, kept in the VMM's WMEM while the same (W,rows,cols) is
 *                        called again (needs rows*ceil(cols/4) words <= WMEM words)
 * mode NRV_VMM_DMA     : like RESIDENT, but the upload is done by the LiteX DMA from a
 *                        pre-packed (tile-layout) copy prepared once with nrv_vmm_prepack().   */
enum { NRV_VMM_PIO = 0, NRV_VMM_RESIDENT = 1, NRV_VMM_DMA = 2 };
int  nrv_vmm_init(void);                /* returns 1 if the VMM answered with ID "NRV2" */
void nrv_vmm_set_mode(int mode);
void nrv_vmm_matvec_s8(const int8_t *W, const int8_t *x, int32_t *acc, int rows, int cols);
void nrv_vmm_matvec_bp(const uint8_t *Whi, const uint8_t *Wlo, const int8_t *x,
                       int32_t *acc_hi, int32_t *acc_lo, int rows, int cols, int do_lo);
void nrv_vmm_invalidate(void);
/* DMA mode: tile-layout copy of W (what a compiler would emit offline). dst must hold
 * nrv_vmm_prepack_words(rows, cols) words. Registered for W so matvec finds it. */
int  nrv_vmm_prepack_words(int rows, int cols);
void nrv_vmm_prepack(const int8_t *W, int rows, int cols, uint32_t *dst);
uint32_t nrv_vmm_last_upload_words(void);

/* ---- HYBRID policy ---- */
enum { NRV_CPL_SW = 0, NRV_CPL_TIGHT = 1, NRV_CPL_TIGHT_BUF = 2, NRV_CPL_LOOSE_PIO = 3,
       NRV_CPL_LOOSE_RES = 4, NRV_CPL_LOOSE_DMA = 5, NRV_CPL_N = 6 };
/* calls_same_w: how many consecutive calls will use the same W (1 = FC, positions = conv). */
int  nrv_hybrid_choose(int rows, int cols, int calls_same_w);
int  nrv_hybrid_choose_bp(int rows, int cols, int calls_same_w);   /* bit-plane / packed int4 weights */
void nrv_hybrid_set_hint(int calls_same_w);     /* set by the layer code before a layer */
void nrv_hybrid_matvec_s8(const int8_t *W, const int8_t *x, int32_t *acc, int rows, int cols);
extern const char *const nrv_cpl_name[NRV_CPL_N];

#ifdef __cplusplus
}
#endif
#endif
