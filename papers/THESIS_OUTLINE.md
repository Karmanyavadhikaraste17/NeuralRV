# NeuralRV: final-year thesis outline (B.Tech/B.E., graduation April 2028)

Working title: **"NeuralRV: An Open RISC-V SoC with a Confidence- and Energy-Gated INT8 NPU,
from RTL to FPGA and SKY130 Silicon"**

Rule for every chapter: each number keeps its evidence level (simulation, gate-level, post-layout
estimate, Quartus fitter, Quartus vectorless, board-measured, silicon-measured). The withdrawn
claims (25.6 GOPS, 94.2 % utilisation, 657.9x / 95.1x speed-ups, <420 mW) appear in the thesis only in the
"lessons" section, as withdrawn.

| # | Chapter | Content | Repo folders / files | Papers |
|---|---|---|---|---|
| 1 | Introduction | Edge AI on microcontroller-class SoCs; the memory wall; why tiny arrays; the questions (precision, gating, coupling, adaptive inference); contributions; list of publications | `README.md`, `docs/research/` | all |
| 2 | Background and related work | RV32IM pipelines; INT8 quantisation (TFLite/gemmlowp requant); systolic/weight-stationary arrays; precision-scalable MACs; zero gating; early exit and cascades; accelerator coupling; tinyML benchmarks; open EDA (LibreLane/OpenROAD, Tiny Tapeout) | `docs/research/research-gaps-verified.md`, `docs/research/research-gaps-first-survey.md`, `CONTRACTS.md` sections 1-3 | P1-P3 related work |
| 3 | The NeuralRV SoC (own core) | 5-stage RV32IM_Zicsr, forwarding/hazards, precise traps and interrupts, block-RAM L1 caches, AXI4 interconnect (14 slaves), DMA, peripherals, memory map; the Dec 2026 audit and bug fixes; WFI + PMU low power | `rtl/`, `docs/MEMORY_MAP.md`, `docs/RTL_FIXES.md`, `docs/ARCHITECTURE_*.md`, `sim/fw/`, `scripts/run_regression.sh` | - |
| 4 | FPGA implementation | Quartus flow, M9K inference fixes (DMEM lanes, NPU RAM), fit/timing/PowerPlay runs 1-4 (+ v2.1 runs), 25 vs 50 MHz, CACHE_SETS=256 trade-off; board bring-up; JTAG flashing | `synth/`, `docs/QUARTUS_RESULTS.md`, `docs/BOARD_STEPS_QUARTUS.md`, `docs/TIMING_REPORT.md`, `docs/AREA_REPORT.md`, `sdk/tools/flash_jtag.py` | P1 section VI, P3 section V |
| 5 | Software stack | `nrvc` ONNX -> INT8 compiler with bit-exact golden model; `nrv_nn` kernels and the backend hook; C SDK (drivers, printf, 16 examples); Arduino core; test strategy (bit-exact everywhere) | `compiler/`, `neuralrv_compiler.py`, `sw/nrv_nn/`, `sdk/`, `arduino/`, `docs/TESTING.md` | P3 section II |
| 6 | The legacy NPU and the memory wall | 4x4 INT8 array, ping-pong SRAM, command queue; measured 0.73x vs CPU on a GEMV, 112 of 4,368 cycles are MACs; DHT MLP 3x and CNN 2.7x slower than the CPU; lessons | `rtl/axi4_npu_slave.v`, `rtl/npu_systolic_array.v`, `TESTING.md` | P3 section V |
| 7 | NPU v2 / v2.1: adaptive VMM | W8A8/W4A8 datapath, zero-skip with operand isolation (and the `w_be` finding), row ICG, requantiser, confidence unit; v2.1 bit-plane escalation with ACCRAM, the decision unit and the energy-level input; PIPE_RECOMB / DP_RESET; verification (38/38 suites, about 258 k checks per simulator, mutation testing, exhaustive bit-plane proof) | `rtl/npu_v2/`, `sim/npu_v2/` (`RESULTS.md`, `RESULTS_v2_1.md`, `bp_proof.py`), `CONTRACTS.md` section 5 | P2 sections II-III |
| 8 | ASIC: SKY130 Tiny Tapeout slice | LibreLane flow, area/timing/power (v2.0 post-route, v2.1 post-GRT), VCD power method and why vectorless is wrong, the TT submission package, GF180 note; **silicon results if TTSKY27a chips return** | `asic/` (`README.md`, `tt_submission/`, `scripts/`, `results/`) | P1 section III, P2 section IV |
| 9 | Precision scaling and zero gating on a tiny array (Gaps 3 + 5) | pJ/MAC tables, break-even 4-bit fraction f*, zero-skip negative result, real-layer utilisation (spatial vs temporal), CWRU per-inference energy | `asic/README.md`, `sim/npu_v2/RESULTS.md`, `models/flagship_study/` | **P1** |
| 10 | Confidence- and energy-gated bit-plane cascade (Gap 1, flagship) | exactness proof, p* (RTL model and post-layout), real-data study vs tuned static mixed precision, energy policy, SoC always-on application; honest negative result on easy data | `models/flagship_study/`, `models/vibration/`, `sdk/examples/always_on_vibration/`, `tools/energy/` | **P2** |
| 11 | Open platform and coupling study (Gaps 4 + 8) | VexRiscv/LiteX SoC with both NPU ports, per-layer crossover rule, whole-model CWRU, Amdahl cap, reproducibility | `litex/` (`RESULTS_v2.md`, `sim/`, `boards/`, `sw/`) | **P3** |
| 12 | Energy measurement | three levels (estimate, INA226 board, post-layout/silicon), observer effect, results template filled with board data | `docs/ENERGY_METHOD.md`, `tools/energy/`, `sdk/examples/power_monitor/` | all (board TODOs) |
| 13 | Conclusion and future work | what worked, what did not (and why that is a result), future: im2col/requant on the accelerator, N=8, KWS/MIMII, per-machine adaptation (Gap 6), shared wake-up cascade (Gap 7) | `PROJECT_STATUS.md` | - |
| A | Appendices | memory map, register maps (`nrv_vmm_regs.h`), contracts, test logs, tool versions, how to reproduce every table | `docs/MEMORY_MAP.md`, `sdk/include/`, `CONTRACTS.md`, `TESTING.md`, `run_all_tests.sh` | - |

## Figures to (re)use
* `litex/coupling_crossover.png`, `litex/cwru_models.png` (ch. 11)
* `models/flagship_study/pareto_*_sky130.png`, `policy_*.png` (ch. 9, 10)
* `asic/results/sky130_*_50/layout.png` (ch. 8)
* To draw: SoC block diagram, NPU v2.1 datapath with the hi/lo passes, decision-unit FSM,
  evidence-level pyramid (simulation -> post-layout -> board -> silicon).

## Writing schedule (fits `PROJECT_STATUS.md`)
* Jan-Mar 2027: chapters 3, 5, 6 (the material is stable).
* After AICAS (Apr 2027): chapter 9.
* After the TT submission (May 2027): chapters 7, 8.
* Sep-Oct 2027 (with ISCAS): chapters 10, 11.
* Jan-Mar 2028: chapters 1, 2, 4, 12, 13; silicon results in 8/10 if they are available.
