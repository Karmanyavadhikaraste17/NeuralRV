/**
 * backend_vmm.c - nrv_nn bit-plane backend on the NPU v2.1 (CONTRACTS.md 6 hook).
 *
 * Compiled into always_on_vibration only when APP_VMM=1 (make ... CASCADE=1 VMM=1, SoC
 * built with NRV_NPU_V2). Strong definition of nrv_backend_matvec_bp(): every packed
 * 4-bit plane matvec (bit-plane cheap pass = hi plane, escalation = lo plane, packed
 * INT4 layers) runs as a v2.1 BP job with THRESH = 0 (cheap pass only, decision EXIT):
 * ACC[c] = 16 * sum_k plane[c][k] * x[k], so acc = ACC >> 4 exactly. Weights are
 * re-packed into the BP layout and uploaded once per (weights, rows) pair - a conv
 * calls the hook once per output pixel with the same weights, so only x moves per call.
 * Shapes the accelerator cannot take (more rows than PD, more weight words than WMEM)
 * fall back to portable C. nrv_backend_matvec_s8 (INT8 layers) stays on the CPU.
 *
 * The cascade DECISION itself stays in the generated model (software margin on the
 * final logits): the model is one C function, so the last layer cannot yet be handed
 * to the hardware decision unit.
 * TODO(B/A): a split model API (run_cheap / run_escalate) would let the final FC run
 * as ONE BP job with CTRL.AUTO_ESC + ENERGY_LEVEL/SKIP_LEVEL and read DECISION
 * (see sdk/examples/vmm_adaptive_demo part 2 for that flow, verified bit-exact).
 */
#if APP_VMM
#include <string.h>
#include "nrv_nn.h"
#include "nrv_vmm.h"

#define WMEM_WORDS 256u
#define XMEM_WORDS 256u

uint32_t app_vmm_jobs, app_vmm_fallbacks, app_vmm_uploads, app_vmm_checked, app_vmm_mismatch, app_vmm_cycles;
int app_vmm_verify = 16;          /* first N offloaded calls are cross-checked against C */

static const uint8_t *s_w[2];     /* two cached planes in WMEM (words 0.. and 128..) */
static int s_rows[2], s_cols[2], s_lru;
static uint32_t s_pd;
static uint32_t s_wbuf[WMEM_WORDS];
static uint32_t s_xbuf[XMEM_WORDS];

static inline int32_t nib_lo(uint8_t b) { return (int32_t)((int8_t)(uint8_t)(b << 4) >> 4); }
static inline int32_t nib_hi(uint8_t b) { return (int32_t)((int8_t)b >> 4); }

static void packed_c(const uint8_t *P, const int8_t *x, int32_t *acc, int rows, int cols)
{
    for (int r = 0; r < rows; r += 2) {
        const uint8_t *pr = P + (size_t)(r >> 1) * cols;
        int32_t a0 = 0, a1 = 0;
        for (int c = 0; c < cols; c++) { a0 += nib_lo(pr[c]) * x[c]; a1 += nib_hi(pr[c]) * x[c]; }
        acc[r] = a0;
        if (r + 1 < rows) acc[r + 1] = a1;
    }
}

/* BP layout with K padded to Kp (zero nibbles), see nrv_vmm_pack_bp_plane() */
static void pack_padded(uint32_t *dst, const uint8_t *P, int C, int K, int Kp)
{
    int T = (C + 7) / 8, KT = Kp / 4, pairs = (C + 1) / 2;
    for (int t = 0; t < T; t++)
        for (int kt = 0; kt < KT; kt++)
            for (int r = 0; r < 4; r++) {
                int p = 4 * t + r;
                uint32_t w = 0;
                for (int j = 0; j < 4; j++) {
                    int k = 4 * kt + j;
                    if (p < pairs && k < K) w |= (uint32_t)P[p * K + k] << (8 * j);
                }
                dst[(t * KT + kt) * 4 + r] = w;
            }
}

static int plane_on_vmm(const uint8_t *P, const int8_t *x, int32_t *acc, int rows, int cols)
{
    int Kp = (cols + 3) & ~3;
    uint32_t words = nrv_vmm_bp_plane_words(rows, Kp);
    if (!s_pd && !nrv_vmm_bp_supported(&s_pd)) s_pd = 0xFFFF0000u;   /* no BP: never offload */
    if (rows > (int)(s_pd & 0xFFFFu) || words > WMEM_WORDS || (uint32_t)(Kp / 4) > XMEM_WORDS)
        return -1;
    int slot = -1;
    for (int i = 0; i < 2; i++)
        if (P == s_w[i] && rows == s_rows[i] && cols == s_cols[i] && (i == 0 || words <= 128u)) slot = i;
    if (slot < 0) {
        slot = (words <= 128u) ? s_lru : 0;
        if (words > 128u) s_w[1] = 0;                /* big plane overlaps slot 1 */
        pack_padded(s_wbuf, P, rows, cols, Kp);
        nrv_vmm_write_wmem(slot ? 128u : 0u, s_wbuf, words);
        s_w[slot] = P; s_rows[slot] = rows; s_cols[slot] = cols;
        app_vmm_uploads++;
    }
    s_lru = slot ^ 1;
    int8_t xp[4];
    for (int kt = 0; kt < Kp / 4; kt++) {          /* pack x, zero padded */
        for (int j = 0; j < 4; j++) { int k = 4 * kt + j; xp[j] = k < cols ? x[k] : 0; }
        s_xbuf[kt] = (uint32_t)(uint8_t)xp[0] | (uint32_t)(uint8_t)xp[1] << 8 |
                     (uint32_t)(uint8_t)xp[2] << 16 | (uint32_t)(uint8_t)xp[3] << 24;
    }
    nrv_vmm_write_xmem(0, s_xbuf, (size_t)Kp / 4);
    nrv_vmm_bp_job_t job;
    memset(&job, 0, sizeof job);
    job.kt = (uint32_t)Kp / 4; job.wbase_hi = slot ? 128u : 0u; job.wbase_lo = job.wbase_hi; job.nout = (uint32_t)rows;
    job.threshold = 0;                              /* cheap pass only (EXIT) */
    job.zskip = 1;
    nrv_vmm_bp_result_t r;
    if (nrv_vmm_bp_run(&job, &r))
        return -1;
    app_vmm_cycles += r.seq_cycles;
    for (int c = 0; c < rows; c++)
        acc[c] = (int32_t)NRV_VMM_REG(NRV_ACC(c)) >> 4;
    app_vmm_jobs++;
    if (app_vmm_verify > 0) {
        int32_t ref[32];
        app_vmm_verify--;
        app_vmm_checked++;
        packed_c(P, x, ref, rows, cols);
        for (int c = 0; c < rows; c++)
            if (ref[c] != acc[c]) { app_vmm_mismatch++; break; }
    }
    return 0;
}

static void one_plane(const uint8_t *P, const int8_t *x, int32_t *acc, int rows, int cols)
{
    if (plane_on_vmm(P, x, acc, rows, cols)) {
        app_vmm_fallbacks++;
        packed_c(P, x, acc, rows, cols);
    }
}

void nrv_backend_matvec_bp(const uint8_t *Whi_packed, const uint8_t *Wlo_packed, const int8_t *x,
                           int32_t *acc_hi, int32_t *acc_lo, int rows, int cols, int do_lo)
{
    one_plane(Whi_packed, x, acc_hi, rows, cols);
    if (do_lo)
        one_plane(Wlo_packed, x, acc_lo, rows, cols);
}
#endif
