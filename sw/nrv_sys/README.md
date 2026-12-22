# `sw/nrv_sys` — Zero-RTL Self-Adapting C Systolic Runtime

`nrv_sys` gives C programmers a single, portable C99 compute API (`nrv_sys.h`) that maps ordinary C workloads—general **GEMM / GEMV**, **1D causal FIR filter banks**, **1D matched correlation**, **2D spatial convolutions**, and **neural networks** (via `nrv_sys_nn_bridge.c`)—onto NeuralRV's systolic hardware without exposing registers, AXI addresses, tile layouts, or `#ifdef` platform switches.

## Design Guarantees (`G1`–`G6`)

Every kernel and backend path adheres to six formal contracts verified on every build:

- **`G1` Mod-$2^{32}$ exactness:** Hardware and scalar C fallback produce bit-identical wrapping `int32_t` results via unsigned `uint32_t` accumulation (zero C99 signed-overflow UB).
- **`G2` Strict SRAM bounds:** No hardware write or job ever exceeds probed `WMEM` / `XMEM` capacity or wraps `XBASE`; oversized tiles automatically slab across `K` or fall back safely to CPU.
- **`G3` Zero `malloc`:** All scratch packing runs inside a caller-provided stack-discipline arena (`cfg->arena`) or a fixed static buffer (`512` words = `2048 B` default).
- **`G4` Single-owner hardware:** Execution runs serially with explicit `NRV_CTRL_CLEAR_ACC` / `WMEM` ownership tracking.
- **`G5` No pointer-identity aliasing hazard:** Weights default to `NRV_W_MUTABLE` (or explicit `nrv_gemm_plan(..., NRV_W_CONST)` keyed by `plan_id`), preventing stale `WMEM`/`WBUF` hits when a user overwrites the same buffer between calls.
- **`G6` Explicit precision (`NRV_PREC_*`):** `NRV_PREC_EXACT` preserves full INT8 weights; `NRV_PREC_ALLOW_BP` and `NRV_PREC_REQUIRE_BP` scan every weight against `|w| <= 119` before splitting exact hi/lo 4-bit planes; `NRV_PREC_PACKED4` explicitly selects dense 2×4-bit nibble weights.

## Scheduling & Algorithm Upgrades

1. **Two-phase `nrv_gemm_plan` / `nrv_gemm_run` / `nrv_gemm_release`:** Validates precision once, builds equalized $K$-slabs ($S$, `ks_peak`), multi-column `XMEM` batching (`cb`), and multi-block `WMEM` batching (`bpr`), then amortizes layout across `nrv_gemm_run` calls.
2. **SRAM-aware stationary & in-core selector:** Compares W-stationary vs X-stationary traffic per slab and reserves in-core `CLEAR_ACC=0` strictly for shapes where it reduces reads (`S > 1 && N == 1 && nb == 1`, non-`W4`).
3. **Calibrated hardware cost model (`nrv_cost_t`, `nrv_stats_t`):** `nrv_sys_calibrate()` measures scalar CPU, tight CFU (`WBUF` vs ragged), and loose VMM (`PIO`/`DMA` + per-job) costs when a cycle counter is configured, and `NRV_F_TRACE` records actual vs predicted cycles, word traffic, job counts, and fallbacks.
4. **Zero-copy Banded-Toeplitz 1D DSP:** `nrv_corr1d_i8` and `nrv_fir_i8` pack signal chunks into `XMEM` once and step `XBASE` by `stride * C` words across 4 output pixels per pass, avoiding `im2col` duplication.

## Files

- [`nrv_sys.h`](nrv_sys.h) — Public zero-RTL C99 API (`nrv_sys_init`, `nrv_sys_calibrate`, `nrv_gemm_plan`, `nrv_gemm_run`, `nrv_gemm_i8`, `nrv_gemv_i8`, `nrv_corr1d_i8`, `nrv_fir_i8`, `nrv_conv2d_raw_i8`, cost/stats & optional mock HAL)
- [`nrv_sys.c`](nrv_sys.c) — Portable runtime (Own SoC NPU v2.1 / Legacy NPU, LiteX CFU + Bus VMM + DMA, CPU fallback)
- [`nrv_sys_nn_bridge.c`](nrv_sys_nn_bridge.c) — Drop-in `CONTRACTS.md §6` hooks (`nrv_backend_matvec_s8`, `nrv_backend_matvec_bp`) wired safely through `nrv_sys` without clobbering caller initialization
- [`tests/test_nrv_sys.py`](tests/test_nrv_sys.py) & [`tests/test_nrv_sys_host.c`](tests/test_nrv_sys_host.c) — Multi-profile contract & hardware-bounds verification (`Own-SoC NPU v2.1`, `LiteX CFU+VMM+DMA`, `Legacy NPU`, `CPU`)
- [`../../sdk/examples/nrv_sys_demo/main.c`](../../sdk/examples/nrv_sys_demo/main.c) — Pure-C application using zero RTL/MMIO headers across GEMM, DSP FIR, 1D correlation, 2D conv, and `nrv_nn` inference

## Quick Example (Zero Hardware Knowledge Required)

```c
#include "nrv_sys.h"

int run_filter(const int8_t *taps, int F, int T, int C,
               const int8_t *sig, int L, int stride, int32_t *out, int ldy) {
    nrv_cfg_t cfg = { NULL, 0u, NRV_F_CALIBRATE, NULL };
    nrv_sys_init(&cfg); /* discovers CPU / CFU / NPU v2.1 / Legacy NPU */
    return nrv_fir_i8(taps, F, T, C, sig, L, stride, out, ldy);
}
```

## Verification

- Host strict mock-hardware verification: `python sw/nrv_sys/tests/test_nrv_sys.py`
- SDK / RTL simulation: `make -C sdk APP=examples/nrv_sys_demo sim` (runs cleanly on both Legacy NPU and `NRV_NPU_V2=1` RTL builds)
