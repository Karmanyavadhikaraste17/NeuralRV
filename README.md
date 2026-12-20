<div align="center">

# NeuralRV: Full-Stack Edge AI SoC (student project)
**A from-scratch RISC-V SoC with a small INT8 NPU, built step by step: single-cycle -> pipeline -> caches -> AXI4 bus -> NPU -> DMA -> C/Python toolchain**

![Verilog](https://img.shields.io/badge/Language-Verilog-blue.svg)
![Arch](https://img.shields.io/badge/CPU-RV32IM__Zicsr_5--stage-red.svg)
![NPU](https://img.shields.io/badge/NPU-4x4_INT8_(4_MAC%2Fcycle)-green.svg)
![FPGA](https://img.shields.io/badge/FPGA-DE2--115_Cyclone_IV-orange.svg)
![Tests](https://img.shields.io/badge/run__all__tests-7%2F7_suites_pass-brightgreen.svg)

</div>

---

## Start here (updated 19 Dec 2026)

**Run everything:** `./run_all_tests.sh` (Linux / WSL / Git-Bash; ~8 min; skips what
your PC lacks). Latest results, cycle counts and tool versions: **[`TESTING.md`](TESTING.md)**.

| Folder / file | One-line purpose |
|---|---|
| [`rtl/`](rtl/) | Verilog of the SoC: 5-stage RV32IM_Zicsr cores, block-RAM L1 caches, AXI4 bus, legacy 4x4 INT8 NPU, DMA, GPIO/UART/timer(+interrupt block)/7-seg |
| [`rtl/npu_v2/`](rtl/npu_v2/README.md) | Confidence/energy-adaptive VMM (W4A8 cheap pass -> hardware margin -> W8A8 escalation, zero-skip, counters); drop-in for slot 4 with `` `define NRV_NPU_V2 `` |
| [`sdk/`](sdk/README.md) | **Write C like on an Arduino/ESP32**: startup, linker script, drivers (`nrv_gpio/uart/timer/irq/npu/vmm/dma`), printf, 11 examples, `make APP=... sim / flash-jtag` |
| [`arduino/`](arduino/README.md) | Arduino IDE / arduino-cli board package (`pinMode`, `digitalWrite`, `Serial`, ...) built on the SDK |
| [`compiler/`](compiler/README.md) + `neuralrv_compiler.py` | `nrvc`: ONNX -> INT8 (TFLite-exact requant) -> C for `sw/nrv_nn`, plus a bit-exact numpy golden model |
| [`models/`](models/) | Trained models + their compiled C: DHT11 anomaly MLP, bearing-fault 1-D CNN with early exit (vibration), KWS DS-CNN |
| [`sw/`](sw/) | `nrv_nn` INT8 kernel library (CPU + NPU paths), legacy HAL, `compiled_model.c`, bootloader |
| [`sim/`](sim/) | RTL unit/SoC testbenches (`sim/fw` self-test firmware); [`sim/npu_v2/`](sim/npu_v2/RESULTS.md) NPU v2 verification + energy evidence |
| [`scripts/`](scripts/) | `run_regression.sh` (RTL), `yosys_report.py` (area/logic depth), firmware build helpers |
| [`litex/`](litex/README.md) | Same INT8 datapath on VexRiscv + LiteX: tight (CFU) vs loose (MMIO) coupling study, DE2-115/Arty targets |
| [`asic/`](asic/) | ASIC (open PDK) flow for the accelerator - see its own README |
| [`synth/`](synth/) | Quartus project for the DE2-115 (`NeuralRV_DE2_115.qpf/.qsf/.sdc`) |
| [`docs/`](docs/) | `MEMORY_MAP` (single source of truth), `RTL_FIXES`, `TIMING_REPORT`, `AREA_REPORT`, `BOARD_STEPS_QUARTUS`, `reports/` |
| [`tools/`](tools/) | `flash_uart.py` (UART loader), `verify_requirements.py` (older checker) |
| [`legacy/`](legacy/README.md) | Old one-off scripts kept for history (not used) |
| `CONTRACTS.md` | Bit-exact integer math / weight-format / early-exit contracts every layer follows |

### What to do on your Windows PC

1. **Tools:** Quartus Prime Lite 24.1 (Cyclone IV E), xPack `riscv-none-elf-gcc`
   (add its `bin` to PATH), Python 3 (+ `pip install numpy onnx onnxruntime torch`
   for the compiler), Git-Bash or WSL2 (for the `.sh` scripts; Icarus/Verilator in
   WSL for simulation), optionally Arduino IDE 2 / arduino-cli.
2. **Check the repo on your PC:** `./run_all_tests.sh` in WSL (or at least
   `make -C sdk APP=examples/hello_printf` in Git-Bash to prove the toolchain).
3. **FPGA build:** follow [`docs/BOARD_STEPS_QUARTUS.md`](docs/BOARD_STEPS_QUARTUS.md):
   `scripts/build_sim_fw.sh build/fw`, open `synth/NeuralRV_DE2_115.qpf`, compile
   (25 MHz PLL), read *Fitter > RAM Summary* (caches must be M9K) and the setup
   slack, program over USB-Blaster, expect `NRV OK` on the serial port.
4. **Your own C program:** `make -C sdk APP=examples/blink flash-jtag`
   (`printf` -> RS-232 115200 8N1). Start from any folder in `sdk/examples/`.
5. **Arduino:** copy `arduino/hardware` into your sketchbook `hardware/` folder
   (details in `arduino/README.md`), board "NeuralRV DE2-115", upload = JTAG.
6. **NPU v2 on the board (optional):** uncomment `VERILOG_MACRO "NRV_NPU_V2=1"` in the
   .qsf, recompile, flash `sdk/examples/vmm_adaptive_demo`.
7. Quartus fit/timing/PowerPlay numbers (19 Dec 2026) are in `docs/BOARD_STEPS_QUARTUS.md`.
   Still to record there: the board test and a **measured** power
   (INA226 kit, `docs/ENERGY_METHOD.md`).

---

## Status as of Dec 2026

I built NeuralRV one block at a time as I learned each topic. In December 2026 the
whole tree went through an honest audit: an open-source regression was added,
real bugs were fixed, and every number in the docs was checked against the RTL.
This table is the current truth; anything not in it should be treated as a goal,
not a result.

| Item | Status | Evidence |
|---|---|---|
| RV32IM_Zicsr 5-stage pipeline (forwarding, load-use stall, M-mode traps) | **Works in simulation** | `sim/fw/soc_smoke.c` T1/T7 via `scripts/run_regression.sh` |
| Dual core | Two harts instantiated; **no coherence**, hart 1 must be parked via `mhartid` (added Dec 2026) | `docs/MEMORY_MAP.md` §2 |
| L1 I/D caches (2-way, write-through D) | Work in simulation; I-cache refill bug fixed; **tag/data arrays now block-RAM inferable** (SoC flip-flops 24.8k -> 5.4k in Yosys, 19 Dec 2026) | `docs/RTL_FIXES.md` E6 |
| Interrupts / traps | **Precise** interrupts (fixed 19 Dec 2026), illegal-instruction trap, NPU + DMA done interrupts via a small interrupt block at 0x8000_2100 | `sdk/examples/hw_selftest`, `timer_interrupt` |
| C SDK + Arduino core | Works in full-SoC simulation: 11 examples incl. interrupts, NPU, DMA, trained models; Arduino `Blink`/`SerialEcho` build and run | `sdk/sim/run_all.sh`, `TESTING.md` |
| End-to-end ML on the SoC | DHT anomaly MLP bit-exact vs golden model: **10.4 k cycles/inference CPU, 30.9 k on the legacy NPU**; bearing-fault CNN with early exit: **5.6 M cycles exited / 15.3 M full (CPU)** | `TESTING.md` |
| NPU v2 (adaptive VMM) | Verified stand-alone (25/25) and **in the full SoC** (`NRV_NPU_V2`): W4A8 exit layer + automatic W8A8 escalation under an energy budget, decisions bit-exact | `sdk/examples/vmm_adaptive_demo` |
| NPU | **4x4 INT8 weight-stationary array, 4 MAC/cycle** (row-parallel, column-serial), bias + ReLU. Not 16x16. Control logic rewritten; 200 random GEMVs bit-exact | `sim/tb_axi4_npu_double_buffer.v` |
| NPU peak throughput | 4 MAC/cycle x 2 ops x f = **0.10 GOPS @ 12.5 MHz, 0.20 GOPS @ 25 MHz** (theoretical; per-tile overhead not included) | `docs/TIMING_REPORT.md` §4 |
| Measured NPU speed-up (16x16 INT8 GEMV, C driver over MMIO) | **0.73x - the NPU path is currently *slower* than plain RV32IM code** (4368 vs 3174 cycles). Only 112 of 4368 cycles are MAC cycles; the rest is CPU <-> NPU data movement | `build/regress/tb_soc_top_pipeline.log` |
| DMA (MMIO @ 0x8000_6000, 2-D strides, bursts) | **Works in simulation** (was unreachable before: config port tied off). 64 words DMEM->NPU in 226 cycles vs ~600 cycles by CPU stores | T5/T9 |
| AXI4 interconnect (14 slaves) | Works; ready-gating and DECERR bugs fixed | T8 |
| L2 "MESI" cache, SD/MMC, Ethernet, SPI/QSPI, MIPI CSI-2 | **Stubs** (return `0xDEADBEEF`) | `docs/MEMORY_MAP.md` |
| USB host | **Stub-level** (registers only, no PHY) | |
| SDRAM controller | RTL exists but **pins are not connected** to the board top | |
| FPGA (DE2-115) | **MEASURED, Quartus 24.1, 19 Dec 2026** (after the DMEM / NPU-RAM block-RAM inference fix; the first compile needed 527,079 LEs and did not fit): legacy NPU **15,186 LEs (13 %), 7,563 regs, 115 M9K, 24 mults**; NPU v2.0 build 20,032 LEs, 8,965 regs, 121 M9K, 40 mults | `docs/AREA_REPORT.md` §0, `docs/BOARD_STEPS_QUARTUS.md` |
| Fmax | **MEASURED** slow 85C: legacy 52.37 MHz (25 MHz run, +12.72 ns slack) / 54.71 MHz (50 MHz run, **+1.72 ns: 50 MHz supported**); NPU v2.0 42.64 MHz (stays at 25 MHz until v2.1 PIPE_RECOMB is compiled) | `docs/TIMING_REPORT.md` §0 |
| Power | **PowerPlay vectorless estimate** (not a measurement): 253.5 mW @25 MHz (dyn 83.6 / static 103.3 / I/O 66.6), 327.6 mW @50 MHz, NPU v2.0 265.6 mW @25 MHz. Board measurement kit (INA226 + `tools/energy`) ready, not yet run | `docs/ENERGY_METHOD.md` |
| Low power (WFI + PMU) | **Works in simulation** (Dec 2026): WFI clock-gates the drained core (FPGA: pipeline clock enable; `NRV_ASIC`: ICG), precise wake-up (mepc = wfi+4); PMU at 0x8000_5000 with block clock enables, sleep/active counters, ENERGY_LEVEL/POLICY | `sdk/examples/pmu_wfi_selftest` (also on the `NRV_ASIC` build) |
| Always-on vibration (flagship app) | **Works in full-SoC simulation**: ADXL345 over soft I2C -> CWRU 1-D CNN; bit-plane cascade EXIT / ESCALATE / ACCEPT_CHEAP / SKIP driven by PMU.ENERGY_LEVEL, bit-exact vs golden; NPU v2.1 BP backend | `sdk/examples/always_on_vibration` |
| Area | Yosys generic-cell counts only (not Cyclone LEs) | `docs/AREA_REPORT.md` |
| Previously claimed 25.6 GOPS, 94.2% MAC utilisation, 657.9x / 95.1x speed-ups, <420 mW | **Withdrawn** - they described a 16x16 design that was never built or measured | `IEEE_Case_Study_DRAFT_Edge_AI_Quantized_GEMM.md` |

---

## What is inside

### CPU (`rtl/cpu_core_pipeline.v` + `alu`, `control_unit`, `reg_file`, `imm_gen`, `mul_div_unit`, `csr`, `l1_icache`, `l1_dcache`, `branch_predictor`)
* 5 stages IF/ID/EX/MEM/WB, full forwarding, load-use interlock, multi-cycle MUL/DIV.
* Static not-taken branch handling (a BTB/gshare predictor exists behind `ENABLE_BRANCH_PREDICTOR`, default off).
* M-mode CSRs incl. `mcycle`, `minstret`, `mhartid`, `misa` (counters added Dec 2026).
* Custom-0 opcode (`0x0B`): `npu.start` (DMA kick), `npu.wait` (barrier on DMA done).

### NPU (`rtl/axi4_npu_slave.v`, `rtl/npu_systolic_array.v`, `rtl/npu_local_ram.v`)
* 2 KB dual-port SRAM split into ping-pong buffers A/B; the CPU/DMA can fill one while the engine works on the other.
* 4-deep command queue, per-command buffer select, bias, ReLU, perf counters, IRQ pulse.
* y = act(W·x + b) for a 4x4 INT8 tile with INT32 accumulation, 33 engine cycles per tile.

### Bus and peripherals
* 2-level AXI4 arbitration (CPU0/CPU1, then CPU/DMA/USB) and a generated 1->14 interconnect (`scripts/gen_axi4_interconnect.py`).
* DMEM 32 KB, private 32 KB IMEM per hart, GPIO, UART (115200), 64-bit timer, 8-digit 7-segment, DMA.
* Full map: **`docs/MEMORY_MAP.md`** (single source of truth).

### Software (`sw/`, `neuralrv_compiler.py`)
* Bare-metal C HAL (UART, GPIO, NPU, DHT11), UART bootloader, ONNX -> INT8 -> C generator.
* Being reworked in parallel (SDK, requantisation, Arduino-style C API); see that work's own docs.

---

## Quick start (no FPGA needed)

Requirements: `iverilog` (>= 11), `verilator` (>= 5), `python3`, a RISC-V GCC
(`riscv-none-elf-gcc` or `riscv64-unknown-elf-gcc`), optionally `yosys`.

```bash
scripts/run_regression.sh          # elaborate + lint + yosys check + 5 unit TBs + 3 firmware-driven SoC tests
python3 scripts/yosys_report.py depth   # logic-depth ranking (timing proxy)
python3 scripts/yosys_report.py area    # generic-cell area per module
```

Logs land in `build/regress/`. The SoC test prints the measured GEMV cycle
counts and data-movement costs.

## On the board (DE2-115, Quartus Prime 24.1 Lite)

See **`docs/BOARD_STEPS_QUARTUS.md`**. Short version: build `build/fw/program.hex`
with `scripts/build_sim_fw.sh build/fw`, open `synth/NeuralRV_DE2_115.qpf`,
compile (top = `fpga_top_pipeline`, ALTPLL, 25 MHz), check timing, program,
and look for LEDG[3:0] all on and `NRV OK` on the serial port.

---

## Repository layout
See the **Start here** table at the top.

## History
The full story of how this grew (and the bugs on the way) is in
`NEURALRV_ULTIMATE_GUIDE_AND_HISTORY.md`. The Dec 2026 audit is summarised in
`docs/RTL_FIXES.md`.

## License
MIT.
