# Vibration bearing-fault 1D-CNN - results on REAL data (CWRU)

**Data: Case Western Reserve University bearing data, 12 kHz drive end, 10 classes** (normal + ball / inner race / outer race @6:00 x 0.007/0.014/0.021 in, loads 0-3 hp, 40 recordings). Fetched from a GitHub mirror (the CWRU site returned 403 from the build machine), sha256-verified (`download_cwru.sh`, `cwru_meta/SHA256SUMS`).

Split **in time** per recording (train 0-60 %, val 60-70 %, test 70-100 % of the first 10 s), so no test sample overlaps training data. 1024-sample windows, per-window mean/RMS normalisation (front end, `cwru.py`). Test: 2760 windows; *noisy* = AWGN, per-window SNR ~ U[-4, 8] dB; *hard* = SNR ~ U[-10, -2] dB (partly outside the [-6, 10] dB training augmentation). One training seed; with n = 2760 the standard error of an accuracy near 99 % is ~0.2 pp (near 86 %: ~0.7 pp).

All int8 numbers come from the bit-exact golden model, which equals the generated C (checked below).

Float reference (BN-folded): base 99.89% / 99.42% / 85.76%; small 99.86% / 98.77% / 84.17% (clean / noisy / hard).

| model | weights | params | MACs | acc clean | acc noisy | acc hard | arena B | C bit-exact ref / NPU-emul | rv32 .text model+lib | .rodata | own-SoC IMEM / DMEM (fits?) |
|---|---|---|---|---|---|---|---|---|---|---|---|
| `vibnet_cwru` | INT8 | 7578 | 487744 | 99.96% | 99.31% | 86.30% | 6144 | 70/70 / 70/70 | 520+5836 | 8754 | 35256 / 19090 (NO) |
| `vibnet_cwru_w4` | INT4 | 7578 | 487744 | 99.96% | 99.35% | 85.83% | 6144 | 70/70 / 70/70 | 520+5836 | 5018 | 23948 / 15354 (yes) |
| `vibnet_cwru_bp` | bit-plane cascade | 7578 | 487744 | 99.93% | 99.24% | 86.27% | 6144 + 8192 store | 350/350 / 350/350 | 1124+5836 | 9114 | 36960 / 27658 (NO) |
| `vibnet_cwru_s` | INT8 | 3034 | 219296 | 99.82% | 98.77% | 84.17% | 3072 | 70/70 / 70/70 | 520+5836 | 3890 | 20720 / 11138 (yes) |
| `vibnet_cwru_s_w4` | INT4 | 3034 | 219296 | 99.82% | 98.84% | 83.37% | 3072 | 70/70 / 70/70 | 520+5836 | 2406 | 16192 / 9654 (yes) |
| `vibnet_cwru_s_bp` | bit-plane cascade | 3034 | 219296 | 99.78% | 98.80% | 83.15% | 4096 + 8192 store | 350/350 / 350/350 | 1132+5836 | 4122 | 22036 / 20602 (yes) |

Cascade models (`_bp`) use threshold 8 (int8 logit steps) and are reported with the energy level high (EXIT or ESCALATE); details:

| model | split | acc cheap pass only | acc INT8 (always escalate) | escalation rate | cascade acc |
|---|---|---|---|---|---|
| `vibnet_cwru_bp` | clean | 99.96% | 99.78% | 0.1% | 99.93% |
| `vibnet_cwru_bp` | noisy | 99.20% | 99.13% | 1.7% | 99.24% |
| `vibnet_cwru_bp` | hard | 86.23% | 85.36% | 18.0% | 86.27% |
| `vibnet_cwru_s_bp` | clean | 99.71% | 99.86% | 0.3% | 99.78% |
| `vibnet_cwru_s_bp` | noisy | 98.73% | 98.77% | 2.0% | 98.80% |
| `vibnet_cwru_s_bp` | hard | 82.54% | 82.97% | 22.5% | 83.15% |

**Memory fit.** In the own-core SoC the IMEM (32 KiB) is fetch-only, so `.rodata` (weights) is copied into DMEM at
boot by generated `li`/`sw` code (`sdk/tools/nrv_image.py dinit`): every 4 bytes of weights cost 4-12 bytes of IMEM.
"own-SoC IMEM" = model+nrv_nn .text + that init code + ~3 KB runtime; "DMEM" = .rodata/.data/.bss + 4 KB stack.
The base INT8 / bit-plane models (~7.4 k weights) therefore do **not** fit the own-core SoC (they fit the LiteX target,
where weights stay in ROM/flash); the INT4 models and the small models do. Bit-plane models store 8 bits/weight
(two 4-bit planes), the same as INT8, plus an int32 partial-sum store for the reuse layer.

Bit-exact column: 70 inputs (60 noisy test windows + 10 random int8) per backend; for cascade models x 5 policies
(forced ESCALATE, forced EXIT, ACCEPT_CHEAP, SKIP, default threshold).

The flagship accuracy/energy comparison is in `models/flagship_study/RESULTS.md`. The previous synthetic-data results
are kept in `RESULTS_synthetic.md` (`train.py`, 4 classes, used by `sdk/examples/vibration_ee`).
