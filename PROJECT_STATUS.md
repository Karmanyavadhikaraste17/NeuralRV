# NeuralRV: project status (20 Dec 2026)

**In one sentence:** the SoC, the adaptive NPU, the software stack, an ASIC slice and three paper
drafts exist and are verified in simulation and by tools. **Nothing has been measured on a board or on
silicon yet**, and that is the main gap before any paper is submitted.

## What exists
* **Own SoC** (`rtl/`): 5-stage RV32IM_Zicsr (two harts, no coherence), block-RAM caches, AXI4 bus, DMA,
  GPIO/UART/timer/7-seg, interrupt block, WFI + PMU low power, legacy 4x4 INT8 NPU.
* **NPU v2.1** (`rtl/npu_v2/`): W8A8 / W4A8 / bit-plane VMM, zero-skip, requantiser, confidence unit,
  hardware EXIT / ESCALATE / ACCEPT_CHEAP / SKIP decisions with an energy-level input; CFU and bus ports.
* **Software:** `nrvc` ONNX -> INT8 compiler with a bit-exact golden model, `nrv_nn` kernels, C SDK
  (15 examples), Arduino core, LiteX/VexRiscv platform (`litex/`).
* **Models on real data:** CWRU bearing-fault CNNs (INT8 / INT4 / bit-plane). The KWS model exists, but
  without Speech Commands data (download blocked).
* **ASIC:** SKY130 Tiny Tapeout 8x2 slice (v2.1) and a ready TT submission package (`asic/tt_submission/`).
* **Papers:** `papers/P1` (AICAS 2027), `papers/P2` (flagship, ISCAS 2028), `papers/P3` (platform),
  and `papers/THESIS_OUTLINE.md`.

## What is verified, and how
| Claim | Method |
|---|---|
| CPU, caches, bus, DMA, interrupts, WFI/PMU work | RTL simulation, `run_all_tests.sh`: all suites PASS (20 Dec 2026) |
| All 15 SDK programs incl. the always-on CWRU app run correctly | full-SoC Verilator simulation, outputs bit-exact vs golden model |
| Bit-plane escalation == W8A8, bit for bit | mathematical proof + exhaustive check (15.7 M products) + about 258 k RTL checks per simulator |
| Compiler requantisation and ops are exact | 200 k cases + 5 models, host C == NumPy golden |
| Fits the DE2-115 and meets timing (legacy 25 and 50 MHz; NPU v2.0 at 25 MHz) | **Quartus 24.1 fitter/STA on the student's PC** (19 Dec): 15,186 LEs, 115 M9K; Fmax 52-55 MHz |
| ASIC slice routes and passes gate-level tests | LibreLane/OpenROAD: v2.0 full sign-off (0 DRC/LVS); v2.1 detailed route pass 1 with 0 DRC, gate-level cocotb PASS |
| Loose vs tight coupling cycle counts, CWRU whole-model speed-ups | cycle-accurate Verilator of the LiteX SoC, 115/115 + 21/21 bit-exact |

## What is only estimated (say so every time it is used)
* **All power and energy numbers.** FPGA: Quartus PowerPlay *vectorless* (253.5 mW at 25 MHz). ASIC: post-layout
  VCD power with unit delay (v2.0 post-route; v2.1 only post-global-route with estimated RC).
  Per-inference µJ: per-MAC energy x MAC counts.
* Break-even escalation rates (p* 0.92 post-layout, 0.81-0.83 in the RTL model) are derived from those estimates.
* LiteX SoC area (yosys estimate, no Quartus fit yet). The v2.1 Fmax on FPGA has not been compiled.
* Accuracy differences on the *hard* CWRU split come from one training seed and are within statistical noise.

## What needs the board (DE2-115)
`NRV OK` on UART, LEDs and 7-segment; the JTAG flashing flow; the I2C pins (taken from memory of the
manual, so verify them); real INA226 / ADXL345 sensors; **every energy number** (INA226 kit,
`docs/ENERGY_METHOD.md` level 2); the LiteX SoC with SDRAM; recompiling after the wave-3 RTL.

## Honest research findings so far
* Partial-sum reuse makes escalation cheap (post-layout break-even 0.47 -> 0.92). **But on CWRU a static
  INT4 model already matches INT8 on clean and noisy data**, so the cascade only helps on very noisy
  data, and there not significantly yet (P2 must show robustness, with more seeds and datasets).
* Precision scaling pays only if >= 42 % of MACs run at 4 bits (v2.0 core). Zero gating gives 1-6 % (P1).
* Coupling: weight re-use decides tight vs loose. Whole-model speed-up is capped near 3.3x by CPU-side
  im2col and requantisation (P3).

## Next 10 actions, in order
| # | When | Action |
|---|---|---|
| 1 | by 5 Jan 2027 | Merge v3 into GitHub following `MERGE_GUIDE.md`; verify on Windows (SDK 15 examples, compiler 3 suites); Quartus runs 5-7 (legacy 25/50 MHz, NPU v2.1 at 25 MHz) |
| 2 | Jan 2027 | Board bring-up: `hw_selftest` -> `NRV OK`; verify the I2C pins in the manual; wire the INA226; first level-2 energy number (idle vs `work()`) |
| 3 | Jan-Feb 2027 | P1 data: per-layer CWRU activation sparsity; full TT flow of v2.1 to sign-off **plus a v2.1 INT8-only baseline** |
| 4 | Feb-Mar 2027 | Tiny Tapeout repo from the template: rename the top to `tt_um_<github-user>_neuralrv`, fill in author, GDS action + precheck + GL test green; decide on the requant->confidence register (ss-corner timing) |
| 5 | Mar 2027 | Board energy W8A8 vs W4A8 vs zero-skip (for P1); write P1 and get the advisor's review |
| 6 | **13 Apr 2027** | **Submit P1 to AICAS 2027** (verified deadline; APCCAS 27 Apr 2027 is the fallback). 15 Apr: TT RTL freeze |
| 7 | **~May 2027** | **Submit to TTSKY27a** (date from tinytapeout.com: re-check it; chips expected ~Nov 2027; check the tile price and shipping to India) |
| 8 | May-Jul 2027 | P3 data: Quartus fit of the LiteX SoC, board `coupling_bench`, energy with the CPU in WFI, INT4 policy fix, MLPerf Tiny models |
| 9 | **~Aug 2027** | **Submit P3** to VLSID 2028 (~Aug 2027, *unverified*), or to the tinyML Symposium / CARRV (dates unverified) |
| 10 | Aug-Oct 2027, then **~Oct 2027** | P2 data: 3+ seeds, distribution-shift protocol vs tuned static mixed precision, KWS (Speech Commands), MIMII, board energy per decision. **Submit P2 to ISCAS 2028** (expected ~mid-Oct 2027, unverified). Then Nov 2027-Mar 2028: TT silicon bring-up (BENCH pJ/MAC vs post-layout) and thesis writing (`papers/THESIS_OUTLINE.md`); **defence in Apr 2028** |

Rule for all dates marked unverified: check the official call for papers in the first week of each
quarter, and again two weeks before submitting.
