# KWS: bit-plane cascade against the best static mixed-precision model

Written by `kws_static_vs_cascade.py`. Choices were made on the validation set, numbers are from the test set.
Energy is relative to INT8 and is an estimate (MACs x post-layout pJ/MAC, plus stored partial sums).

## dscnn64: INT8 test accuracy 94.06 % (5688 clips)

| Allowed loss (validation) | Best static: INT4 layers | accuracy | energy | Cascade: threshold | escalated | accuracy | energy | Cascade - static, 95 % interval | McNemar p |
|---|---|---|---|---|---|---|---|---|---|
| 0.00 pp | [5] | 94.06 % | 1.00x | 22 | 10.4 % | 93.93 % | 0.72x | -0.12 pp [-0.40, +0.15] | 0.450 |
| 0.25 pp | [1, 2, 5] | 93.55 % | 0.82x | 15 | 7.2 % | 93.67 % | 0.70x | +0.12 pp [-0.29, +0.53] | 0.614 |
| 0.50 pp | [1, 2, 4, 5] | 93.42 % | 0.73x | 11 | 5.0 % | 93.55 % | 0.68x | +0.12 pp [-0.31, +0.55] | 0.630 |
| 1.00 pp | [1, 2, 3, 4] | 93.18 % | 0.64x | 6 | 2.4 % | 92.99 % | 0.66x | -0.19 pp [-0.63, +0.24] | 0.425 |

INT8 on the INT8-only chip: 0.80x on this scale. **Verdict: cascade is worth it.**

## dscnn32: INT8 test accuracy 92.53 % (5688 clips)

| Allowed loss (validation) | Best static: INT4 layers | accuracy | energy | Cascade: threshold | escalated | accuracy | energy | Cascade - static, 95 % interval | McNemar p |
|---|---|---|---|---|---|---|---|---|---|
| 0.00 pp | none | 92.53 % | 1.00x | not reached | | | | | |
| 0.25 pp | [4, 5] | 92.55 % | 0.93x | 18 | 10.4 % | 92.39 % | 0.78x | -0.16 pp [-0.50, +0.18] | 0.417 |
| 0.50 pp | [0, 4, 5] | 91.81 % | 0.83x | 11 | 6.2 % | 92.07 % | 0.75x | +0.26 pp [-0.22, +0.74] | 0.316 |
| 1.00 pp | [0, 4, 5] | 91.81 % | 0.83x | 7 | 3.7 % | 91.70 % | 0.73x | -0.11 pp [-0.61, +0.40] | 0.731 |

INT8 on the INT8-only chip: 0.80x on this scale. **Verdict: cascade never reaches INT8 on the validation set.**
