# DS-CNN keyword spotting (MLPerf Tiny KWS architecture) - status

**Real-data Speech Commands v0.02 results added ([`pretrained/RESULTS_real.md`](pretrained/RESULTS_real.md); trained weights as ONNX plus compiled C in [`pretrained/`](pretrained/)).** Trained 30 epochs via `models/kws_dscnn/run_kws_pc.py` on Windows 11 (Python 3.12.8, PyTorch 2.5.1+cu121): train 81,918 (incl. 1 augmented copy per clip), val 5,055, test 5,688 (official `testing_list.txt`, 12 classes, MFCC 49x10 front end).

| model | params | MACs | float test | INT8 test (golden) | W4A8 test | cascade cheap-only | cascade full |
|---|---|---|---|---|---|---|---|
| `dscnn64` | 22,604 | 2,656,768 | 94.06% | 94.06% | 93.16% | 92.60% | 94.07% |
| `dscnn32` | 7,212 | 816,384 | 92.65% | 92.53% | 89.45% | 91.10% | 92.50% |

Bit-plane partial-sum-reuse cascade sweep (`n=3,000` test clips; energy = MAC energy only from SKY130 v2.1 per-MAC **estimates**, not measurements):
- **`dscnn64`** (static INT8 `38.04 uJ`, static W4 `24.26 uJ`): at `thr=24` (`11.7%` escalation) **94.03%** at **27.80 uJ** (`0.73x` static INT8); at `thr=32` (`15.8%` escalation) **94.13%** at **29.05 uJ** (`0.76x` static INT8). Fixes the `-0.90 pp` W4A8 drop with `<16%` escalation.
- **`dscnn32`** (static INT8 `11.69 uJ`, static W4 `8.24 uJ`): at `thr=24` (`13.7%` escalation) **92.40%** at **9.38 uJ** (`0.80x` static INT8); at `thr=64` (`42.3%` escalation) **92.50%** at **11.78 uJ**.

How to read this (corrections of 25 Dec 2026): 517 of the 5,688 test clips are generated silence, 5,171 come from the official list. The cascade columns
use 3,000 clips, so differences to the other columns mix two clip sets (INT8 on the same 3,000 clips: 94.07 % and 92.50 %). The
energy reference is INT8 **on the same adaptive chip**; against the INT8-only chip the cascade at `thr=24` needs 0.91x (`dscnn64`) and
1.00x (`dscnn32`), both post-route v2.0.

Literature reference for this architecture (DS-CNN-S, Zhang et al. "Hello Edge" 2017; MLPerf Tiny v1.x
reference): ~94-95 % float, ~91-92 % int8 top-1 on the 12-class test set (for comparison only).

## Build / bit-exactness / size (random weights, `build_test.py`)

| model | params | MACs | arena (B) | C bit-exact ref / NPU-emul | rv32 .rodata | own-SoC IMEM / DMEM | fits own SoC? |
|---|---|---|---|---|---|---|---|
| `kws_dscnn` (64 ch, INT8) | 22 604 | 2 656 768 | 16 000 | 100/100 / 100/100 | 27 824 | 91 968 / 47 960 | no |
| `kws_dscnn_w4` (W4 pointwise + FC) | 22 604 | 2 656 768 | 16 000 | 30/30 / 30/30 | 19 248 | 65 944 / 39 384 | no |
| `kws_dscnn_bp` (bit-plane cascade, pointwise + FC) | 22 604 | 2 656 768 | 24 000 + 32 000 store | 180/180 (6 policy runs x 30 inputs) | 28 896 | 96 000 / 89 048 | no |
| `kws_dscnn32_w4` (32 ch, W4 pointwise + FC) | 7 212 | 816 384 | see results.json | 30/30 / 30/30 | - | 30 908 / 20 024 | **yes (tight)** |

"own-SoC IMEM" includes the li/sw code that initialises `.rodata` in DMEM at boot (IMEM is fetch-only),
see `models/common.py:dinit_bytes`. The full DS-CNN-S belongs on the LiteX/VexRiscv target (weights stay in
ROM/flash, more RAM). The bit-plane cascade is a poor fit for KWS on this SoC: its reuse layer (first
pointwise conv, 25x5x64 outputs) needs a 32 KB int32 partial-sum store.

## On the NeuralRV SoC (RTL simulation, 20 Dec 2026)

`sdk/examples/kws_speech` runs the trained **DS-CNN-32 W4A8** (`pretrained/dscnn32_w4`) on real
test clips in the Verilator model of the own 5-stage RV32IM SoC. Every one of the 12 logits matches
the nrvc golden model on every clip.

| backend | cycles / inference | time at 25 MHz | note |
|---|---:|---:|---|
| CPU only, v0.4 kernels | 26.85 M | 1.07 s | 4/4 clips bit-exact |
| CPU only, v0.5 kernels (`sw/nrv_nn`, 25 Dec) | 14.6 M | 0.58 s | bit-exact |
| **NPU v2.1 array through libnrv** (`USE_ARRAY=1`, 25 Dec) | **8.1 M** | **0.33 s** | 4/4 clips bit-exact |
| legacy 4x4 NPU over MMIO (`USE_NPU=1`) | 81.07 M | 3.24 s | bit-exact, **3x slower** than the CPU |

(The legacy NPU row was measured with the v0.4 kernels.) The legacy NPU loses on this model because every 4x4 tile of the pointwise convolutions is
loaded and read back over MMIO; the same effect shows in the 16x16 GEMV test (0.73x). This is
the motivation for the NPU v2.1 and the LiteX CFU (tight) and DMA (loose) couplings in
`litex/RESULTS_v2.md`. Clips stored with the model (`pretrained/*_testvec64.npz`) are all class
"unknown" because the official test list is sorted by word; `export_testvec.py` writes a
class-balanced set from the feature cache on the training PC.
