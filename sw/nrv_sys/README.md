# `sw/nrv_sys` — Zero-RTL Self-Adapting C Systolic Runtime

`nrv_sys` gives C programmers a single, portable C99 compute API (`nrv_sys.h`) that maps ordinary C workloads—general **GEMM / GEMV**, **1D causal FIR filter banks**, **1D matched correlation**, **2D spatial convolutions**, and **neural networks** (via `nrv_sys_nn_bridge.c`)—onto NeuralRV's systolic hardware without exposing registers, AXI addresses, tile layouts, or `#ifdef` platform switches.

## Why This Layer Matters

Open RISC-V CPUs (`VexRiscv`, `Rocket`) and open accelerators (`Gemmini`, `NVDLA`) exist, yet a standard C programmer still has to rewrite kernels around fixed MMIO/DMA/tile rules. In NeuralRV, our empirical benchmarks (`docs/QUARTUS_RESULTS.md`, `litex/RESULTS_v2.md`) proved that naive systolic offload often **loses** to scalar C:
- Legacy 4×4 MMIO NPU on `16×16` GEMV: **`0.73×` vs CPU** (`4,368` vs `3,174` cycles)
- Small FC (`2×16`) via loose bus+DMA: **`0.57×` vs CPU** (`854` vs `491` cycles), vs **`2.37×`** on tight CFU
- Ragged conv (`16×15`) on streaming CFU: **`0.66×` vs CPU**, vs **`3.07×`** with CFU `WBUF`
- Without pre-packed DMA (`LOOSE_PIO`): **`0.2–0.75×`** vs tight CFU

`nrv_sys` encodes these physical crossovers into a lightweight runtime scheduler while removing three bottlenecks in the earlier per-example backends:
1. **No NN/TFLite lock-in:** Users pass plain row-major `int8_t` arrays and optional `int32_t` bias or shift-clamp parameters (no `nrv_qp_t`, `M0`, or `SRDHM` boilerplate).
2. **Unlimited `(M, N, K)` auto-tiling:** `nrv_sys` probes `NRV_INFO` (`N`, `WMEM`, `XMEM`) at runtime and slices matrices across **both** output rows (`M`) and input columns (`K`). For `K > XMEM_BYTES`, `nrv_vmm_core` accumulates across `K`-slabs in hardware via `NRV_CTRL_CLEAR_ACC = 0` or accumulates safely across outer `K`-slabs without falling back to CPU.
3. **Runtime topology discovery + residency:** `nrv_sys_init()` probes NPU v2 / v2.1 (`ID == 0x4E525632`), LiteX CFU (`NRV_HAS_CFU` / `cfu_id()`), LiteX DMA, and Legacy 4×4 MMIO NPU, manages a 4-slot LRU `WMEM` cache, fixes `W4` reuse selection (routing reused packed 4-bit weights to VMM instead of bufferless CFU `W4`), and blocks `nrv_gemm_i8` across `N` columns to reuse uploaded tiles `N×`.

## Files

- [`nrv_sys.h`](nrv_sys.h) — Public zero-RTL C99 API (`nrv_sys_init`, `nrv_mat_bind`, `nrv_gemv_q8`, `nrv_gemm_i8`, `nrv_gemm_q8`, `nrv_fir_i32`, `nrv_fir_i8`, `nrv_corr1d_i32`, `nrv_conv2d_raw_i32`, `nrv_conv2d_raw_i8`)
- [`nrv_sys.c`](nrv_sys.c) — Portable runtime (Own SoC NPU v2.1 / Legacy NPU, LiteX CFU + Bus VMM + DMA, CPU fallback, optional mock HAL)
- [`nrv_sys_nn_bridge.c`](nrv_sys_nn_bridge.c) — Drop-in `CONTRACTS.md §6` hooks (`nrv_backend_matvec_s8`, `nrv_backend_matvec_bp`) so existing `sw/nrv_nn` models gain `nrv_sys` tiling & NPU v2 INT8+BP acceleration
- [`tests/test_nrv_sys.py`](tests/test_nrv_sys.py) & [`tests/test_nrv_sys_host.c`](tests/test_nrv_sys_host.c) — Strict bounds-checked multi-profile verification suite (`Own-SoC NPU v2.1`, `LiteX CFU+VMM+DMA`, `Legacy NPU`, `CPU`)
- [`../../sdk/examples/nrv_sys_demo/main.c`](../../sdk/examples/nrv_sys_demo/main.c) — Pure-C application using zero RTL/MMIO headers across GEMM, DSP FIR, 1D correlation, 2D conv, and NN inference

## Quick Example (Zero Hardware Knowledge Required)

```c
#include "nrv_sys.h"

int run_filter(const int8_t *signal, int len, const int8_t *taps, int32_t *out) {
    nrv_sys_init(NULL);  /* discovers CPU / CFU / NPU v2.1 / Legacy NPU */
    nrv_fir_i32(signal, len, taps, /*n_ch=*/4, /*n_taps=*/32, /*bias=*/NULL, out);
    return 0;
}
```

## Verification

- Host strict mock-hardware verification: `python sw/nrv_sys/tests/test_nrv_sys.py`
- SDK / RTL integration test: `make -C sdk APP=examples/nrv_sys_demo sim` (runs cleanly on both Legacy NPU and `NRV_NPU_V2=1` RTL builds)
