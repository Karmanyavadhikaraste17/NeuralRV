# Phase 0, 14: performance modelling

Scope: every speed, throughput, utilisation and energy number in `README.md`, `docs/`, `sw/nrv/README.md`, `litex/RESULTS*.md`, `sim/npu_v2/RESULTS*.md`,
`models/*/RESULTS*.md`, `papers/`. FACT = seen in code, a CSV or a log; CLAIM = only a document says so; INFERENCE = my arithmetic or reasoning.
All cycles are RTL simulation (Verilator). **Nothing was measured on a board or on silicon.**

**[run]** = measured by me, own SoC + NPU v2.1 (N=4, 512-byte caches, gcc 13.2). I reused the Verilator binary `/tmp/eb/simnew/verilator/npu_v2/obj_dir/Vtb`; its
stamp 558670768 equals the checksum of this tree's `rtl/*.v`, `rtl/npu_v2/*.v`, `sim/models/*.v`, `tb_sdk.v`. I did not build it; my program was mounted over its firmware file in a private namespace. Files: `/tmp/p0/14`. My rerun of
`nrv_cookbook` parts 1-3 gave every number of `sw/nrv/README.md:72-81` to the cycle. "Best C" = best of `-O2`, `-O3`, `-O3 -funroll-loops` and, for four jobs, my 4x unrolled loop.

## 1. What exists

### 1.1 Number table: speed

| # | Number and place | Baseline used | Conditions | Script | Is the baseline fair? |
|---|---|---|---|---|---|
| S1 | FIR 64 taps **8.3x** (`README.md:87`) | byte loop, `-O2`, not unrolled | own SoC, later call, warm caches, weights loaded in every call | `sdk/sim/run_cookbook.sh` | **No.** Best C 222,442 instead of 365,773 cycles: **5.0x** [run] |
| S2 | CNN layer **8.0x** (`:88`) | same | same | same | **No.** Unrolled C 646,433: **5.4x** [run]. Compiler unrolling does not help here |
| S3 | covariance 4.2x (`:89`) | same | same | same | Partly. 337,281: 3.8x [run] |
| S4 | matrix product 3.2x (`:90`) | same | same | same | **No.** 69,435: 2.1x [run] |
| S5 | neural layer 32x64 **1.3x** (`:91`) | same | every weight used once | same | **No, sign changes.** Best C 15,448, array 18,211: **0.85x** [run] |
| S6 | nearest vector 1.2x (`sw/nrv/README.md:78`) | same | same | same | **No, sign changes.** 17,921 against 22,164: 0.81x [run] |
| S7 | image 5x5 / 7x7 1.7x / 2.4x; polynomial 2.7x; transform 2.2x (`:75-81`) | same | same | same | 1.1x / 1.5x; 1.7x; 2.2x [run] |
| S8 | Q15 FIR 1.4x, float 8.4x (`:82-84`) | same; float = soft-float library | same | same | Not re-measured with better C. The float gain is integer C, not the array |
| S9 | LiteX gains 2.5x to 10.8x (`:86-87`) | same loops | VexRiscv, 4 KB caches | no command given | Same weak loop. `litex/RESULTS.md:43-46`: unrolled C is 1.55-1.74x faster than the plain loop |
| S10 | 8 KB caches (`:92-98`), 8x8 and 16x16 arrays (`:103-105`) | same loops on the same variant | changed RTL parameter | **does not exist** in the repository | Not reproducible as published |
| S11 | `#pragma nrv`: 636,933 to 84,263 etc. (`:107-108`) | **`-Os`** loops | default build | `sdk/sim/run_all.sh` | Os reproduced; `-O2` gives 608,649 / 218,223 / 865,815 [run]: 4-8 % effect. Unrolled C not measured |
| S12 | KWS 14.6 M to 8.1 M cycles (`README.md:104`) | `nrv_nn` C at `-Os`: only requant and depthwise get O2 (`nrv_nn.c:13,70,228`), the matvec loops (`:24,:34`) do not | my runs: 1 clip | `sdk/examples/kws_speech` | 14,570,476 reproduced; `-O2` 13,052,628; `-O3` unrolled 15,788,042 [run]. Gain 1.6x instead of 1.8x (array side not rebuilt at O2) |
| S13 | KWS v0.4: 25.4 M (`sw/nrv/README.md:110`) or 26.85 M (`models/kws_dscnn/RESULTS.md`) | - | - | - | Two values for the same case |
| S14 | Legacy NPU 0.73x (4,368 / 3,174) | C driver, CPU loop | 16x16 | `run_regression.sh` | Fair and honest. CPU became 3,212 after the cache change |
| S15 | LiteX CWRU **2.28x** (`README.md:124`) | `nrv_nn` v0.4 at `-O2` | one window, one link order, cold weights, warm I$ | `litex/sim/run_cwru.py` | **Stale**: v0.5 gives 2.17x (`RESULTS_v2.md:6`). Plain loop baseline |
| S16 | Tight 1.5-4x, loose 1.8-2.2x (`README.md:122`) | tight against loose | isolated layers, random x, tile layout prepared offline and untimed | `run_coupling.py` | Not the same resources, see lead 3 |
| S17 | always-on: 1.35x / 1.22x (P2) | `nrv_nn` v0.4 | cheap / escalated | `sdk/sim/run_all.sh` | Older kernels |
| S18 | peak 0.20 GOPS (`TIMING_REPORT.md:181`) | - | **legacy** NPU, 4 MAC/cycle | arithmetic | Marked theoretical. **I found no document that gives the NPU v2.1 peak including weight loading in MAC/cycle** |

Load: one hart active, no bus contention, no interrupts, in every number above. Placement on the own SoC: 4 paddings moved three jobs by at most 2.4 % [run], so
"a few percent" (`sw/nrv/README.md:68`) holds for these; it was not tested for whole models.

### 1.2 Number table: energy (all estimates)

| # | Number and place | Basis | Fair? |
|---|---|---|---|
| E1 | W4A8 **0.66x** of W8A8 (`README.md:118`) | 8.96 / 13.54 pJ: adaptive core against the **INT8-only** core, v2.0, post-layout, unit-delay VCD | Yes, but the README does not name the reference |
| E2 | KWS **0.73x / 0.80x** (`README.md:99-100`) | v2.1 post-global-route 7.59 / 14.32 pJ; reference = **the same adaptive chip** in W8A8; cascade on n = 3,000 clips although the heading says 5,688 | Against the INT8-only core of the same repository (13.54): 0.77x / 0.85x. Above idle (11.78, 6.31 against 7.92): **1.09x / 1.20x**. INFERENCE from `asic/README.md` section 5 and `dscnn*_results.json` |
| E3 | CWRU small, hard: **0.87x** (`README.md:126`) | v2.0 post-layout, same adaptive chip as reference | Against the INT8-only core: 0.868 x 16.85 / 13.54 = **1.08x** (v2.1 pJ, mixed basis: 0.92x); static mixed becomes 1.15x. INFERENCE |
| E4 | p* 0.92 (`PROJECT_STATUS.md:41`) | same-chip reference | P2 table and `asic/README.md` also give 0.82 and 0.20-0.29; the status page shows only the best |
| E5 | 27.80 uJ, 38.04 uJ, 4.37 uJ per inference | BENCH pJ/MAC (weights stationary, 16 MAC/cycle, `asic/README.md:184,523`) x MAC count | **Not reachable by the SoC engine** (2.29 MAC/cycle). Adding idle power at that rate: W8A8 about 29.5 instead of 14.32 pJ/MAC. The byte-serial chip job is 390 pJ/MAC (`:213`). Ratios change little, microjoules at least double. INFERENCE |
| E6 | 0.52-0.57x, p* 0.80-0.83 (`sim/npu_v2/RESULTS*.md`) | RTL counters x 45 nm table | Labelled as estimates; assumptions listed; includes SRAM |
| E7 | 253-329 mW (`QUARTUS_RESULTS.md`) | PowerPlay vectorless | Labelled. 170 of about 205 mW floor is static + I/O |

### 1.3 Roofline of the own SoC (N x N, 32-bit bus)

| Fact | N=4 | N=8 | N=16 | Evidence |
|---|---:|---:|---:|---|
| Multipliers used in a compute cycle | 16 | 64 | 256 | `nrv_vmm_core.v` |
| Cycles per chunk: XCHK + N row loads + WLAST + XGO | 7 | 11 | 19 | `nrv_vmm_axil.v:444-465` |
| **Engine ceiling, INT8 MAC/cycle** | **2.29** | **5.82** | **13.5** | N^2/(N+3); [run]: 117 busy cycles for KT=16 = 7x16+5 |
| Best possible array use | 14 % | 9 % | 5 % | 1/(N+3). Weights are re-read for **every** chunk, also in convolutions |
| MACs per bus word needed to reach the ceiling, DMA / CPU copy | 13 / 34 | 33 / 87 | 77 / 202 | INFERENCE |
| Sum length K at which engine time = per-job overhead | about 80 | 160 | 320 | 62.5 cycles per job + 20 per result (`nrv_hw.c:176`) |

* DMA: read all, then write. DMEM gives 1 word per 2 cycles (`axi4_dmem_slave.v:178-187`), the NPU bridge takes 1 per 3 (`nrv_axi4_to_axil.v:98-110`): at best 0.20 words/cycle;
  the planner uses 5.75 cycles per word + 162 per row. CPU copy: 15 cycles per word (0.067). Local memory: 1 KB weights + 1 KB data; LiteX: 4 KB + 1 KB.
* C, contiguous data: 11.2-13.0 cycles per MAC at `-O2`, 6.8-8.8 unrolled; covariance (column stride) 23 [run]. LiteX plain loop: 10.3-13.1 (15.3 for a 2x16 layer) **for the same function** (`coupling_results.csv`).
* Weights used once: ceiling 4 MAC / 5.75 = 0.70 MAC/cycle for **any** N. A larger array cannot help before the bus gets wider. INFERENCE.

| Workload | MAC/cycle | Engine busy [run] | Limited by |
|---|---:|---:|---|
| FIR 64 | 0.74 | 36 % | CPU: result read-back and job control |
| CNN layer 3x3x8 | 0.61 | 28 % | CPU: same |
| matrix product | 0.25 | 12 % | CPU: K=32 is far below 80; column packing |
| image 5x5 / 7x7 | 0.13 / 0.20 | 15 % / 15 % | CPU: about 1,800 words re-arranged per call |
| covariance, transform | 0.18 / 0.18 | 8 % / 10 % | CPU: strided packing; K=8 read-back |
| neural layer, nearest vector | 0.11 / 0.09 | 5 % / 4 % | **bus**: weights used once |
| Q15 FIR 128 | 0.08 | 23 % | CPU: byte splitting and recombination |
| LiteX re-used convs, loose | 0.83-1.14 | 39-51 % (INFERENCE from 7 KT + 5) | CPU: x upload, polling, read-back |
| LiteX 256x256, loose + DMA | 0.58 | 26 % (INFERENCE) | **bus**: 6.8 cycles per word overall |
| LiteX tight | 0.27-0.52 | - | CPU: 2 loads + 1 custom instruction per 4 MAC; D$ misses at 256x256 |

**No measured workload is compute-bound.**

### 1.4 Which conclusions of `litex/RESULTS_v2.md` and P3 rest on differences below 27 %
v0.5 values: `cwru_new.csv` in the architect's scratchpad; the tree holds only the v0.4 CSVs and the note `RESULTS_v2.md:4-9`. Size of the noise (FACT): v0.4 to v0.5, `CWRU_S_W4` loose rows **+27 %** cycles with 3.8 % fewer instructions; "CPU rest", called identical code, differs by **12-13.5 %** between rows of
one binary (Table 6); the same loop on 16x64 needs 13,206 cycles in `RESULTS_v2.md` and 10,463 in `RESULTS.md`, which executes **more** instructions.

| Conclusion | Margin | Status |
|---|---|---|
| CWRU INT8: best is `TIGHT_BUF` (P3 Table III) | 6 % over loose, 8 % over hybrid; v0.5: 0.6 % over HYBRID_ST | **not resolved** |
| CWRU INT4: best is `LOOSE_DMA`, "precision changes the winner" (P3:197) | 26 %; v0.5: tight 1.772 M, loose 1.812 M | **whole-model winner flipped.** Per matrix 1.4-2.2x (v0.4 only) |
| CWRU bit-plane: best is `TIGHT_BUF` | 7 % / 13 % | not resolved |
| Whole-model hybrid "is no better than" the best single (P3:206) | 8 % | not resolved; almost gone in v0.5 |
| "Hybrid dispatch cost 250-310 cycles per call" (P3:203) | one layer, one placement | probably placement, not dispatch |
| "Within 3 % / 1 % of the oracle"; hybrid 1.02x / 0.99x of all-loose (P3 abstract, :129) | 1-3 % | not resolved |
| 16x64, 64x64, first conv 16x15 winners | 2 %, 0.2 %, 15 % | not resolved |
| `LOOSE_DMA` better than `LOOSE_RES` on re-used layers | 2-17 % | not resolved |
| Per-matrix winners CWRU W1, bp W1-W3 | 0-9 % | not resolved |
| Escalation on loose costs 1.11-1.23x | 11-23 % | not resolved |
| Whole-model gain 1.9-2.3x (P3:40) | v0.5: 1.66-2.17x | range must be restated |
| Cap 3.3x (P3:41,192,250) | 3.2-3.6x with the CPU-rest spread; about 2.5x if the C hook were 1.6x faster by unrolling (INFERENCE) | direction survives, number does not |
| Loose wins wide re-used convs (1.8-2.2x); tight wins small FCs (1.5-4.1x); hybrid 1.59x / 2.16x over all-tight; streaming CFU on ragged rows slower than C (1.5x) | above 27 % | survives one disturbed side; 1.5-1.6x would not survive two |

## 2. Interfaces and contracts
* Cost table `nrv_builtin_cost` (`sw/nrv/nrv_hw.c:168-176`) decides C or array for every libnrv user and nrvcc loop. It is copied into the Arduino library. `cpu_mac` = 11.6 cycles is the plain-loop cost.
* Counters: `mcycle`, `minstret`, NPU `CNT_SEQ_CYC` (0x80), weight reads (0x98), `nrv_last()`. LiteX lines `RES,` / `E2E,` / `LAYER,` feed CSVs, then `make_results_v2.py`.
  Tables are generated, the prose with its numbers is typed by hand in `*.md.in`; P3 copies both by hand.
* pJ/MAC constants are duplicated in `models/flagship_study/study.py:49-57` (v2.0), `models/kws_dscnn/run_kws_pc.py:41` (v2.0 and v2.1), `sim/npu_v2/energy.py:262`, P1 `layer_sparsity.py:32`.

## 3. Build and test commands

| Command | Checks | Tools | run_all_tests | CI |
|---|---|---|---|---|
| `sdk/sim/run_cookbook.sh` with `NRV_NPU_V2=1` | results equal; array not slower than `-O2` loops | gcc, Verilator | yes (not `--quick`) | yes |
| `sdk/sim/run_all.sh` | KWS, always-on, pragma: correctness, cycles printed | same | yes | quick part |
| `litex/sim/run_coupling.py` (about 25 min), `run_cwru.py` (about 15 min) | bit-exact, CSV | LiteX, Verilator | no (`FULL=1` of `litex/run_tests.sh` for CWRU) | no |
| `sim/npu_v2/energy.py [--v21]`; `asic/scripts/power.py` | energy tables | Yosys netlists; OpenSTA, PDK | no | no |

## 4. What does not exist
* A cycle limit or trend check: a 20 % slowdown passes every suite. `sdk/examples/nrv_bench`, named as the source of the cost table (`nrv_hw.c:168`), does not exist.
* A strong C baseline (unrolled or assembly) for libnrv or `RESULTS_v2.md`; it exists only in the older `litex/RESULTS.md` (`SW_U4`).
* Repeated measurements with spread for any published cycle number (the running study is the first); I$ or D$ miss counters in either benchmark.
* SDRAM results, contention with the second hart or the DMA, interrupt load, a written roofline.
* Energy per inference that contains CPU, memory and bus; an INT8-only baseline of the v2.1 generation.

## 5. Leads for Phase 1
1. **libnrv is slower than good C where it claims a gain** (S5, S6): the planner compares with a slow loop (`nrv_hw.c:176`). Verified on RTL for 10 jobs. Prove: add an unrolled variant to `nrv_cookbook`; it then prints SLOWER and FAILED.
2. **Energy headlines use the more expensive chip as reference** (`README.md:99-100,126`). Against the repository's INT8-only core the CWRU gain becomes a loss (1.08x), KWS above idle too. Arithmetic checked, constants not. Prove: harden a v2.1 INT8-only core.
3. **P3 does not isolate coupling.** Loose has 16 multipliers and 4 KB, tight has 4 and 1 KB (`nrv_soc.py:40-41`, whose comment says "identical datapath width"; `backend_cfu.c:16,100`), yet `RESULTS_v2.md:14-15` says "only the coupling differs". Every INT8 layer where loose wins by 1.6x or more on re-use exceeds the 1 KB buffer, so `TIGHT_BUF` falls back to streaming. Test: WBUF 4 KB, or WMEM 1 KB.
4. **"Weight re-use decides, not size" (P3:35) is contradicted by its own data**: 16x64 and 64x64 (1,024 and 4,096 weights, used once) are ties, not 1.5-4x for tight; the rule itself has three size limits (`backend_hybrid.c`). Test: sweep size x re-use on a grid.
5. **P3 whole-model winners are inside the placement noise** (1.4); INT4 already flipped. The running study shuffles 9 object files of `run_cwru.py` only; Tables 1-5 (`run_coupling.py`) get no spread, and one input window is used.
6. **The array computes in at most 1 of 7 cycles** (`nrv_vmm_axil.v:444-465`), also when weights repeat. Verified with the busy counter. "Weight-stationary" (P1) does not describe the SoC engine. Test: keep the tile loaded over several x chunks.
7. **Microjoules per inference assume 16 MAC/cycle** (E5). Prove: gate-level power of a real sequencer job.
8. **P3 tables do not regenerate from this tree** ("one command", P3:228): `run_cwru.py` now links v0.5 kernels; `README.md:124` still says 2.28x.
9. **KWS C baseline is built at `-Os`** in the matvec loops (`nrv_nn.c:24,34`): 10 % verified. Test: O2 for these loops and for the array build.
10. **INA226 kit repeats the weak baseline**: `energy_bench` compares `NRVCC=0` at `-Os` with the array. Fix before board time is spent. Read in code, not run.
11. **Planner predictions are off by -18 % (CNN) to +34 % (covariance)** [run]: wrong choices near break-even. Test: log `nrv_last()` over a shape sweep.
12. **Cache and array-size tables have no script** (S10). Test: ask for the RTL variants and rerun them.
