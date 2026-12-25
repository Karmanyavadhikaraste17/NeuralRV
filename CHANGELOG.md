# Changelog

All notable changes to NeuralRV. Dates are in 2026. Version numbers follow the
integration bundles (v1 to v4) used during development.

## [Unreleased] - 0.6.0

A hostile review of v0.5.0 (`docs/audit/`) found faults that all green test suites had missed. **Rebuild the FPGA bitstream.**

### Fixed: hardware
* **The CPU could hang for ever when it accessed timer, UART or PMU during a DMA** (a 1 ms tick together with libnrv was enough).
* **A store, load or `npu.start` directly in front of a division was repeated** (one UART character came out five times).
* **The instruction behind MRET was executed after every trap return** and destroyed `t0`.
* `npu.wait` blocked interrupts, hung without a DMA or after a transfer without interrupt enable, and fell through on a second transfer.
  It now waits while the DMA is busy.
* DMA settings (LENGTH different from CONFIG), bursts to peripherals, stores to placeholder slaves and a DMA soft reset could block the bus.
  Bus errors now set DMA STATUS flags.
* An interrupt in the same cycle as MRET was lost; EBREAK reported cause 11; `minstret` over-counted around MUL and DIV and missed MRET.

### Fixed: software
* `nrvcc`: a repeat loop inside a marked nest multiplied the results.
* `libnrv`: wrong results with status 0 when the DMA was busy, when the program wrote the weight memory, or after `nrv_fmat_init` on a reused buffer.
* `nrvc`: padded AveragePool, ArgMax above 128 values; forms that cannot be compiled correctly are now refused with a reason.
* The built-in FPGA image, `hw_selftest`, the NPU driver and the legacy network backend now work on the chip with the NPU v2. The image printed
  `NRV FAIL` there and the backend returned wrong results.
* Handlers that restart a timer no longer nest without end. CMake builds every example.

### Added
* `sim/cpu_random` (random programs against an independent RV32IM model), `sim/soc_directed` (28 bus, DMA and trap cases), `sdk/tests`.
* `sdk/examples/energy_bench` and `tools/energy/ina226_meter`: energy of C against the array with a separate meter.
* `run_all_tests.sh --strict`; skipped suites are named. `scripts/check_generated.py`.

### Corrected claims
* libnrv gains are now also given against unrolled C (FIR 5.0x instead of 8.3x; C wins where weights are used once).
* Cascade energy is also given against an INT8-only chip, where most of the gain disappears. See `papers/CLAIMS_TO_FIX.md`.

## [0.5.0] - 25 Dec - the array from plain C

### Added
* **`sw/nrv` (libnrv)**: matrix, filter, correlation, image, CNN, transform, statistics, search, Q15 and float functions
  on ordinary C arrays. One planner for all of them: operand roles, sliding windows as shifted filter copies, cutting to the
  local memories, CPU copy or DMA, 16-bit splitting, and plain C when that is predicted faster. Array size and memories are
  read from the hardware (4x4, 8x8, 16x16).
* **`nrvcc`**: translates C loops marked with `#pragma nrv` (or all suitable loops with `--auto`) and says why a loop is
  not suitable. The original loop stays as fallback. SDK option `NRVCC=1`.
* Examples `nrv_hello`, `nrv_pragma`, `nrv_cookbook`; Arduino library *NRV*; LiteX/VexRiscv back-end including the custom
  instruction; `kws_speech USE_ARRAY=1`.
* `sdk/include/nrv_print.h` (text and numbers without printf), `docs/PROJECT_MODULES.md`,
  `docs/research/libnrv-related-work.md`, `sw/nrv/PORTING.md`.
* Tests: random nests on nine modelled chips with memory checking, C and C++ API, translated against original loops,
  21 loops that must be refused; on the RTL a gate that fails if the array was used and lost against C.

### Changed
* `sw/nrv_nn`: depthwise convolution and requantisation rewritten (still bit-exact). DS-CNN-32 keyword spotting: 25.4 M to
  14.6 M cycles per clip in C, 8.1 M with the array. New optional hook `nrv_backend_conv` for several pixels at once.
* The LiteX coupling study in `litex/RESULTS_v2.md` was measured with the slower v0.4 kernels; see the note there.
* SDK Makefile rebuilds when compiler flags change.

### Removed
* `sw/nrv_sys` and `nrv_sys_demo` (added after v0.4.0). Measured on the RTL they were slower than plain C for single matrix x
  vector products (12 x 300: 262,289 against 47,905 cycles) and gave wrong results on 8x8 and 16x16 arrays. libnrv
  covers the same functions; the mapping of names is in `sw/nrv/README.md`.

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
