# NeuralRV feature status

This page lists every hardware block with its verified status and the evidence behind it. The
one-page summary is [`PROJECT_STATUS.md`](PROJECT_STATUS.md); measured FPGA numbers are in
[`QUARTUS_RESULTS.md`](QUARTUS_RESULTS.md) (they supersede the 19 Dec figures quoted below).

## Block-by-block status (audit of Dec 2026)

I built NeuralRV one block at a time as I learned each topic. In December 2026 the
whole tree went through an honest audit: an open-source regression was added,
real bugs were fixed, and every number in the docs was checked against the RTL.
This table is the current truth; anything not in it should be treated as a goal,
not a result.

| Item | Status | Evidence |
|---|---|---|
| RV32IM_Zicsr 5-stage pipeline (forwarding, load-use stall, M-mode traps) | **Works in simulation** | `sim/fw/soc_smoke.c` T1/T7 via `scripts/run_regression.sh` |
| Dual core | Two harts instantiated; **no coherence**, hart 1 must be parked via `mhartid` (added Dec 2026) | [`MEMORY_MAP.md`](MEMORY_MAP.md) §2 |
| L1 I/D caches (2-way, write-through D) | Work in simulation; I-cache refill bug fixed; **tag/data arrays now block-RAM inferable** (SoC flip-flops 24.8k -> 5.4k in Yosys, 19 Dec 2026) | `docs/RTL_FIXES.md` E6 |
| Interrupts / traps | **Precise** interrupts (fixed 19 Dec 2026), illegal-instruction trap, NPU + DMA done interrupts via a small interrupt block at 0x8000_2100 | `sdk/examples/hw_selftest`, `timer_interrupt` |
| C SDK + Arduino core | Works in full-SoC simulation: 19 examples incl. interrupts, NPU, DMA, trained models; Arduino `Blink`/`SerialEcho` and the NRV library sketches build and run |
| libnrv + nrvcc (array from plain C) | Works on the full-SoC RTL (4x4 and 8x8 array) and on LiteX/VexRiscv: 13 jobs bit-exact, 1.2x to 8.4x over `-O2` loops, declines when C is faster | [`../sw/nrv/README.md`](../sw/nrv/README.md), `sw/nrv/tests/run_tests.py`, `sdk/sim/run_cookbook.sh` | `sdk/sim/run_all.sh`, [`TESTING.md`](TESTING.md) |
| End-to-end ML on the SoC | DHT anomaly MLP bit-exact vs golden model: **10.4 k cycles/inference CPU, 30.9 k on the legacy NPU**; bearing-fault CNN with early exit: **5.6 M cycles exited / 15.3 M full (CPU)** | [`TESTING.md`](TESTING.md) |
| NPU v2 (adaptive VMM) | Verified stand-alone (25/25) and **in the full SoC** (`NRV_NPU_V2`): W4A8 exit layer + automatic W8A8 escalation under an energy budget, decisions bit-exact | `sdk/examples/vmm_adaptive_demo` |
| NPU | **4x4 INT8 array, 4 MAC/cycle** (one input value per cycle to all rows; not a systolic data flow) (row-parallel, column-serial), bias + ReLU. Not 16x16. Control logic rewritten; 200 random GEMVs bit-exact | `sim/tb_axi4_npu_double_buffer.v` |
| NPU peak throughput | 4 MAC/cycle x 2 ops x f = **0.10 GOPS @ 12.5 MHz, 0.20 GOPS @ 25 MHz** (theoretical; per-tile overhead not included) | `docs/TIMING_REPORT.md` §4 |
| Measured NPU speed-up (16x16 INT8 GEMV, C driver over MMIO) | **0.73x - the NPU path is currently *slower* than plain RV32IM code** (4368 vs 3174 cycles). Only 112 of 4368 cycles are MAC cycles; the rest is CPU <-> NPU data movement | `build/regress/tb_soc_top_pipeline.log` |
| DMA (MMIO @ 0x8000_6000, 2-D strides, bursts) | **Works in simulation** (was unreachable before: config port tied off). 64 words DMEM->NPU in 226 cycles vs ~600 cycles by CPU stores | T5/T9 |
| AXI4 interconnect (15 slaves) | Works; ready-gating and DECERR bugs fixed | T8 |
| L2 "MESI" cache, SD/MMC, Ethernet, SPI/QSPI, MIPI CSI-2 | **Stubs** (return `0xDEADBEEF`) | [`MEMORY_MAP.md`](MEMORY_MAP.md) |
| USB host | **Stub-level** (registers only, no PHY) | |
| SDRAM controller | RTL exists but **pins are not connected** to the board top | |
| FPGA (DE2-115) | **MEASURED, Quartus 24.1, 19 Dec 2026** (after the DMEM / NPU-RAM block-RAM inference fix; the first compile needed 527,079 LEs and did not fit): legacy NPU **15,186 LEs (13 %), 7,563 regs, 115 M9K, 24 mults**; NPU v2.0 build 20,032 LEs, 8,965 regs, 121 M9K, 40 mults | `docs/AREA_REPORT.md` §0, `docs/BOARD_STEPS_QUARTUS.md` |
| Fmax | **MEASURED** slow 85C: legacy 52.37 MHz (25 MHz run, +12.72 ns slack) / 54.71 MHz (50 MHz run, **+1.72 ns: 50 MHz supported**); NPU v2.0 42.64 MHz (stays at 25 MHz until v2.1 PIPE_RECOMB is compiled) | `docs/TIMING_REPORT.md` §0 |
| Power | **PowerPlay vectorless estimate** (not a measurement): 253.5 mW @25 MHz (dyn 83.6 / static 103.3 / I/O 66.6), 327.6 mW @50 MHz, NPU v2.0 265.6 mW @25 MHz. Board measurement kit (INA226 + `tools/energy`) ready, not yet run | `docs/ENERGY_METHOD.md` |
| Low power (WFI + PMU) | **Works in simulation** (Dec 2026): WFI clock-gates the drained core (FPGA: pipeline clock enable; `NRV_ASIC`: ICG), precise wake-up (mepc = wfi+4); PMU at 0x8000_5000 with block clock enables, sleep/active counters, ENERGY_LEVEL/POLICY | `sdk/examples/pmu_wfi_selftest` (also on the `NRV_ASIC` build) |
| Always-on vibration (flagship app) | **Works in full-SoC simulation**: ADXL345 over soft I2C -> CWRU 1-D CNN; bit-plane cascade EXIT / ESCALATE / ACCEPT_CHEAP / SKIP driven by PMU.ENERGY_LEVEL, bit-exact vs golden; NPU v2.1 BP backend | `sdk/examples/always_on_vibration` |
| Area | Yosys generic-cell counts only (not Cyclone LEs) | `docs/AREA_REPORT.md` |
| Previously claimed 25.6 GOPS, 94.2% MAC utilisation, 657.9x / 95.1x speed-ups, <420 mW | **Withdrawn** - they described a 16x16 design that was never built or measured | [`history/IEEE_Case_Study_DRAFT_Edge_AI_Quantized_GEMM.md`](history/IEEE_Case_Study_DRAFT_Edge_AI_Quantized_GEMM.md) |

---

## What is inside

### CPU (`rtl/cpu_core_pipeline.v` + `alu`, `control_unit`, `reg_file`, `imm_gen`, `mul_div_unit`, `csr`, `l1_icache`, `l1_dcache`, `branch_predictor`)
* 5 stages IF/ID/EX/MEM/WB, full forwarding, load-use interlock, multi-cycle MUL/DIV.
* Static not-taken branch handling (a BTB/gshare table is trained behind `ENABLE_BRANCH_PREDICTOR`, but its prediction is **not connected** to fetch: no effect).
* M-mode CSRs incl. `mcycle`, `minstret`, `mhartid`, `misa` (counters added Dec 2026).
* Custom-0 opcode (`0x0B`): `npu.start` (DMA kick), `npu.wait` (waits for DMA done, interruptible).

### NPU (`rtl/axi4_npu_slave.v`, `rtl/npu_systolic_array.v`, `rtl/npu_local_ram.v`)
* 2 KB dual-port SRAM split into ping-pong buffers A/B; the CPU/DMA can fill one while the engine works on the other.
* 4-deep command queue, per-command buffer select, bias, ReLU, perf counters, IRQ pulse.
* y = act(W·x + b) for a 4x4 INT8 tile with INT32 accumulation, 33 engine cycles per tile.

### Bus and peripherals
* 2-level AXI4 arbitration (CPU0/CPU1, then CPU/DMA/USB) and a generated 1->15 interconnect (`scripts/gen_axi4_interconnect.py`).
* DMEM 32 KB, private 32 KB IMEM per hart, GPIO, UART (115200), 64-bit timer, 8-digit 7-segment, DMA.
* Full map: **[`MEMORY_MAP.md`](MEMORY_MAP.md)** (single source of truth).

### Software (`sw/`, `neuralrv_compiler.py`)
* `nrvc` ONNX -> INT8/INT4/bit-plane compiler with a bit-exact NumPy golden model ([`../compiler/README.md`](../compiler/README.md)).
* `nrv_nn` INT8 kernel library with CPU, legacy-NPU, NPU v2 (bus) and CFU backends.
* C SDK with drivers, startup, printf and 21 examples ([`../sdk/README.md`](../sdk/README.md)); Arduino core on top.
