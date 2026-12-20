# Changelog

All notable changes to NeuralRV. Dates are in 2026. Version numbers follow the
integration bundles (v1 to v4) used during development.

## [0.4.0] - 20 Dec - real data and release polish

### Added
* **Keyword spotting on Google Speech Commands v0.02**: DS-CNN-64 and DS-CNN-32 trained for
  30 epochs (`models/kws_dscnn/run_kws_pc.py`); 94.06 % / 92.53 % INT8 test accuracy,
  bit-exact golden models, bit-plane cascade sweep. Pretrained ONNX and compiled C in
  `models/kws_dscnn/pretrained/`.
* `sdk/examples/kws_speech`: the trained DS-CNN-32 (W4A8) running on the RISC-V RTL,
  every logit bit-exact (26.8 M cycles per clip on the CPU); added to the SDK regression.
* `models/kws_dscnn/export_testvec.py`: class-balanced real test clips for firmware demos.
* CWRU flagship study over three training seeds with a distribution-shift protocol
  (`models/flagship_study/MULTISEED_SUMMARY.md`); per-layer activation sparsity for P1.
* Quartus runs 5-7 (wave-3 RTL at 25 and 50 MHz, NPU v2.1 at 25 MHz) in `docs/QUARTUS_RESULTS.md`.
* Apache-2.0 `LICENSE`, `NOTICE`, `CITATION.cff`, `CONTRIBUTING.md`, GitHub Actions CI,
  issue and pull-request templates, `.gitattributes`, `.editorconfig`, `docs/README.md`.

### Changed
* Tiny Tapeout v2.1b timing: a register between the requantiser and the confidence unit, the
  requantiser's 64-bit adds split into 32-bit halves (latency 9 -> 14 cycles), the M0 byte select
  registered, and `nrv_confidence` gains `DEC_PIPE` (1 in the TT slice, 0 in the SoC). Post-global-route
  slack at 50 MHz: ss -5.13 -> -0.52 ns, tt +6.76 -> +8.90 ns. Checked by 1 M requantiser vectors,
  40 k confidence vectors and 1,280+ randomised cocotb jobs.
* `sdk/sim/tb_sdk.v` and the ADXL345 model accept file paths up to 1,024 characters (long checkout
  paths silently broke the DMEM preload).
* Repository root cleaned: history documents, `archive/` and `legacy/` moved to `docs/history/`;
  `CONTRACTS.md`, `TESTING.md` and `PROJECT_STATUS.md` moved to `docs/`.
* All text files normalised to LF line endings; executable bits restored on scripts.
* Papers P1-P3 recompiled with no overfull boxes; P2 states the KWS energy caveats.

### Removed
* `sim/modelsim.ini` (vendor-licensed file; Questa recreates it).

## [0.3.0] - 20 Dec - wave 3

* NPU v2.1 bit-plane partial-sum reuse (escalation adds only the low-nibble MACs; bit-exact to W8A8).
* WFI, power-management unit and clock gating; soft-I2C drivers for INA226 and ADXL345;
  always-on vibration application driven by the energy level.
* LiteX + VexRiscv main platform with tight (CFU) and loose (bus/DMA) accelerator ports and
  the coupling study; Tiny Tapeout v2.1 package; paper drafts P1-P3 and thesis outline.
* Quartus block-RAM inference fixes (DMEM byte-lane banks, synchronous NPU RAM): 527 k -> 15 k LEs.

## [0.2.0] - 19 Dec - audit, SDK and compiler

* Full open-source regression; precise interrupts, I-cache refill and AXI ready-gating fixes.
* C SDK, Arduino core, `nrvc` ONNX compiler with TFLite-exact requantisation and golden model.
* NPU v2.0 adaptive VMM (W4A8 cheap pass, hardware confidence, W8A8 escalation) and its
  SKY130 Tiny Tapeout slice (0 DRC / 0 LVS).
* Earlier performance claims for a 16x16 array that was never built were withdrawn.

## [0.1.0] - Sep-Nov - original design

* Single-cycle RV32I core, then a 5-stage RV32IM pipeline with caches, AXI4 bus,
  4x4 INT8 NPU, DMA, peripherals and a first ONNX-to-C generator on the DE2-115.
  The story is in `docs/history/NEURALRV_ULTIMATE_GUIDE_AND_HISTORY.md`.
