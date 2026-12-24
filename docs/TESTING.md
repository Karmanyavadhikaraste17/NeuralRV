# NeuralRV - test status

**Last full run: 25 Dec 2026 (v0.5.0)**, `./run_all_tests.sh`, Linux (Icarus 12.0, Verilator 5.020, Yosys 0.33,
riscv64-unknown-elf-gcc 13.2.0, Python 3.13, arduino-cli 1.1.1): **all suites pass**.

| suite | result | detail | time |
|---|---|---|---:|
| rtl | **PASS** | 17 / 17 | 47 s |
| sdk | **PASS** | 27 / 27 programs on the RTL, now with `nrv_hello`, `nrv_cookbook` (with and without the array), `nrv_pragma`, `kws_speech USE_ARRAY=1` | 246 s |
| npu_v2 | **PASS** | 38 / 38 | 140 s |
| compiler | **PASS** | qmath + 5 op-coverage + bit-plane models, bit-exact with the new `nrv_nn` kernels | 21 s |
| litex_cfu, litex | **PASS** | 20,000 CFU operations; 23 / 23 | 132 s |
| arduino | **PASS** | 3 / 3 | 30 s |
| sync, tools | **PASS** | generated files and copies up to date; 8 tool checks | 0 s |
| **libnrv** | **PASS** | `sw/nrv/tests/run_tests.py`: 6 groups | 40 s |

Checked by hand in addition: `nrv_cookbook` on the RTL with 8x8 and 16x16 arrays and on the LiteX simulation, all five parts (every
result equal to plain C); builds of `nrv_hello`, `nrv_cookbook`, `nrv_pragma`, `kws_speech USE_ARRAY=1` and the Arduino NRV sketches with xPack
riscv-none-elf-gcc 14.2.0 and 15.2.0 and newlib, the toolchain used on Windows, and runs of the first three of these images on the RTL.

## Run of 20 Dec 2026 (v0.4.0)

`./run_all_tests.sh` on a fresh clone, Linux (Icarus 12.0,
Verilator 5.020, Yosys 0.33, riscv64-unknown-elf-gcc 13.2.0, Python 3.13): **all suites pass**
(arduino skipped: arduino-cli not installed in that container). The same run on Windows (student's PC,
xPack riscv-none-elf-gcc 15.2.0) passed the SDK builds of all examples and the three compiler suites.
Re-run it on your PC; the script prints the same Markdown table at the end. Logs go to `build/test_all/`.

| suite | result | detail |
|---|---|---|
| rtl | **PASS** | 17 / 17 |
| sdk | **PASS** | 22 / 22, including **`kws_speech`**: the trained Speech Commands DS-CNN-32 (W4A8) on a real clip, every logit bit-exact, 26.85 M cycles |
| npu_v2 | **PASS** | 38 / 38 |
| compiler | **PASS** | qmath + 5 op-coverage models, ref + NPU-emul, bit-exact |
| litex_cfu | **PASS** | 20,000 random CFU operations |
| litex | **PASS** | 23 / 23 |
| sync, tools | **PASS** | generated files up to date; 8 tool checks |
| Tiny Tapeout slice (`asic/tt_submission/test`, cocotb) | **PASS** | v2.1b (confidence register, split requantiser adds, `DEC_PIPE`): 200 random + 200 bit-plane jobs per seed, several seeds, 0 errors; `tb_requant_mc.v` 1,000,000 vectors bit-exact |

The detailed tables below are from the previous full run (`--long`, 20 Dec 2026 00:17); the
numbers have not changed except for the additions above.

## Summary

| suite | command | result | detail | time |
|---|---|---|---|---:|
| rtl | `scripts/run_regression.sh` | **PASS** | 17 / 17: elaboration x3 (incl. `NRV_NPU_V2`), Verilator `-Wall` lint of every module + SoC with NPU v2 + SoC with `NEURALRV_QUARTUS_BRAM`/`NRV_ASIC`, Yosys `check -assert`, 5 unit TBs, `soc_smoke` on `soc_top`, board top 50 MHz and 25 MHz/PLL, and on the **Quartus block-RAM DMEM path** (`tb_soc_top_quartus_bram`) | 36 s |
| sdk | `sdk/sim/run_all.sh` | **PASS** | 21 / 21 on the full SoC RTL (Verilator): the 12 earlier programs + `pmu_wfi_selftest` (FPGA and **`NRV_ASIC`** builds), `sensors_selftest` (soft I2C, INA226, ADXL345, soft SPI), `power_monitor` + `ina226_logger.py`, **`always_on_vibration`** x3 (INT4 CPU, bit-plane cascade CPU, cascade with NPU v2.1 BP backend), `estimate.py`, logger self-test | 105 s |
| npu_v2 | `sim/npu_v2/run_all.sh --quick` | **PASS** | 38 / 38 (engineer A, v2.1 bit-plane) | 108 s |
| compiler | `compiler/tests/run_all.py` | **PASS** | qmath + 5 op-coverage models, ref + NPU-emul, bit-exact | 16 s |
| litex_cfu | `iverilog litex/sim/tb/tb_nrv_dot4.v litex/rtl/*.v` | **PASS** | 20,000 random CFU operations | 0 s |
| arduino | `arduino-cli compile` | SKIP here | arduino-cli not installed in this container | |
| sync | generated-file checks | **PASS** | register map (incl. PMU), `nrv_vmm_regs.h` copy (v2.1), Arduino SDK copy | 1 s |
| tools | `scripts/test_tools.py` | **PASS** | 8 checks: elf2hex DMEM lanes, flash_jtag byte-lane MIF updater, ina226_logger (self-test + sim log), estimate.py (FPGA + ASIC YAML) | 0 s |
| vibration (`--long`) | `sdk/examples/vibration_ee` on the SoC | **PASS** | 4 windows bit-exact; adaptive 6.88 M / full 10.84 M cycles | 65 s |

### Low power and the always-on application (full-SoC simulation, 25 MHz)

| test | result |
|---|---|
| WFI + timer IRQ | ISR once, **mepc = wfi + 4**, 2,907 sleep cycles of which 2,904 with the core clock enable low |
| WFI with MIE = 0 | wakes without a trap after 1,899 cycles; ISR runs when MIE is set |
| WFI with IRQ already pending | no sleep (0 cycles) |
| `NRV_ASIC` build | same results and cycle counts; core-0 ICG suppressed 44,790 clock edges |
| 10 timer periods of 5,000 cycles, 500 cycles of work | duty 22.8 % (active 11,803 / sleep 39,995) |
| soft I2C, INA226 model | busy 60.0 mA / sleeping 21.7 mA at 3.3 V; CURRENT register within 0.1 % of shunt/R |
| ADXL345 read_x (soft I2C, "400 kHz") | ~12 k cycles = 0.5 ms per sample at 25 MHz (MMIO-bound) |

`always_on_vibration` (CWRU noisy test windows, shortened windows = last 64 samples per
window over I2C, energy levels 100/100/20/5, MIN_LEVEL 30, SKIP_LEVEL 10; all decisions
and logits equal to the nrvc golden model):

| build | model | per-window result | inference cycles |
|---|---|---|---|
| CPU | `vibnet_cwru_s_w4` (INT4) | 4/4 match | 4.97 M (199 ms @ 25 MHz) |
| CPU cascade | `vibnet_cwru_s_bp` | EXIT, ESCALATE, ACCEPT_CHEAP, SKIP - 4/4 match | 5.37 M cheap, 10.64 M escalated, 260 skip |
| NPU v2.1 BP backend | `vibnet_cwru_s_bp` | same decisions, 4/4 match; 997 BP jobs, 16 cross-checked vs C, 0 mismatch | 3.98 M cheap, 8.73 M escalated (**1.35x / 1.22x faster**); accelerator busy only 217 k cycles |

Extra cross-check: `hw_selftest` also passes under Icarus (`SIM=iverilog`,
1.23 M cycles, 2 min), so the result does not depend on Verilator.

Tool versions: Icarus Verilog 12.0, Verilator 5.020, Yosys 0.33,
riscv64-unknown-elf-gcc 13.2.0 + picolibc 1.8.6, Python 3.13 (numpy 2.5.3,
onnx 1.24.0, torch 2.16). Quartus numbers come from the student's PC (19 Dec 2026,
`docs/BOARD_STEPS_QUARTUS.md`); not available here: a DE2-115 board.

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

* Quartus: fit / timing / PowerPlay were measured on the student's PC on 19 Dec 2026
  **before** the wave-3 RTL (PMU, WFI, I2C pins) was added - recompile and re-record.
  The `NEURALRV_QUARTUS_BRAM` lane files and the new `flash_jtag.py` MIF updater are
  verified here only in simulation / with synthetic .mif files.
* The DE2-115 I2C pins (`NRV_BOARD_I2C`, PIN_AB22 / PIN_AC15) are taken from memory of the
  board manual - verify before connecting sensors. No real INA226 / ADXL345 / MPU-6050 was
  used: the drivers are verified against the behavioural models only (MPU-6050: not at all).
* No energy number from a board exists; all µJ figures are level-1 estimates
  (`docs/ENERGY_METHOD.md`).
* Anything on the DE2-115 (UART output, LEDs, JTAG flashing via `make flash-jtag`).
* `vibration_ee` on the board needs DMEM initialised from `vibration_ee.dmem.hex`
  (`DMEM_INIT_HEX`), because its 13 KB of constants do not fit the IMEM dinit path.
* The LiteX/VexRiscv full-SoC benchmarks (`litex/sim/run_bench.py`) were not re-run in
  this round (only the CFU unit testbench); their last results are in `litex/RESULTS.md`.
* The ASIC flow (`asic/`) has its own tests and was not part of this run.
