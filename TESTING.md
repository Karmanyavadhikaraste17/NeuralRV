# NeuralRV - test status

**Last full run: 19 Dec 2026**, `./run_all_tests.sh --long` on Linux (2 vCPU container).
Re-run it on your PC and replace this table with your own result; the script
prints the same Markdown table at the end. Logs go to `build/test_all/`.

## Summary

| suite | command | result | detail | time |
|---|---|---|---|---:|
| rtl | `scripts/run_regression.sh` | **PASS** | 15 / 15 (elaboration x3 incl. `NRV_NPU_V2`, Verilator `-Wall` lint of every module + SoC with NPU v2, Yosys `check -assert`, 5 unit TBs, `soc_smoke` firmware on `soc_top` and on the board top at 50 MHz and 25 MHz/PLL) | 34 s |
| sdk | `sdk/sim/run_all.sh` | **PASS** | 12 / 12 C programs on the full SoC RTL (Verilator): hello_printf, blink, timer_interrupt, seg7_counter, npu_matvec_selftest, dht_anomaly (CPU), dht_anomaly (`USE_NPU=1`), uart_echo (RX IRQ), button_led, hw_selftest, vmm_adaptive_demo (SoC with `NRV_NPU_V2`), UART bootloader protocol v2 | 19 s (cached builds) |
| npu_v2 | `sim/npu_v2/run_all.sh --quick` | **PASS** | 25 / 25 (lint, requant/confidence/core/AXI-Lite/AXI4/CFU, Icarus + Verilator, N = 4 and 8, ASIC-ICG and baseline variants) | 76 s |
| compiler | `compiler/tests/run_all.py` | **PASS** | qmath (200 k random cases) + 5 op-coverage models x 200 inputs, reference C and NPU-emulated C bit-exact vs the golden model | 6 s |
| litex_cfu | `iverilog litex/sim/tb/tb_nrv_dot4.v litex/rtl/*.v` | **PASS** | 20,000 random CFU operations | 1 s |
| arduino | `arduino-cli compile` Blink, SerialEcho + Blink on the RTL | **PASS** | 3 / 3 | 25 s |
| sync | generated-file checks | **PASS** | `sdk/soc/gen_regs.py --check`, `sdk/include/nrv_vmm_regs.h` == `rtl/npu_v2/nrv_vmm_regs.h`, Arduino SDK copy current | 1 s |
| vibration (`--long`) | `sdk/examples/vibration_ee` on the SoC | **PASS** | 4 windows, bit-exact (early-exit and full outputs) | 96 s |

Extra cross-check: `hw_selftest` also passes under Icarus (`SIM=iverilog`,
1.23 M cycles, 2 min), so the result does not depend on Verilator.

Tool versions: Icarus Verilog 12.0, Verilator 5.020, Yosys 0.33,
riscv64-unknown-elf-gcc 13.2.0 + picolibc 1.8.6, Python 3.13 (numpy 2.5.3,
onnx 1.24.0, torch 2.16), arduino-cli 1.1.1. Not available here: Quartus (no
FPGA numbers), a DE2-115 board.

## End-to-end ML on the SoC (full RTL simulation, 25 MHz clock assumed)

Cycles are `mcycle` deltas measured by the firmware around one inference
(includes all CPU work, MMIO, cache misses). Outputs are compared byte for byte
with the nrvc numpy golden model.

| model | path | cycles / inference | time @ 25 MHz | check |
|---|---|---:|---:|---|
| DHT11 anomaly MLP (16 -> 16 -> 2, `sw/compiled_model.c`) | CPU (`nrv_fc_s8`) | **10,433** (10,355 - 10,625) | 0.42 ms | 24/24 bit-exact |
| same | legacy 4x4 NPU (`nrv_fc_s8_npu`, MMIO) | **30,947** | 1.24 ms | 24/24 bit-exact |
| Bearing-fault 1-D CNN with early exit (`vibnet_ee`, 487 k MAC full, 61.5 k MAC to the exit) | CPU, exit taken | **5.62 M** | 225 ms | bit-exact |
| same | CPU, full network | **15.32 M** | 613 ms | bit-exact |
| same | CPU, average over the 4 stored windows (2 exit) | 10.46 M | 418 ms | |
| same | legacy NPU + CPU, exit taken | 6.69 M | 268 ms | bit-exact |
| same | legacy NPU + CPU, full network | 41.6 M | 1.66 s | bit-exact |
| NPU v2 exit layer (4 classes, K = 16) | `vmm_adaptive_demo`, W4A8 pass only | 32 accelerator cycles (~550 CPU cycles incl. driver/MMIO) | | decisions, margins and accumulators match the C golden model |
| same | W4A8 + automatic W8A8 escalation | 71 accelerator cycles | | 3 of 8 inputs escalated, then the budget ran out (energy policy works) |
| same layer in plain C (W8A8) | CPU | ~996 cycles | | |

Findings from these numbers:
* The legacy 4x4 NPU is **slower** than the CPU for these models (3x for the MLP,
  2.7x for the CNN): every 16-MAC tile is staged word by word over MMIO. This is
  the documented memory-wall problem, now measured on real models.
* The CPU kernels need about 23 instructions per MAC (`instret` 12.4 M for one
  window = adaptive + full run = 549 k MAC). Faster `nrv_nn` inner loops are the cheapest speed-up.
* With the block-RAM caches a larger D-cache is almost free in logic:
  `CACHE_SETS=256` (8 KB/cache, experiment with a modified copy of the RTL)
  ran the full CNN in 11.79 M instead of 15.69 M cycles (-25 %) and the exit path in
  4.22 M instead of 5.76 M (window 0, single-window run).
* Early exit at the default threshold (24 int8 logit steps) saves 63 % of the
  cycles on windows that exit; in the training-set sweep (`models/vibration/RESULTS.md`)
  9 % of windows exit at that threshold, 50 % at threshold 8.

## Area / logic depth (Yosys, generic cells - not Cyclone IV LEs)

| | before 19 Dec | after (block-RAM caches) |
|---|---:|---:|
| SoC generic cells (flattened) | 138,579 | **57,433** |
| SoC flip-flops | 24,827 | **5,393** |
| RAM macros | 17 | 33 |
| `l1_dcache` logic depth (LUT4 levels) | 17 | **10** |
| `l1_icache` logic depth | 12 | **9** |

Reports: `docs/reports/yosys_area_soc_bram_caches.md`,
`docs/reports/yosys_depth_bram_caches.md` (`python3 scripts/yosys_report.py area|depth`).
Cost of the change: +1 cycle per I-miss, +2 per D-miss; 16x16 GEMV 3,174 -> 3,212
cycles (+1.2 %).

## Not verified here (needs your PC / the board)

* Quartus compile: LEs, whether every cache array really becomes M9K, Fmax / slack
  at 25 and 50 MHz, power (`docs/BOARD_STEPS_QUARTUS.md` has the procedure and a
  results table).
* Anything on the DE2-115 (UART output, LEDs, JTAG flashing via `make flash-jtag`).
* `vibration_ee` on the board needs DMEM initialised from `vibration_ee.dmem.hex`
  (`DMEM_INIT_HEX`), because its 13 KB of constants do not fit the IMEM dinit path.
* The LiteX/VexRiscv full-SoC benchmarks (`litex/sim/run_bench.py`) were not re-run in
  this round (only the CFU unit testbench); their last results are in `litex/RESULTS.md`.
* The ASIC flow (`asic/`) has its own tests and was not part of this run.
