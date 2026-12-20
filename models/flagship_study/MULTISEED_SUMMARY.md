# Multi-Seed & Distribution-Shift Summary (CWRU Flagship Study)

## Architecture `base` (n_seeds=3)

- noisy: INT8 `99.07% +/- 0.21pp`, INT4 `99.02% +/- 0.30pp`
- hard: INT8 `86.82% +/- 0.45pp`, INT4 `86.04% +/- 0.45pp`

| method (hard SKY130) | =INT8 (reach / mean +/- sd) | INT8-0.25pp (reach / mean +/- sd) |
|---|---|---|
| (ii) static INT4 | 0/3 | 0/3 |
| (iii) static mixed (oracle on split) | 3/3: 1.000+/-0.000 | 3/3: 0.916+/-0.145 |
| (lit) INT4-model -> INT8-model | 3/3: 0.696+/-0.026 | 3/3: 0.617+/-0.025 |
| (iv) bp_ptq/no_first full | 0/3 | 2/3: 0.958+/-0.077 |
| (v) bp_ptq/no_first reuse | 0/3 | 2/3: 0.854+/-0.055 |
| (v+) bp_ptq/no_first delta | 0/3 | 2/3: 0.815+/-0.043 |
| (iv) bp_aware/no_first full | 1/3: 0.605+/-0.000 | 2/3: 0.645+/-0.077 |
| (v) bp_aware/no_first reuse | 1/3: 0.601+/-0.000 | 2/3: 0.630+/-0.055 |
| (v+) bp_aware/no_first delta | 1/3: 0.600+/-0.000 | 2/3: 0.623+/-0.046 |
| (iv) bp_aware/all full | 1/3: 0.532+/-0.000 | 2/3: 0.620+/-0.125 |
| (v) bp_aware/all reuse | 1/3: 0.532+/-0.000 | 2/3: 0.615+/-0.117 |
| (v+) bp_aware/all delta | 1/3: 0.532+/-0.000 | 2/3: 0.598+/-0.094 |

### Distribution shift (`val_noisy_acc` / `val_acc` -> `hard`)

| policy (selected before shift) | hard acc (mean +/- sd) | vs INT8 (pp) | energy rel. INT8 |
|---|---|---|---|
| static val_acc/eq_int8 ([[1, 3, 4], [0, 1, 2, 3, 4], [0, 2, 3, 4]]) | 86.05+/-0.30% | -0.77pp | 0.656x |
| static val_acc/m025 ([[0, 1, 2, 3, 4], [0, 1, 2, 3, 4], [0, 1, 2, 3, 4]]) | 86.04+/-0.45% | -0.79pp | 0.532x |
| static val_noisy_acc/eq_int8 ([[1, 3, 4], [0, 1, 2, 3, 4], [0, 2, 3, 4]]) | 86.05+/-0.30% | -0.77pp | 0.656x |
| static val_noisy_acc/m025 ([[0, 1, 2, 3, 4], [0, 1, 2, 3, 4], [0, 1, 2, 3, 4]]) | 86.04+/-0.45% | -0.79pp | 0.532x |
| bp_ptq/no_first@thr=8 (esc 20.0%) | 85.10+/-0.47% | -1.73pp | 0.734x |
| bp_ptq/no_first@thr=16 (esc 36.3%) | 86.44+/-0.35% | -0.39pp | 0.851x |
| bp_ptq/no_first@thr=24 (esc 51.1%) | 86.58+/-0.35% | -0.24pp | 0.957x |
| bp_ptq/no_first@thr=32 (esc 64.1%) | 86.61+/-0.36% | -0.22pp | 1.050x |
| bp_aware/no_first@thr=8 (esc 17.7%) | 86.63+/-0.32% | -0.19pp | 0.717x |
| bp_aware/no_first@thr=16 (esc 33.0%) | 86.32+/-0.71% | -0.51pp | 0.827x |
| bp_aware/no_first@thr=24 (esc 46.9%) | 86.27+/-0.79% | -0.56pp | 0.927x |
| bp_aware/no_first@thr=32 (esc 59.6%) | 86.27+/-0.79% | -0.56pp | 1.018x |

## Architecture `small` (n_seeds=3)

- noisy: INT8 `98.67% +/- 0.09pp`, INT4 `98.64% +/- 0.18pp`
- hard: INT8 `84.09% +/- 0.30pp`, INT4 `83.42% +/- 0.19pp`

| method (hard SKY130) | =INT8 (reach / mean +/- sd) | INT8-0.25pp (reach / mean +/- sd) |
|---|---|---|
| (ii) static INT4 | 0/3 | 0/3 |
| (iii) static mixed (oracle on split) | 3/3: 0.921+/-0.068 | 3/3: 0.921+/-0.068 |
| (lit) INT4-model -> INT8-model | 3/3: 0.629+/-0.087 | 3/3: 0.571+/-0.017 |
| (iv) bp_ptq/no_first full | 3/3: 0.993+/-0.080 | 3/3: 0.954+/-0.079 |
| (v) bp_ptq/no_first reuse | 3/3: 0.868+/-0.055 | 3/3: 0.842+/-0.054 |
| (v+) bp_ptq/no_first delta | 3/3: 0.828+/-0.043 | 3/3: 0.806+/-0.044 |
| (iv) bp_aware/no_first full | 1/3: 0.652+/-0.000 | 1/3: 0.617+/-0.000 |
| (v) bp_aware/no_first reuse | 1/3: 0.635+/-0.000 | 1/3: 0.611+/-0.000 |
| (v+) bp_aware/no_first delta | 1/3: 0.629+/-0.000 | 1/3: 0.609+/-0.000 |
| (iv) bp_aware/all full | 1/3: 0.684+/-0.000 | 1/3: 0.656+/-0.000 |
| (v) bp_aware/all reuse | 1/3: 0.674+/-0.000 | 1/3: 0.648+/-0.000 |
| (v+) bp_aware/all delta | 1/3: 0.644+/-0.000 | 1/3: 0.623+/-0.000 |

### Distribution shift (`val_noisy_acc` / `val_acc` -> `hard`)

| policy (selected before shift) | hard acc (mean +/- sd) | vs INT8 (pp) | energy rel. INT8 |
|---|---|---|---|
| static val_acc/eq_int8 ([[0, 1, 3, 4], [0, 1, 4], [0, 1, 3, 4]]) | 83.56+/-0.08% | -0.53pp | 0.724x |
| static val_acc/m025 ([[0, 1, 2, 3, 4], [0, 1, 2, 3, 4], [0, 1, 2, 3, 4]]) | 83.42+/-0.19% | -0.68pp | 0.532x |
| static val_noisy_acc/eq_int8 ([[], [0, 1, 4], [0, 1, 2, 3, 4]]) | 83.68+/-0.46% | -0.41pp | 0.764x |
| static val_noisy_acc/m025 ([[0, 1, 3, 4], [0, 1, 2, 3, 4], [0, 1, 2, 3, 4]]) | 83.49+/-0.20% | -0.60pp | 0.590x |
| bp_ptq/no_first@thr=8 (esc 23.7%) | 82.95+/-0.86% | -1.15pp | 0.759x |
| bp_ptq/no_first@thr=16 (esc 42.7%) | 84.11+/-0.29% | +0.01pp | 0.890x |
| bp_ptq/no_first@thr=24 (esc 58.3%) | 84.24+/-0.16% | +0.14pp | 0.997x |
| bp_ptq/no_first@thr=32 (esc 71.2%) | 84.24+/-0.16% | +0.14pp | 1.085x |
| bp_aware/no_first@thr=8 (esc 22.3%) | 83.42+/-0.27% | -0.68pp | 0.750x |
| bp_aware/no_first@thr=16 (esc 40.3%) | 83.15+/-0.25% | -0.94pp | 0.873x |
| bp_aware/no_first@thr=24 (esc 56.6%) | 83.15+/-0.25% | -0.94pp | 0.985x |
| bp_aware/no_first@thr=32 (esc 70.7%) | 83.15+/-0.25% | -0.94pp | 1.082x |

