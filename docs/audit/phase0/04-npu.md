# Phase 0, 04: NPU

Scope: `rtl/npu_v2/`, legacy NPU (`rtl/axi4_npu_slave.v`, `npu_systolic_array.v`, `npu_local_ram.v`), `docs/CONTRACTS.md`, `sim/npu_v2/`,
`litex/rtl` CFU. FACT = seen in code or run by me; CLAIM = only a document says so; INFERENCE = my reasoning. Cycles are RTL simulation.
Nothing was measured on a board or on silicon. "axil" = `rtl/npu_v2/nrv_vmm_axil.v`.
My directed runs (Icarus 12, private files in `/tmp/p0/04`: `tb_dir.v`, `drv16.py`, `eq.py`, `sp.py`) are marked **[run]**.

## 1. What exists

**Neither NPU is a systolic array** (no PE-to-PE data movement). FACT.

| | Legacy (default SoC build) | VMM v2.1 (`` `define NRV_NPU_V2 ``, slot 4, or LiteX) |
|---|---|---|
| What it is | N accumulators; one activation byte broadcast to all rows per cycle. `npu_systolic_array.v:8-13` says so itself | N rows x N lanes; the whole activation chunk is broadcast to all rows, adder tree per row (`nrv_vmm_core.v:167`, `nrv_vmm_row.v`) |
| Multipliers, N=4 | 4 (8x8), 4 MAC/cycle | 16 lanes, each two 9x4 halves; 16 INT8 or 32 INT4 MAC in the cycle that computes |
| Weight format | INT8 | INT8; INT4 packed in pairs (2N outputs); bit-plane hi (x16) / lo |
| Zero point | none (raw int8) | `x - XZP`, 9 bit |
| Output | INT32 + bias, ReLU, `x>>>3` if negative, `x>>>2`. No requantiser | raw INT32, or requantised INT8, plus margin and decision |
| Local memory | 2 KB dual port, 2 ping-pong buffers | WMEM 1 KB + XMEM 1 KB, 1W1R, no banking (LiteX: WMEM 4 KB) |
| Jobs | queue of 4, START while full is dropped **with** an OVERFLOW flag | one job, no queue, START while busy is dropped **without** a flag |
| Verified sizes | N=4 only (every testbench) | see 1.4 |

### 1.1 Datapath and numerics (v2.1)
* Accumulators: 32 bit, **wrap, no saturation, no overflow flag** (`nrv_vmm_row.v:209-222`). One full-scale product is at most 255 x 128, so wrap
  needs about 65,000 worst-case terms; the local memories hold far fewer unless software chains jobs without CLEAR_ACC. INFERENCE.
* Requantiser (`nrv_requant.v`): bias add wraps; left shift wraps; 32x32 multiply, round, truncating /2^31; rounding right shift; zero point and
  clamp in 33 bits. Only the final clamp saturates. Latency 3, one result per cycle. Matches CONTRACTS section 1. FACT.
* Bit-plane: hi pass x16, then lo pass without clear gives the INT8 accumulator. Layers above 2N outputs keep partial sums in ACCRAM (up to 32 outputs).
* Zero-skip: a lane is frozen if `x == XZP` or `w == 0`; a chunk that is all XZP skips its weight reads.
* Confidence unit: streaming top-1/top-2, unsigned margin, `exit = margin >= THRESH`. **Two different policies**: legacy cascade uses the BUDGET token
  bucket; bit-plane jobs use ENERGY_LEVEL / MIN_LEVEL / SKIP_LEVEL (`axil:291, 316-322`).

### 1.2 Sequencer and cycle formula **[run]**
`IDLE -> XRD -> XCHK -> WRD x rows -> WLAST -> XGO -> ... -> DRAIN -> POST -> PWAIT -> DONE`.
Read from `CNT_SEQ_CYC`, W8A8, no skipping, KT = 1, 2, 4, 8: **cycles = 5 + KT x (rows + 3)**, and **+ NOUT + 4** with POST. Same formula for N = 4, 8, 16.
A skipped chunk costs 2 cycles. `rtl/npu_v2/README.md` gives the same (rows + 3); the repository's own tests never compare this counter
(`energy.py:118,351` read it with mask 0).

Weights are reloaded for **every** activation chunk, so the array computes in 1 of (N + 3) cycles. Upper bound of array use, derived from the formula:

| N | MAC per chunk | cycles per chunk | MAC/cycle | share of peak |
|---|---:|---:|---:|---:|
| 4 | 16 | 7 | 2.3 | 14.3 % |
| 8 | 64 | 11 | 5.8 | 9.1 % |
| 16 | 256 | 19 | 13.5 | 5.3 % |

So "weight-stationary" holds inside the core only; the wrapper never reuses a loaded tile (README section 7 admits "weight-bandwidth bound"). FACT.

### 1.3 Real models
Offloaded: FC, 1-D/2-D conv (im2col), as plain matrix-vector products. On the CPU: depthwise conv, pooling, add, softmax, argmax, im2col, **requantisation,
margin and decision**. Depthwise is 10.8 % of the MACs of DS-CNN-64 and 17.6 % of DS-CNN-32 (from the `report.json` files). CWRU has no depthwise layer.

| Measured workload | Cycles | MAC/cycle (derived) | Source |
|---|---:|---:|---|
| KWS DS-CNN-32 W4, own SoC, v2.1 via libnrv | 8.1 M per clip (CPU 14.6 M; legacy NPU 81.07 M with older kernels) | 0.10, whole network | CLAIM `models/kws_dscnn/RESULTS.md:39-42` |
| KWS pointwise conv 64x64x125, LiteX, bus port with DMA | 476,822 for 512,000 MAC | 1.07 = 6.7 % of 16 | CLAIM `litex/RESULTS_v2.md` table 1 |
| CWRU-S, always-on, bit-plane backend | array busy 217 k of 3.98 M cycles (5.5 %) | - | CLAIM `docs/TESTING.md:77` |
| Legacy, 16x16 GEMV | 4,368 against 3,174 in C; 112 compute cycles | 0.06 | CLAIM `docs/TIMING_REPORT.md:172-174` |

### 1.4 What is verified for which N
| Test | N=4 | N=8 | N=16 |
|---|---|---|---|
| lint | yes | yes | yes |
| core vectors | yes | yes | **impossible**: payload is 512 bits, "supports N <= 8" (`gen_vectors.py:129`) |
| axil wrapper vectors | yes, WMEM 1 KB | yes, MAXOUT 32 | no. **[run]** 16 random jobs, WMEM 4 KB: 1,427 checks, 0 fails |
| AXI4 bridge, SoC | yes (`soc_top_pipeline.v:817` fixes N=4) | no | no |
| libnrv | RTL | host mock model; RTL only as a CLAIM (`sw/nrv/README.md`) | same |

## 2. Interfaces and contracts

* Registers: `rtl/npu_v2/nrv_vmm_regs.h`, hand-written; must agree with the `case` in axil by hand. Copied to `sdk/include`, `arduino/.../neuralrv`, `arduino/.../neuralrv_litex`.
  All identical today; the sync check does not cover the `neuralrv_litex` copy (`run_all_tests.sh`, section 7).
* Memory rules: WMEM word `WBASE + kt*N + row`, XMEM word `XBASE + kt`; K must be padded by software to a multiple of N; bit-plane layout in README section 4.
* DMA: word-aligned source and destination, 1..255 words per row, LENGTH must equal CONFIG[7:0] (`docs/MEMORY_MAP.md`, `axi4_dma.v:359-361,414`).
  libnrv asks for N/4 words per row, so on N=4 every DMA row is **one** word (`nrv_core.c`, `put_blocks`). The host mock aborts on a broken rule.
* CPU-NPU synchronisation: polling STATUS.DONE everywhere in `sw/nrv` and `sdk/drivers/vmm.c`. An interrupt exists (level in v2, one-cycle pulse latched in the timer
  block for legacy). `npu.wait` waits for the **DMA** interrupt, not for the NPU; `npu.swap` is decoded and connected to nothing (`soc_top_pipeline.v:496-499`).
* Two CFUs are both called `module Cfu` with different opcodes: `litex/rtl/cfu.v` (funct3 1 = clear + MAC) and `nrv_cfu_top.v` (funct3 1 = INT4 MAC).

### Where the same numerics are defined more than once
| Function | Definitions | Cross-checked by a committed test? |
|---|---|---|
| Requantisation | RTL `nrv_requant.v` (+ 2 identical ASIC copies); RTL `nrv_requant_mc.v` (ASIC, separate design); Python `sim/npu_v2/golden.py`, `compiler/nrvc/qmath.py`, `asic/test/nrv_golden.py` (+ copy); C `sw/nrv_nn/nrv_nn.h` (different formula, floor form), `litex/sw/nrv_bench/main.c` | RTL = golden.py; C = qmath.py; mc = golden. **golden.py = qmath.py is tested nowhere.** **[run]** 60,000 cases: 0 differences between the three Python models |
| Raw accumulation | `nrv_vmm_row.v`, baseline in `nrv_vmm_core.v`, `nrv_vmm_cfu.v` (own multipliers), `nrv_dot4_core.v`, legacy array, C in `nrv_nn.c`, golden models, host mocks `mock_hw.h`, `npu_emul.c` | mostly |
| Bit-plane split `(w+8)>>4` | golden.py, qmath.py, nrv_golden.py, `models/qat.py:33`, `sdk/drivers/vmm.c:172`, two demos | no common test |
| Margin and decision | `nrv_confidence.v` + `axil:316`, `nrv_vmm_cfu.v` CSR 15, golden.py, `nrvc/golden.py`, `nrv_nn.c:360`, generated C (`codegen.py:159`), `sdk/drivers/pmu.c:59-67` | no; they **differ**, lead 8 |
| Fixed point in libnrv (Q15) | `sw/nrv/nrv.c:127-144`: `(sum + 2^(shift-1)) >> shift`, saturating; a different rule from CONTRACTS section 1, and not in CONTRACTS | host tests |

## 3. Build and test commands

| Command | Checks | Tools | run_all_tests.sh | CI |
|---|---|---|---|---|
| `sim/npu_v2/run_all.sh [--quick]` | lint, requant, confidence, core, axil, AXI4, CFU against golden.py on two simulators (CLAIM: 38/38, about 2 min quick, 25 min full) | iverilog, verilator, numpy | only `--quick` | only `--quick` |
| `python3 sim/npu_v2/bp_proof.py --cases 10000` | bit-plane = INT8, exhaustive per product | numpy | inside the above, fewer cases | same |
| `sim/npu_v2/lint.sh` | Verilator -Wall, N = 4, 8, 16 | verilator | inside the above | yes |
| `scripts/run_regression.sh` | legacy unit tests (`tb_npu_systolic_array`, `tb_ram_test`, `tb_npu_debug`, `tb_axi4_npu_double_buffer`), v2 elaboration and lint in the SoC | iverilog, verilator, yosys | yes | yes |
| `sdk/sim/run_all.sh` | v2 in the SoC: `vmm_adaptive_demo`, cookbook, `irq_stress`, KWS, always-on, `energy_bench` | riscv gcc, verilator | yes; **`--quick` skips all v2 programs** | **skipped**; CI runs only `run_cookbook.sh` |
| `sw/nrv/tests/run_tests.py` | libnrv on 9 mock machines | host gcc | yes | yes |
| iverilog on `litex/sim/tb/tb_nrv_dot4.v` | dot4 CFU | iverilog | yes | yes |
| `litex/sim/run_coupling.py`, `run_cwru.py` | tight and loose ports on real layers | LiteX, verilator | no | no |
| `sim/npu_v2/synth/run_synth.sh`, `synth_v21.sh`, `energy.py` | area, energy model | yosys | no | no |

## 4. What does not exist

* Assertions, functional or code coverage, formal proofs for this block. Only directed-random vectors and hand-made mutation lists in the RESULTS files.
* Any test that touches a register while a job runs, KT = 0, an address beyond the memories, a CNT_SEQ_CYC value, or legacy N other than 4.
* Error reporting in v2.1: no illegal-parameter, overflow or rejected-START bit; BRESP/RRESP are always OKAY (`axil:157`).
* Weight reuse in the array, double-buffered tiles, job queue, accelerator bus master, depthwise mode, pooling, im2col, element-wise add.
* Accumulator saturation; per-channel clamp; output zero point per channel (one YZP per job).
* A cycle model of v2.1 in the compiler: `compiler/nrvc/tiling.py` counts launches of the legacy array.
* A stored timing report naming the critical path of the FPGA build with v2.1.

## 5. Leads for Phase 1

1. **Zero-skip does nothing for compiled networks.** The compiler folds the zero point into the bias, the hook in CONTRACTS section 6 has no zero-point argument, and every backend sets XZP = 0
   (`sw/nrv/nrv_hw.c:66`, `backend_vmm_bus.c:58`, always-on `backend_vmm.c:96`), while hidden layers have `in_zp = -128`. **[run]** MAC-weighted real zeros against zeros the array can skip:
   CWRU-S (64 stored windows) 30.2 % against 0.4 %; KWS-32 (32 stored clips) 38.3 % against 0.02 %. P1 counts sparsity as `x == in_zp` (`layer_sparsity.py`). Prove: CNT_GZERO in the KWS run; then pass the zero point and compare.
2. **README describes a flow that no compiled network uses.** `README.md:44-49`: every layer runs a cheap pass and hardware decides. In code, nrvc decides **once**, at the network output, in **software** (`codegen.py:159`),
   and reuses partial sums only in the **first** bit-plane layer (`compiler/README.md:93`; later layers pay both planes, `nrvc/golden.py:226`). The hardware requantiser and decision are used only by `vmm_adaptive_demo`. Verified by grep.
3. **Registers are not protected while a job runs, and nothing reports it.** START while busy is ignored (`axil:166`) but the same write still replaces the CTRL bits, including POST and IRQ_EN of the running job (`axil:629`).
   **[run]** XZP written during a job: result 364 became -556, STATUS normal. KT lowered during a job: not done after 3,000 polls, because the end test is `==` (`axil:372, 459`). After a driver timeout (`vmm.c:116`) the next job hits this case.
4. **Energy per MAC comes from a run the SoC never does.** `asic/README.md` section 5: 2,000 back-to-back chunks "with weights stationary", no SRAM. The wrapper reloads weights for each chunk and computes in 1 of 7 cycles.
   Per-inference energy and p* = 0.92 multiply that number by MACs. Prove: power run with the axil sequencer's activity, SRAM included.
5. **The loose/tight comparison is not one datapath.** `litex/nrv_soc.py:40` says "identical datapath width" and `RESULTS_v2.md:15` "only the coupling differs", but the bus unit has 16 lane multipliers (`nrv_vmm_core.v:167`) and the CFU 4 (`nrv_vmm_cfu.v:89`),
   with a separate dot-product design. The CFU also accepts at most one command every second cycle (`:79`). Prove: report area next to cycles, or build N equal lanes.
6. **Addresses wrap silently and the size register overflows.** **[run]** KT = 65 with a 64-chunk WMEM gives a wrong sum and no error. INFO has 12-bit fields (`axil:675`): with WMEM 16 KB it reads 0 words, so libnrv would see no weight memory.
   With MEMWIN above 1 KB (LiteX uses 4 KB) registers repeat every 1 KB: a write to 0x410 changed 0x010, although the header says only 0x000-0x3FF are decoded.
7. **v2.1 pipelining did not raise FPGA Fmax**: 42.64 MHz (v2.0) and 42.01 MHz (v2.1), slow 85C (Quartus fitter, CLAIM `docs/QUARTUS_RESULTS.md:15,19`). Suspects: 32x32 multiply plus 64-bit add in one stage (`nrv_requant.v:77`), and
   accumulator mux + ACCRAM add + bias add + shift before the first register (`axil:262`, `nrv_requant.v:61,127`). Not verified: get the Timing Analyzer path.
8. **Decision rules differ between hardware and software.** Threshold is unsigned in RTL (`nrv_confidence.v:90`) and signed in C: with -1 hardware never exits, software always does **[run on the models]**. One-class vectors: margin 2^31 + value in RTL, 0 in C.
   Codes differ: RTL EXIT = 0, C EXIT = 1 (`nrv_vmm_regs.h:104`, `nrv_nn.h:169`). Level is 16 bit in RTL, 32 bit in C. CONTRACTS defines none of this.
9. **`npu.wait` can hang the CPU.** It stalls in decode until the DMA interrupt level is high (`cpu_core_pipeline.v:364`). Without a finished DMA the pipeline only gets bubbles and interrupts need a valid EX instruction (`:430, 621`), so probably no interrupt can break it.
   Comments and `ARCHITECTURE_REFERENCE.md:240` say it waits for the NPU. Prove: 5-line program in the SoC simulation. For the CPU lead.
10. **The hardware energy input is not connected in the own SoC.** `nrv_vmm_axi4.v:99` ties it to 0 and the PMU output is left open (`soc_top_pipeline.v:860`). LVL_SRC = 1 with SKIP_EN then skips every job if SKIP_LEVEL > 0.
11. **An access to WMEM/XMEM during a job blocks the bus.** **[run]** one AXI write waited 451 cycles (KT = 64). The crossbar allows one outstanding write (`docs/MEMORY_MAP.md:33`), so DMA and hart 1 would wait too. The second part is INFERENCE.
12. **Larger N is offered without evidence of benefit.** Array share falls from 14.3 % to 5.3 % (1.2); N=16 has no committed RTL test (1.4). Decide: verify it, or remove it from README and papers.
