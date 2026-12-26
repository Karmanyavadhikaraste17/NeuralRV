# KWS: small network first, big network when unsure

Written by `kws_big_little.py`. Thresholds were chosen on the validation set, numbers are from the test set. Energy is an estimate
(MACs x post-layout pJ/MAC). Two networks: INT8-only chip. Bit-plane: adaptive chip, `static_vs_cascade.json`.

Big network alone: 94.06 %, 36.0 uJ. Small network alone: 92.53 %, 11.1 uJ.
Weights: 22,604 for the big network alone or bit-plane, 29,816 for two networks (1.32x).

| Allowed loss (validation) | Two networks: threshold | escalated | accuracy | uJ | against INT8, 95 % interval | Bit-plane: accuracy | uJ |
|---|---|---|---|---|---|---|---|
| 0.00 pp | 36 | 17.9 % | 94.36 % | 17.5 | +0.30 pp [+0.03, +0.57] | 93.93 % | 32.3 |
| 0.25 pp | 17 | 8.6 % | 93.72 % | 14.1 | -0.33 pp [-0.76, +0.09] | 93.67 % | 31.2 |
| 0.50 pp | 10 | 5.3 % | 93.48 % | 12.9 | -0.58 pp [-1.07, -0.09] | 93.55 % | 30.4 |
| 1.00 pp | 5 | 2.7 % | 93.09 % | 12.0 | -0.97 pp [-1.52, -0.42] | 92.99 % | 29.5 |

**Verdict: the two-network cascade needs less energy: P2 can claim weight memory only.**
