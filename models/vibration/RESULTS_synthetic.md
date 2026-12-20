# Vibration bearing-fault 1D-CNN - results

**Data: SYNTHETIC (physics-based generator, vibration_data.py) - CWRU download blocked.** train 10000 / test 2000 windows of 1024 samples @ 12 kHz, 4 classes (normal, inner race, ball, outer race).

Numbers are produced by `python models/vibration/train.py`; int8 accuracy is the bit-exact golden model (identical to the generated C).

## Main model (int8, no exit)

| metric | value |
|---|---|
| params | 7380 |
| MACs / inference | 487552 |
| float accuracy | 73.40% |
| int8 accuracy | 72.90% |
| arena (peak activation SRAM) | 6144 B |
| rv32im .text model / nrv_nn | 488 / 4992 B |
| rv32im .rodata (weights+params) | 8508 B |
| C bit-exact vs golden (ref / NPU-emul) | 120/120 / 120/120 |

int8 confusion matrix (rows = true, cols = predicted; normal, inner_race, ball, outer_race):

```
  324    40    99    17
   47   392    61    28
  100    64   336    24
   24    19    19   406
```

## Early-exit variant (exit after block 1, INT4 exit head, CONTRACTS.md margin rule)

Exit head float acc 57.55%, int8 (INT4 weights) 57.05%; main head in same net 72.90%. MACs to reach exit check: 61504 of 487616 (12.6%). Exit logit scale 0.0948 (threshold units).

| threshold (int8) | ~float logit margin | exited | overall acc | acc of exited | avg MACs | MAC saving |
|---|---|---|---|---|---|---|
| 0 | 0.00 | 100.0% | 57.05% | 57.05% | 61504 | 87.4% |
| 4 | 0.38 | 73.3% | 63.30% | 63.17% | 175276 | 64.1% |
| 8 | 0.76 | 50.0% | 67.95% | 71.03% | 274347 | 43.7% |
| 12 | 1.14 | 30.7% | 69.95% | 77.36% | 356800 | 26.8% |
| 16 | 1.52 | 18.4% | 71.10% | 81.74% | 409424 | 16.0% |
| 24 | 2.27 | 8.9% | 72.45% | 91.57% | 449692 | 7.8% |
| 32 | 3.03 | 5.2% | 72.80% | 95.24% | 465245 | 4.6% |
| 48 | 4.55 | 2.6% | 72.90% | 100.00% | 476537 | 2.3% |
| 64 | 6.07 | 1.1% | 72.90% | 100.00% | 482929 | 1.0% |
| 96 | 9.10 | 0.1% | 72.90% | 100.00% | 487403 | 0.0% |
| 128 | 12.13 | 0.0% | 72.90% | - | 487616 | 0.0% |
| 256 | 24.26 | 0.0% | 72.90% | - | 487616 | 0.0% |

C bit-exact (ref / NPU-emul, incl. exit flag and margin): 120/120 / 120/120.  Arena 6144 B.

Why accuracy is ~73 %: the generator deliberately includes weak faults (ball-fault impacts scaled x0.6, severity down to 0.25) under noise up to sigma 0.45, so many ball/normal windows are probably hard to separate for any model (not verified with a larger model) (see the confusion matrix: normal<->ball dominates). Published 1D-CNNs reach ~99 % on real CWRU, so this number does not show the model's ceiling; it is a harder, controllable benchmark for studying early exit.

Caveat: synthetic data has a controllable difficulty mix; the exit fraction on real CWRU/field data will differ. Re-run with `--data cwru` before quoting numbers in a paper.
