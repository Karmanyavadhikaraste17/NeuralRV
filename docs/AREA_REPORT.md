# Area report (Yosys generic cells) - Dec 2026

> **These are Yosys generic cells, not Cyclone IV logic elements.** They come
> from `python3 scripts/yosys_report.py area` (Yosys 0.33): `synth -run
> begin:fine`, techmap + `abc -fast` to Yosys' internal gate library
> (`$_AND_`, `$_MUX_`, `$_XOR_`, `$_DFF_*` ...). Inferable RAMs are kept as
> `$mem` macros (they become M9K block RAM on Cyclone IV). Multipliers are
> mapped to gates here, whereas Quartus will use 9x9/18x18 embedded
> multipliers, so arithmetic-heavy blocks look much larger in this report
> than they will in the fitter. Use these numbers to compare versions of the
> RTL and to find what dominates; use the Quartus fitter report for LEs.
>
> For a closer-to-FPGA proxy, `scripts/yosys_report.py depth` also prints
> 4-input-LUT and flip-flop counts per module (multipliers and carry chains
> boxed); those columns are reproduced in `docs/TIMING_REPORT.md` §2.

## 1. NPU (`axi4_npu_slave` as instantiated in the SoC)

| | Before (baseline: DATA_WIDTH = 32, two arrays) | After (INT8, one array) |
|---|---:|---:|
| `axi4_npu_slave` control (cells / FF) | 4,862 / 1,411 | 3,523 / 646 |
| `npu_systolic_array` (cells / FF), per instance | 29,831 / 652 | 9,211 / 265 |
| array instances | 2 | 1 |
| **NPU total generic cells** | **64,524** | **12,734** |
| **NPU total flip-flops** | **2,715** | **911** |
| `npu_local_ram` | 1 RAM macro (512 x 32) | 1 RAM macro (512 x 32) |
| Multipliers (from `depth` run) | 17 boxes (16 x 32x32 + 1) | 8 x 8x8 |
| 4-LUT / FF (depth run) | 5,606 / 2,714 | 3,129 / 909 |

The reduction comes from fixing the DATA_WIDTH the SoC passed (32 -> 8) and
from using one array instead of two; the old second array never computed on
the data it had loaded (see `docs/RTL_FIXES.md` #4).

## 2. Whole SoC (`soc_top_pipeline`, default parameters: CACHE_SETS = 16)

> **Update 19 Dec 2026 - caches in block RAM.** After the cache rewrite
> (`docs/RTL_FIXES.md` E6) the same flow gives **57,433 generic cells, 5,393
> flip-flops, 33 RAM macros** for the flattened SoC (was 138,579 / 24,827 / 17):
> `l1_icache` 790 cells / 85 FF / 4 RAMs, `l1_dcache` 1,225 cells / 194 FF / 4 RAMs
> per instance. Full table: `docs/reports/yosys_area_soc_bram_caches.md`. The
> table below is the state *before* that change and is kept for comparison.

Hierarchical run, cells per *one* instance of each module (children listed
separately), grouped. Generated 19 Dec 2026 from the current RTL.

| Block | Instances | Generic cells (each) | Flip-flops (each) | RAM macros |
|---|---:|---:|---:|---:|
| `cpu_core_pipeline` glue (pipeline regs, forwarding, hazard) | 2 | 2,711 | 668 | - |
| `l1_dcache` (16 sets x 2 ways x 16 B) | 2 | 26,797 | 5,055 | - |
| `l1_icache` (16 sets x 2 ways x 16 B) | 2 | 15,848 | 4,948 | - |
| `mul_div_unit` (multiplier as gates here) | 2 | 9,398 | 140 | - |
| `alu` | 2 | 1,550 | 0 | - |
| `csr` | 2 | ~1,165 | 176 | - |
| `imm_gen` + `control_unit` | 2 | 379 | 0 | - |
| `reg_file` | 2 | 78 | 0 | 1 |
| `branch_predictor` (**disabled**, removed in the flattened total) | 2 | 30,237 | 6,728 | - |
| **one hart without predictor** | | **~57,900** | **~11,000** | 1 |
| `axi4_npu_slave` + `npu_systolic_array` | 1 | 12,745 | 911 | 1 |
| `axi4_dma` | 1 | 3,212 | 542 | 1 |
| `axi4_interconnect` (14 slaves) | 1 | 2,039 | 51 | - |
| `axi4_arbiter` | 2 | 510 | 7 | - |
| `axi4_dmem_slave` + `data_mem` | 1 | 453 | 86 | 1 |
| `axi4_imem_slave` + `imem` | 2 | 248 | 48 | 1 |
| UART (`axi4_uart_slave` + `uart`) | 1 | 1,021 | 221 | 2 |
| Timer, GPIO, 7-segment (slave + core) | 1 each | 1,172 / 429 / 658 | 221 / 208 / 218 | 8 (7-seg decode ROMs) |
| `sdram_controller` + bridge | 1 | 1,029 | 266 | - |
| `usb_controller` (stub-level) | 1 | 768 | 297 | - |
| 5 stubs (L2, SD, ETH, SPI, MIPI) | 5 | 21 | 13 | - |

**Flattened total** (after cross-boundary dead-logic removal, which deletes
the disabled branch predictors): **138,579 generic cells, 24,827 flip-flops,
17 RAM macros.**

Share of the flattened total: the four L1 caches are ~85k cells (~61 %) and
~20k flip-flops (~81 %); the NPU is ~9 %; the DMA ~2 %. The caches are the
first thing to fix for area (and for timing, see `docs/TIMING_REPORT.md`).

Baseline (commit `aa2ea9b` plus only the multi-driver fix needed for Yosys to
elaborate it, same flow, same parameters): **229,670 generic cells, 34,387
flip-flops, 16 RAM macros.** Current RTL: **138,579 / 24,827 / 17**, i.e.
**-40 % cells, -28 % flip-flops**, almost entirely from the NPU (32-bit ->
INT8, one array) and the DMA FIFO (flip-flops -> RAM). The extra RAM macro is
the DMA FIFO.

## 3. Where the area goes (and what to do)

| Block | Why it is big | Fix (not applied unless noted) |
|---|---|---|
| L1 I/D caches, x2 harts | Were: data/tag arrays reset in a `for` loop and read combinationally -> flip-flops + wide read muxes | **Applied 19 Dec 2026:** synchronous-read tag/data RAMs read with the next address, only valid/LRU in flip-flops (-81k cells, -19k FF) |
| `branch_predictor` | 512-entry tables reset in a loop (flip-flops). Disabled by default (`ENABLE_BRANCH_PREDICTOR=0`), so a synthesis tool should remove it; Yosys' hierarchical count still includes it | Leave disabled, or rewrite with RAM-inferable tables if enabled |
| DMA FIFO | was 8,192 flip-flops | **Applied:** block RAM (14.3k -> 1.0k LUT4, 8.8k -> 0.5k FF) |
| NPU | 32-bit datapath, two arrays | **Applied:** INT8, one array (table above) |
| Second hart | Full copy of CPU + 2 caches + private 32 KB IMEM | Optional `NUM_HARTS` parameter in a later phase if the second core has no job |

## 4. Memories (by inspection of the RTL; each becomes one or more M9K)

| Memory | Size | Instances | Total bits |
|---|---|---:|---:|
| `imem` (per hart) | 8192 x 32 | 2 | 524,288 |
| `data_mem` (DMEM) | 8192 x 32 | 1 | 262,144 |
| `npu_local_ram` | 512 x 32 (true dual port) | 1 | 16,384 |
| DMA FIFO | 256 x 32 | 1 | 8,192 |
| `reg_file` (per hart) | 32 x 32 | 2 | 2,048 |
| UART FIFOs | 8 x 8 (x2) | 1 | 128 |
| **Total** | | | **~813,184 bits (~20% of the EP4CE115's 3,981,312)** |

(The old fit report showed 524,288 memory bits - that build used
`DMEM_WORDS = 128` in the archived top.)
