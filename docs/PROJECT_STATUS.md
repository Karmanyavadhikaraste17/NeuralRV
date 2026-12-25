# NeuralRV: project status (25 Dec 2026, 0.6.0 candidate)

> **Do not run a bitstream built before 25 Dec 2026 (Quartus runs 1 to 7) on the board.** Its CPU can hang during a DMA, repeats a write that
> stands in front of a division, and loses a register at every interrupt (`RTL_FIXES.md` section G). Compile again first.

**In one sentence:** the SoC, the adaptive NPU, the software stack, an ASIC slice, real-data models
and three paper drafts exist and are verified in simulation, by EDA tools and on real datasets.
**Nothing has been measured on a board or on silicon yet**, and that is the main gap before any
paper is submitted.

## What exists
* **Own SoC** (`rtl/`): 5-stage RV32IM_Zicsr (two harts, no coherence), block-RAM caches, AXI4 bus
  (15 slaves), DMA, GPIO/UART/timer/7-seg, interrupt block, WFI + PMU low power, legacy 4x4 INT8 NPU.
* **NPU v2.1** (`rtl/npu_v2/`): W8A8 / W4A8 / bit-plane VMM, zero-skip, requantiser, confidence unit,
  hardware EXIT / ESCALATE / ACCEPT_CHEAP / SKIP decisions with an energy-level input; CFU and bus ports.
* **The array from plain C (v0.5):** `libnrv` functions and the loop translator `nrvcc` (`sw/nrv/`): marked C loops run on the
  array, bit-exact, and stay in C when that is predicted faster.
* **Software:** `nrvc` ONNX compiler with a bit-exact golden model, `nrv_nn` kernels, C SDK
  (21 examples), Arduino core, LiteX/VexRiscv platform (`litex/`).
* **Models on real data:** Speech Commands keyword spotting (DS-CNN-64/32, pretrained in
  `models/kws_dscnn/pretrained/`) and CWRU bearing-fault CNNs (INT8 / INT4 / bit-plane, 3 seeds).
* **ASIC:** SKY130 Tiny Tapeout 8x2 slice; v2.1b RTL (slow-corner timing nearly closed at 50 MHz) in
  `asic/tt_submission/`.
* **Papers:** `papers/P1` (AICAS 2027), `papers/P2` (flagship, ISCAS 2028), `papers/P3` (platform),
  and `papers/THESIS_OUTLINE.md`.

## What is verified, and how
| Claim | Method |
|---|---|
| CPU, caches, bus, DMA, interrupts, WFI/PMU work | RTL simulation, `run_all_tests.sh`: all suites pass (Linux, 25 Dec 2026) |
| C jobs that use their weights several times run 1.1x to 7.7x faster on the 4x4 array than the faster of `-O2` and unrolled `-O3` C; with weights used once C wins (0.8x) | cycle counts on the full-SoC RTL, every result compared with plain C (`sw/nrv/README.md`) |
| All 21 SDK programs run correctly, incl. the always-on CWRU app and the real KWS model | full-SoC Verilator simulation, outputs bit-exact vs golden model |
| Bit-plane escalation == W8A8, bit for bit (weights limited to -119..119) | proof and exhaustive check of the arithmetic (15.7 M products) + about 258 k RTL checks per simulator |
| Compiler requantisation and ops are exact | 200 k cases + 5 models + 6 bit-plane models, host C == NumPy golden (Linux and Windows) |
| KWS accuracy: DS-CNN-64 94.06 %, DS-CNN-32 92.53 % (INT8, 5,688 test clips: 5,171 of the official list and 517 generated silence clips) | trained on the student's PC; generated C bit-exact on 64 clips (re-checked independently) |
| **An older version of the RTL** fits the DE2-115 and met timing: legacy at 25 and 50 MHz, NPU v2.1 at 25 MHz | Quartus 24.1 on the student's PC, seven runs (`QUARTUS_RESULTS.md`). The RTL changed on 25 Dec 2026: runs 8 to 10 are due |
| ASIC slice routes and passes gate-level tests | LibreLane/OpenROAD: v2.0 routed with 0 DRC and 0 LVS errors, but one antenna violation and 266 failing setup endpoints in the slow corner; v2.1b (three pipelining fixes): cocotb, 1 M requantiser and 40 k confidence equivalence vectors pass; post-GRT slack at 50 MHz ss −0.52 ns (was −5.13), tt +8.90 ns |
| Loose vs tight coupling cycle counts, CWRU whole-model speed-ups | cycle-accurate Verilator of the LiteX SoC, 115/115 + 21/21 bit-exact |

## What is only estimated (say so every time it is used)
* **All power and energy numbers.** FPGA: Quartus PowerPlay *vectorless*. ASIC: post-layout VCD power
  with unit delay (v2.0 post-route; v2.1 post-global-route). Per-inference µJ = per-MAC energy x MAC
  counts; the KWS cascade figures exclude partial-sum buffer traffic.
* Break-even escalation rates derive from those estimates: 0.92 against INT8 on the same chip, 0.82 against the INT8-only chip, 0.29 or less above idle.
* LiteX SoC area (Yosys estimate, no Quartus fit yet).

## What needs the board (DE2-115) or the shuttle
`NRV OK` on UART, LEDs and 7-segment; the JTAG flashing flow; the I2C pins (verify against the
DE2-115 manual); real INA226 / ADXL345 sensors; **every energy number** (`ENERGY_METHOD.md`,
level 2); the LiteX SoC with SDRAM; the v2.1 hardening (GitHub Action) and silicon.

## Research findings so far
* **KWS:** static 4-bit weights lose 0.90 pp (DS-CNN-64) and 3.08 pp (DS-CNN-32). The cascade recovers
  INT8 accuracy while escalating 12-14 % of clips, at 0.73-0.80x INT8 MAC energy of the same chip, **0.91x and 1.00x of the INT8-only chip**
  (estimates). Not yet done: the comparison with the best static mixed-precision model (`kws_static_vs_cascade.py`).
* **CWRU:** a static INT4 model already matches INT8 on clean and noisy data. On the hard split, over
  3 seeds, partial-sum reuse reaches INT8 accuracy in 3/3 seeds on the small model at 0.87 ± 0.06x energy of the same chip (1.08x of
  the INT8-only chip; best static mix 0.92x, not significant; two separate models 0.63x), but not on the base model. Under a distribution shift (thresholds were read from the
  test split, so this must be repeated) the cascade keeps INT8 accuracy (small: +0.01 pp at 0.89x) while a static mix
  loses 0.41-0.60 pp at 0.59-0.76x: better accuracy, not lower energy.
* Precision scaling pays only if >= 42 % of MACs run at 4 bits (v2.0 core). Zero gating gives 1-6 % (P1).
* Coupling: weight re-use decides tight vs loose. Whole-model speed-up is capped near 3.3x by CPU-side
  im2col and requantisation (P3). The legacy MMIO NPU is 3x slower than the CPU on KWS.

## Next actions, in order
| # | When | Action | State |
|---|---|---|---|
| 1 | Dec 2026 | Merge v3 on GitHub; Windows checks; Quartus runs 5-7 | **done** |
| 2 | Dec 2026 | KWS on real data; CWRU 3 seeds; P1 per-layer sparsity | **done** |
| 3 | Jan 2027 | Push 0.6.0; **Quartus runs 8 to 10 with the corrected RTL** (`PROGRAMME.md`), only then `hw_selftest`, `tests/irq_stress`, `nrv_hello`, `nrv_cookbook` on the DE2-115; set up the Tiny Tapeout repo from the template, rename the top, GDS action + precheck + GL test green | next |
| 4 | Jan 2027 | Board bring-up: `hw_selftest` -> `NRV OK`; verify I2C pins; wire the INA226; first measured energy (idle vs work) | |
| 5 | Jan 2027, **before any other work on P2** | KWS: `python models/kws_dscnn/kws_static_vs_cascade.py` (best static model, McNemar test, buffer energy); `export_testvec.py` on the training PC | |
| 6 | Mar 2027 | Board energy W8A8 vs W4A8 vs zero-skip (P1); advisor review | |
| 7 | **13 Apr 2027** | **Submit P1 to AICAS 2027** (APCCAS 27 Apr 2027 is the fallback); 15 Apr: TT RTL freeze | |
| 8 | **~May 2027** | **Submit to TTSKY27a** (re-check the date, tile price and shipping to India at tinytapeout.com) | |
| 9 | May-Aug 2027 | P3 data (LiteX Quartus fit, board `coupling_bench`, INT4 policy fix); **submit P3** (~Aug 2027, unverified) | |
| 10 | Aug-Oct 2027 | P2 data: MIMII, board energy per decision; **submit P2 to ISCAS 2028** (~Oct 2027, unverified). Then silicon bring-up and the thesis; **defence Apr 2028** | |

Rule for all dates marked unverified: check the official call for papers in the first week of each
quarter, and again two weeks before submitting.
