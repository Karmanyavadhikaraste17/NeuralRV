# Speech Commands KWS - real results (2026-12-20)

Run on the student's PC: `Windows-11-10.0.26300-SP0`, Python 3.12.8, torch 2.5.1+cu121, 20 CPUs. Mode: FULL; epochs 30.

Split sizes: train 81918 (incl. 1 augmented copy per clip), val 5055, test 5688 (official testing_list.txt, 12 classes).

| model | params | MACs | float test | INT8 test (bit-exact golden) | W4A8 test | cascade cheap-only | cascade full |
|---|---|---|---|---|---|---|---|
| dscnn64 | 22604 | 2656768 | 94.06% | 94.06% | 93.16% | 92.60% | 94.07% |
| dscnn32 | 7212 | 816384 | 92.65% | 92.53% | 89.45% | 91.10% | 92.50% |

Cascade sweep (bit-plane partial-sum reuse, CONTRACTS.md 5). Energy = MAC energy only, from SKY130 post-layout per-MAC estimates in asic/README.md - **estimates, not measurements**.

### dscnn64 (n=3000 test clips)

| threshold | escalation rate | accuracy | uJ/inf v2.1 cascade | uJ static INT8 | uJ static W4 |
|---|---|---|---|---|---|
| 0 | 0.000 | 92.60% | 24.26 | 38.04 | 24.26 |
| 2 | 0.006 | 92.83% | 24.45 | 38.04 | 24.26 |
| 4 | 0.015 | 92.83% | 24.70 | 38.04 | 24.26 |
| 6 | 0.023 | 92.90% | 24.95 | 38.04 | 24.26 |
| 8 | 0.031 | 93.00% | 25.20 | 38.04 | 24.26 |
| 12 | 0.060 | 93.63% | 26.09 | 38.04 | 24.26 |
| 16 | 0.080 | 93.90% | 26.68 | 38.04 | 24.26 |
| 24 | 0.117 | 94.03% | 27.80 | 38.04 | 24.26 |
| 32 | 0.158 | 94.13% | 29.05 | 38.04 | 24.26 |
| 48 | 0.262 | 94.07% | 32.19 | 38.04 | 24.26 |
| 64 | 0.416 | 94.07% | 36.85 | 38.04 | 24.26 |
| always | 1.000 | 94.07% | 54.56 | 38.04 | 24.26 |

### dscnn32 (n=3000 test clips)

| threshold | escalation rate | accuracy | uJ/inf v2.1 cascade | uJ static INT8 | uJ static W4 |
|---|---|---|---|---|---|
| 0 | 0.000 | 91.10% | 8.24 | 11.69 | 8.24 |
| 2 | 0.009 | 91.33% | 8.32 | 11.69 | 8.24 |
| 4 | 0.020 | 91.53% | 8.41 | 11.69 | 8.24 |
| 6 | 0.030 | 91.90% | 8.50 | 11.69 | 8.24 |
| 8 | 0.041 | 92.03% | 8.58 | 11.69 | 8.24 |
| 12 | 0.069 | 92.27% | 8.82 | 11.69 | 8.24 |
| 16 | 0.092 | 92.30% | 9.01 | 11.69 | 8.24 |
| 24 | 0.137 | 92.40% | 9.38 | 11.69 | 8.24 |
| 32 | 0.181 | 92.40% | 9.75 | 11.69 | 8.24 |
| 48 | 0.282 | 92.47% | 10.60 | 11.69 | 8.24 |
| 64 | 0.423 | 92.50% | 11.78 | 11.69 | 8.24 |
| always | 1.000 | 92.50% | 16.60 | 11.69 | 8.24 |

Literature reference for DS-CNN-S: ~94-95 % float, ~91-92 % int8 (MLPerf Tiny). Compare, don't copy.
