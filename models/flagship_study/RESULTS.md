# Flagship study (Gap 1): bit-plane confidence/energy cascade vs static precision, on REAL data

Scripts: `train_variants.py` (trains and caches every model in `ckpt/`), `study.py` (compiles every variant
with nrvc, evaluates the bit-exact integer model, writes `results_<arch>.json` and plots), `make_report.py`
(this file). Re-run: `python train_variants.py && python train_variants.py --arch small && python study.py &&
python study.py --arch small && python make_report.py`. About 1.5 h on 2 CPU cores.

## Setup

* **Data:** CWRU bearing data, 12 kHz drive end, 10 classes, 40 recordings, time-split (no overlap between
  train and test), 2760 test windows of 1024 samples. Three test conditions: *clean*, *noisy* (AWGN, SNR
  ~ U[-4, 8] dB per window), *hard* (SNR ~ U[-10, -2] dB). See `models/vibration/cwru.py`.
  Speech Commands (KWS) could not be downloaded (HTTP 403), so this study has no KWS numbers.
* **Model:** 4 x (conv1d + ReLU [+ maxpool]) + GAP + FC (`base`: 7.4 k weights, 487 744 MACs;
  `small`: 3.0 k weights, 219 296 MACs). BN folded, then QAT of the weights for each variant
  (`models/qat.py`); activations are int8 PTQ (min/max). Every accuracy below is the **bit-exact int8
  golden model**, i.e. exactly what the generated C computes.
* **Variants:** (i) static INT8; (ii) static INT4 (W4A8, separately QAT-trained); (iii) static mixed
  precision: greedy per-layer INT4/INT8 search on the validation set (PTQ probes), every configuration on
  the greedy path then QAT-fine-tuned (a deliberately strong baseline); (iv)/(v)/(v+) bit-plane cascades
  (weights in [-119, 119], `w = 16*hi + lo`, CONTRACTS.md 5) with **bit-plane-PTQ** weights (QAT on the full
  weight only) and **bit-plane-aware** weights (loss = CE(full) + CE(high plane only)), bit-plane layers
  either all five (`all`) or conv2..fc (`no_first`; conv1 stays INT8 and the reuse store is half as big);
  (lit) a two-model cascade (INT4 model, escalate to the INT8 model; 1.5x weight storage).
* **Cascade energy accounting** (per inference, averaged over the test set):
  - cheap pass: bit-plane layers at the W4A8 per-MAC energy, other layers at W8A8;
  - (iv) escalate = full INT8 recompute of every layer;
  - (v) escalate = low plane of the reuse layer (W4A8) + exact recompute of every later layer (W8A8),
    plus (45 nm model only) 2 x 32-bit SRAM accesses per stored partial sum. This is what the C does;
  - (v+) upper bound: every later bit-plane layer also reuses its high-plane sums and recomputes high-plane
    MACs only for inputs that changed after escalation (measured per sample), which needs an int32 buffer
    per layer output (not implemented in C);
  - not counted in any variant: CPU control, requantization, the margin check, activation SRAM traffic
    (except in the 45 nm system model), leakage. These are the same for all variants except that the
    cascade adds a second pass of requantization and margin logic when it escalates, so the cascade
    numbers are optimistic.
* **Per-MAC energies (estimates, not measurements):** SKY130 post-layout VCD power of the Tiny Tapeout tile
  (`asic/README.md` section 5, adaptive core, 0 % sparsity): W8A8 16.85 pJ/MAC, W4A8 8.96 pJ/MAC (ratio 0.53;
  the INT8-only baseline core is 13.54 pJ/MAC); 45 nm system model (`sim/npu_v2/RESULTS.md` section 3.2,
  incl. 1 KB SRAM traffic): 1.229 / 0.703 pJ/MAC; and pure MAC counts (W4 MAC = 1/2).
  Both energy models count a 4-bit plane MAC as one W4A8 MAC and "both planes" as one W8A8 MAC.

## Findings (honest reading; one training seed, n = 2760 per test condition)

Standard error of one accuracy: ~0.15 pp at 99.3 %, ~0.65 pp at 86 %. Differences below ~1 pp on the *hard* set
and ~0.3 pp on *clean*/*noisy* are **not statistically meaningful** with one seed.

1. **On CWRU, the cascade does not beat a static INT4 (W4A8, QAT) model.** With QAT, INT4 matches INT8 on clean
   and noisy data for both architectures (base noisy: INT8 99.31 %, INT4 99.35 %, at 0.53x the SKY130 energy).
   When the cheap precision is already as accurate as the expensive one, every cascade can only add cost. The
   greedy mixed-precision search reaches the same point (all-INT4). This is the outcome the literature predicts
   for easy tasks, and CWRU is easy (>99 % clean even for the 3 k-weight model).
2. **Where INT4 loses accuracy (hard noise, SNR -10..-2 dB), the bit-plane cascade is competitive but not
   clearly better.** To reach static-INT8 accuracy on *hard*:
   - `base`: the two-model cascade needs 0.70x, the bit-plane-aware cascade 0.60x (its cheap pass alone already
     gets 86.2-86.5 %), the bit-plane-PTQ cascade never quite reaches it (86.20 % vs 86.30 %), and tuned static
     mixed precision needs 1.0x (0.75x for INT8 - 0.25 pp).
   - `small`: tuned static mixed 0.88x, bit-plane-PTQ cascade with reuse **0.81x** (0.90x with full recompute,
     0.78x delta-reuse bound), two-model cascade 0.72x (but 1.5x weight memory).
   So in one of two architectures the reuse cascade beats the tuned static mixed-precision baseline at iso-accuracy
   (~8 % energy), and it loses to the two-model cascade in MAC terms. All of these gaps are within 1-2 standard
   errors. **This is not yet evidence for the Gap-1 claim**; it needs a task where INT4 costs >= 1-2 pp and
   several seeds (KWS on Speech Commands, MIMII/ToyADMOS anomaly detection).
3. **Partial-sum reuse is real but small.** Reusing the high-plane sums of the first bit-plane layer saves 2-10 %
   of the escalation-inclusive energy versus a full recompute (more when the escalation rate is high, e.g. 0.81x vs
   0.90x on *small/hard*). The upper bound with per-layer reuse adds only 1-3 % more, because after escalation
   40-80 % of the inputs of every later layer change (measured "delta density"), so per-layer int32 buffers are not
   worth it. The implemented reuse costs an int32 store of the reuse layer output (8 KB here).
4. **Bit-plane-aware training works for the cheap pass** (base noisy: high-plane-only accuracy 97.3 % with
   bit-plane PTQ -> 99.2 % with the hi+full loss) but it slightly hurts the full INT8 model (99.31 -> 99.13 %), so
   escalation stops helping: the trained network effectively becomes a good INT4 model stored inside an INT8 one.
   For a cascade, PTQ-style planes (a weaker cheap pass that escalation can fix) and bit-plane-aware planes sit at
   different points; neither dominates the static INT4 model on this data.
5. **The confidence signal adapts to input difficulty as intended:** with threshold 8, the escalation rate rises from
   1-4 % at SNR > -4 dB to 22 % at -8..-6 dB and 37 % at -10..-8 dB (*hard*, `base` bit-plane-aware).
6. **The energy-level policy behaves as designed** (tables below): ACCEPT_CHEAP trades accuracy for energy linearly in
   the share of low-energy events, and SKIP removes the whole inference cost. Its value is graceful degradation of an
   energy-harvesting node, not a better accuracy/energy Pareto point.
7. **What the bit-plane format robustly buys:** one 8-bit weight copy serves both precisions (the two-model
   cascade needs 1.5x weight storage, which on the own-core SoC also costs 1.5x boot-time init code; see
   `models/vibration/RESULTS.md`), and the escalated result is bit-identical to the INT8 model (tested).

Energy numbers are per-MAC **estimates** (sources above); they omit control, requantization and leakage, and
the cascade's second requant/margin pass, so cascade numbers are optimistic. No silicon measurement exists yet.


## Architecture `base`: 487744 MACs / inference, layer MACs [61440, 163840, 163840, 98304, 320]

Float (BN-folded) accuracy: clean 99.89%, noisy 99.42%, hard 85.76%

### Static operating points (bit-exact int8 golden model)

| model | INT4 layers | val acc | clean | noisy | hard | uJ/inf SKY130 | uJ/inf 45nm-sys | MAC-equiv. ratio |
|---|---|---|---|---|---|---|---|---|
| static INT8 (QAT) | - | - | 99.96% | 99.31% | 86.30% | 8.22 | 599 nJ | 1.000 |
| static INT4 (QAT) | all | - | 99.96% | 99.35% | 85.83% | 4.37 | 343 nJ | 0.500 |
| mixed (greedy+QAT) | - | 99.20% | 99.96% | 99.31% | 86.30% | 8.22 | 599 nJ | 1.000 |
| mixed (greedy+QAT) | [1] | 99.03% | 99.93% | 99.31% | 86.23% | 6.93 | 513 nJ | 0.832 |
| mixed (greedy+QAT) | [1, 4] | 99.15% | 99.96% | 99.46% | 85.33% | 6.92 | 513 nJ | 0.832 |
| mixed (greedy+QAT) | [1, 3, 4] | 99.32% | 99.96% | 99.35% | 86.12% | 6.15 | 461 nJ | 0.731 |
| mixed (greedy+QAT) | [1, 2, 3, 4] | 99.15% | 99.93% | 99.35% | 85.47% | 4.85 | 375 nJ | 0.563 |
| mixed (greedy+QAT) | [0, 1, 2, 3, 4] | 99.15% | 99.96% | 99.35% | 85.83% | 4.37 | 343 nJ | 0.500 |

Static INT8 on the INT8-only baseline core (13.54 pJ/MAC): 6.60 uJ.

Greedy path (validation accuracy of the PTQ probe that chose each step): [] 99.20% -> [1] 99.43% -> [1, 4] 99.49% -> [1, 4, 3] 99.43% -> [1, 4, 3, 2] 99.26% -> [1, 4, 3, 2, 0] 99.15%

### Bit-plane cascades: cheap pass vs exact INT8 pass

| weights / bit-plane layers | split | cheap-pass acc | INT8 (escalated) acc | reuse store | mean delta density of later bp-layer inputs |
|---|---|---|---|---|---|
| bp_ptq/all | clean | 99.24% | 99.96% | 16384 B | op2: 33%, op4: 49%, op6: 44%, op8: 80% |
| bp_ptq/all | noisy | 97.28% | 99.42% | 16384 B | op2: 38%, op4: 52%, op6: 49%, op8: 81% |
| bp_ptq/all | hard | 83.01% | 86.05% | 16384 B | op2: 41%, op4: 53%, op6: 54%, op8: 84% |
| bp_ptq/no_first | clean | 99.20% | 99.96% | 8192 B | op4: 49%, op6: 44%, op8: 80% |
| bp_ptq/no_first | noisy | 97.39% | 99.31% | 8192 B | op4: 52%, op6: 48%, op8: 82% |
| bp_ptq/no_first | hard | 82.46% | 86.20% | 8192 B | op4: 53%, op6: 53%, op8: 86% |
| bp_aware/all | clean | 99.96% | 99.75% | 16384 B | op2: 34%, op4: 45%, op6: 42%, op8: 73% |
| bp_aware/all | noisy | 99.31% | 99.13% | 16384 B | op2: 40%, op4: 48%, op6: 46%, op8: 73% |
| bp_aware/all | hard | 86.45% | 85.47% | 16384 B | op2: 42%, op4: 49%, op6: 51%, op8: 77% |
| bp_aware/no_first | clean | 99.96% | 99.78% | 8192 B | op4: 45%, op6: 42%, op8: 77% |
| bp_aware/no_first | noisy | 99.20% | 99.13% | 8192 B | op4: 48%, op6: 46%, op8: 77% |
| bp_aware/no_first | hard | 86.23% | 85.36% | 8192 B | op4: 49%, op6: 50%, op8: 79% |

### Iso-accuracy energy, noisy test (energy relative to static INT8; SKY130 per-MAC estimate)

| method | target = static INT8 (99.31%) | target INT8 - 0.25 pp (99.06%) | target INT8 - 1 pp (98.31%) |
|---|---|---|---|
| (i) static INT8 | 1.000x (99.31%) | 1.000x (99.31%) | 1.000x (99.31%) |
| (ii) static INT4 | 0.532x (99.35%) | 0.532x (99.35%) | 0.532x (99.35%) |
| (iii) static mixed (greedy + QAT) | 0.532x (99.35%) | 0.532x (99.35%) | 0.532x (99.35%) |
| (lit) INT4-model -> INT8-model | 0.532x (99.35%) | 0.532x (99.35%) | 0.532x (99.35%) |
| (iv) bp_ptq/no_first full recompute | 0.661x (99.35%) | 0.638x (99.09%) | 0.616x (98.48%) |
| (v) bp_ptq/no_first reuse (C impl.) | 0.641x (99.35%) | 0.624x (99.09%) | 0.609x (98.48%) |
| (v+) bp_ptq/no_first delta-reuse bound | 0.634x (99.35%) | 0.620x (99.09%) | 0.606x (98.48%) |
| (iv) bp_aware/no_first full recompute | not reached | 0.591x (99.20%) | 0.591x (99.20%) |
| (v) bp_aware/no_first reuse (C impl.) | not reached | 0.591x (99.20%) | 0.591x (99.20%) |
| (v+) bp_aware/no_first delta-reuse bound | not reached | 0.591x (99.20%) | 0.591x (99.20%) |
| (iv) bp_aware/all full recompute | 0.532x (99.31%) | 0.532x (99.31%) | 0.532x (99.31%) |
| (v) bp_aware/all reuse (C impl.) | 0.532x (99.31%) | 0.532x (99.31%) | 0.532x (99.31%) |
| (v+) bp_aware/all delta-reuse bound | 0.532x (99.31%) | 0.532x (99.31%) | 0.532x (99.31%) |

Same with pure MAC counts (W4 MAC = 1/2):

| method | target = static INT8 (99.31%) | target INT8 - 0.25 pp (99.06%) | target INT8 - 1 pp (98.31%) |
|---|---|---|---|
| (i) static INT8 | 1.000x (99.31%) | 1.000x (99.31%) | 1.000x (99.31%) |
| (ii) static INT4 | 0.500x (99.35%) | 0.500x (99.35%) | 0.500x (99.35%) |
| (iii) static mixed (greedy + QAT) | 0.500x (99.35%) | 0.500x (99.35%) | 0.500x (99.35%) |
| (lit) INT4-model -> INT8-model | 0.500x (99.35%) | 0.500x (99.35%) | 0.500x (99.35%) |
| (iv) bp_ptq/no_first full recompute | 0.633x (99.35%) | 0.610x (99.09%) | 0.588x (98.48%) |
| (v) bp_ptq/no_first reuse (C impl.) | 0.612x (99.35%) | 0.596x (99.09%) | 0.581x (98.48%) |
| (v+) bp_ptq/no_first delta-reuse bound | 0.603x (99.35%) | 0.590x (99.09%) | 0.577x (98.48%) |
| (iv) bp_aware/no_first full recompute | not reached | 0.563x (99.20%) | 0.563x (99.20%) |
| (v) bp_aware/no_first reuse (C impl.) | not reached | 0.563x (99.20%) | 0.563x (99.20%) |
| (v+) bp_aware/no_first delta-reuse bound | not reached | 0.563x (99.20%) | 0.563x (99.20%) |
| (iv) bp_aware/all full recompute | 0.500x (99.31%) | 0.500x (99.31%) | 0.500x (99.31%) |
| (v) bp_aware/all reuse (C impl.) | 0.500x (99.31%) | 0.500x (99.31%) | 0.500x (99.31%) |
| (v+) bp_aware/all delta-reuse bound | 0.500x (99.31%) | 0.500x (99.31%) | 0.500x (99.31%) |

### Iso-accuracy energy, hard test (energy relative to static INT8; SKY130 per-MAC estimate)

| method | target = static INT8 (86.30%) | target INT8 - 0.25 pp (86.05%) | target INT8 - 1 pp (85.30%) |
|---|---|---|---|
| (i) static INT8 | 1.000x (86.30%) | 1.000x (86.30%) | 1.000x (86.30%) |
| (ii) static INT4 | not reached | not reached | 0.532x (85.83%) |
| (iii) static mixed (greedy + QAT) | 1.000x (86.30%) | 0.748x (86.12%) | 0.532x (85.83%) |
| (lit) INT4-model -> INT8-model | 0.695x (86.30%) | 0.604x (86.09%) | 0.532x (85.83%) |
| (iv) bp_ptq/no_first full recompute | not reached | 0.904x (86.20%) | 0.752x (85.33%) |
| (v) bp_ptq/no_first reuse (C impl.) | not reached | 0.815x (86.20%) | 0.706x (85.33%) |
| (v+) bp_ptq/no_first delta-reuse bound | not reached | 0.784x (86.20%) | 0.690x (85.33%) |
| (iv) bp_aware/no_first full recompute | 0.605x (86.45%) | 0.591x (86.23%) | 0.591x (86.23%) |
| (v) bp_aware/no_first reuse (C impl.) | 0.601x (86.45%) | 0.591x (86.23%) | 0.591x (86.23%) |
| (v+) bp_aware/no_first delta-reuse bound | 0.600x (86.45%) | 0.591x (86.23%) | 0.591x (86.23%) |
| (iv) bp_aware/all full recompute | 0.532x (86.45%) | 0.532x (86.45%) | 0.532x (86.45%) |
| (v) bp_aware/all reuse (C impl.) | 0.532x (86.45%) | 0.532x (86.45%) | 0.532x (86.45%) |
| (v+) bp_aware/all delta-reuse bound | 0.532x (86.45%) | 0.532x (86.45%) | 0.532x (86.45%) |

Same with pure MAC counts (W4 MAC = 1/2):

| method | target = static INT8 (86.30%) | target INT8 - 0.25 pp (86.05%) | target INT8 - 1 pp (85.30%) |
|---|---|---|---|
| (i) static INT8 | 1.000x (86.30%) | 1.000x (86.30%) | 1.000x (86.30%) |
| (ii) static INT4 | not reached | not reached | 0.500x (85.83%) |
| (iii) static mixed (greedy + QAT) | 1.000x (86.30%) | 0.731x (86.12%) | 0.500x (85.83%) |
| (lit) INT4-model -> INT8-model | 0.663x (86.30%) | 0.572x (86.09%) | 0.500x (85.83%) |
| (iv) bp_ptq/no_first full recompute | not reached | 0.876x (86.20%) | 0.724x (85.33%) |
| (v) bp_ptq/no_first reuse (C impl.) | not reached | 0.784x (86.20%) | 0.677x (85.33%) |
| (v+) bp_ptq/no_first delta-reuse bound | not reached | 0.745x (86.20%) | 0.657x (85.33%) |
| (iv) bp_aware/no_first full recompute | 0.577x (86.45%) | 0.563x (86.23%) | 0.563x (86.23%) |
| (v) bp_aware/no_first reuse (C impl.) | 0.573x (86.45%) | 0.563x (86.23%) | 0.563x (86.23%) |
| (v+) bp_aware/no_first delta-reuse bound | 0.571x (86.45%) | 0.563x (86.23%) | 0.563x (86.23%) |
| (iv) bp_aware/all full recompute | 0.500x (86.45%) | 0.500x (86.45%) | 0.500x (86.45%) |
| (v) bp_aware/all reuse (C impl.) | 0.500x (86.45%) | 0.500x (86.45%) | 0.500x (86.45%) |
| (v+) bp_aware/all delta-reuse bound | 0.500x (86.45%) | 0.500x (86.45%) | 0.500x (86.45%) |

### Iso-accuracy energy, clean test (energy relative to static INT8; SKY130 per-MAC estimate)

| method | target = static INT8 (99.96%) | target INT8 - 0.25 pp (99.71%) | target INT8 - 1 pp (98.96%) |
|---|---|---|---|
| (i) static INT8 | 1.000x (99.96%) | 1.000x (99.96%) | 1.000x (99.96%) |
| (ii) static INT4 | 0.532x (99.96%) | 0.532x (99.96%) | 0.532x (99.96%) |
| (iii) static mixed (greedy + QAT) | 0.532x (99.96%) | 0.532x (99.96%) | 0.532x (99.96%) |
| (lit) INT4-model -> INT8-model | 0.532x (99.96%) | 0.532x (99.96%) | 0.532x (99.96%) |
| (iv) bp_ptq/no_first full recompute | 0.632x (99.96%) | 0.611x (99.75%) | 0.591x (99.20%) |
| (v) bp_ptq/no_first reuse (C impl.) | 0.620x (99.96%) | 0.605x (99.75%) | 0.591x (99.20%) |
| (v+) bp_ptq/no_first delta-reuse bound | 0.616x (99.96%) | 0.603x (99.75%) | 0.591x (99.20%) |
| (iv) bp_aware/no_first full recompute | 0.591x (99.96%) | 0.591x (99.96%) | 0.591x (99.96%) |
| (v) bp_aware/no_first reuse (C impl.) | 0.591x (99.96%) | 0.591x (99.96%) | 0.591x (99.96%) |
| (v+) bp_aware/no_first delta-reuse bound | 0.591x (99.96%) | 0.591x (99.96%) | 0.591x (99.96%) |
| (iv) bp_aware/all full recompute | 0.532x (99.96%) | 0.532x (99.96%) | 0.532x (99.96%) |
| (v) bp_aware/all reuse (C impl.) | 0.532x (99.96%) | 0.532x (99.96%) | 0.532x (99.96%) |
| (v+) bp_aware/all delta-reuse bound | 0.532x (99.96%) | 0.532x (99.96%) | 0.532x (99.96%) |

Same with pure MAC counts (W4 MAC = 1/2):

| method | target = static INT8 (99.96%) | target INT8 - 0.25 pp (99.71%) | target INT8 - 1 pp (98.96%) |
|---|---|---|---|
| (i) static INT8 | 1.000x (99.96%) | 1.000x (99.96%) | 1.000x (99.96%) |
| (ii) static INT4 | 0.500x (99.96%) | 0.500x (99.96%) | 0.500x (99.96%) |
| (iii) static mixed (greedy + QAT) | 0.500x (99.96%) | 0.500x (99.96%) | 0.500x (99.96%) |
| (lit) INT4-model -> INT8-model | 0.500x (99.96%) | 0.500x (99.96%) | 0.500x (99.96%) |
| (iv) bp_ptq/no_first full recompute | 0.604x (99.96%) | 0.583x (99.75%) | 0.563x (99.20%) |
| (v) bp_ptq/no_first reuse (C impl.) | 0.592x (99.96%) | 0.577x (99.75%) | 0.563x (99.20%) |
| (v+) bp_ptq/no_first delta-reuse bound | 0.587x (99.96%) | 0.574x (99.75%) | 0.563x (99.20%) |
| (iv) bp_aware/no_first full recompute | 0.563x (99.96%) | 0.563x (99.96%) | 0.563x (99.96%) |
| (v) bp_aware/no_first reuse (C impl.) | 0.563x (99.96%) | 0.563x (99.96%) | 0.563x (99.96%) |
| (v+) bp_aware/no_first delta-reuse bound | 0.563x (99.96%) | 0.563x (99.96%) | 0.563x (99.96%) |
| (iv) bp_aware/all full recompute | 0.500x (99.96%) | 0.500x (99.96%) | 0.500x (99.96%) |
| (v) bp_aware/all reuse (C impl.) | 0.500x (99.96%) | 0.500x (99.96%) | 0.500x (99.96%) |
| (v+) bp_aware/all delta-reuse bound | 0.500x (99.96%) | 0.500x (99.96%) | 0.500x (99.96%) |

### Threshold sweep, `bp_ptq/no_first`, noisy test (SKY130 uJ/inference; static INT8 = 8.22)

| threshold | escalation rate | accuracy | (iv) full recompute | (v) reuse | (v+) delta bound |
|---|---|---|---|---|---|
| 0 | 0.0% | 97.39% | 4.85 | 4.85 | 4.85 |
| 1 | 0.3% | 97.43% | 4.88 | 4.87 | 4.87 |
| 2 | 0.5% | 97.54% | 4.90 | 4.89 | 4.88 |
| 4 | 1.3% | 97.97% | 4.96 | 4.93 | 4.92 |
| 6 | 2.0% | 98.30% | 5.02 | 4.97 | 4.95 |
| 8 | 3.0% | 98.73% | 5.10 | 5.03 | 5.01 |
| 12 | 4.3% | 99.02% | 5.21 | 5.11 | 5.07 |
| 16 | 6.1% | 99.28% | 5.35 | 5.21 | 5.16 |
| 24 | 9.8% | 99.35% | 5.66 | 5.43 | 5.35 |
| 32 | 16.0% | 99.31% | 6.17 | 5.80 | 5.66 |
| 64 | 61.7% | 99.31% | 9.93 | 8.49 | 7.96 |
| inf | 100.0% | 99.31% | 13.07 | 10.75 | 9.86 |

Escalation rate by SNR (noisy, `bp_ptq/no_first`, threshold 8): [-4,-2) dB: 7% (cheap 94.35%, INT8 98.26%); [-2,0) dB: 2% (cheap 98.11%, INT8 98.95%); [0,2) dB: 3% (cheap 96.81%, INT8 99.79%); [2,4) dB: 1% (cheap 98.52%, INT8 99.16%); [4,6) dB: 2% (cheap 99.56%, INT8 99.78%); [6,8) dB: 3% (cheap 96.97%, INT8 100.00%)

Escalation rate by SNR (hard, `bp_ptq/no_first`, threshold 8): [-10,-8) dB: 38% (cheap 60.56%, INT8 66.35%); [-8,-6) dB: 20% (cheap 80.53%, INT8 84.87%); [-6,-4) dB: 12% (cheap 91.04%, INT8 94.44%); [-4,-2) dB: 5% (cheap 95.97%, INT8 97.46%)

### Threshold sweep, `bp_aware/no_first`, noisy test (SKY130 uJ/inference; static INT8 = 8.22)

| threshold | escalation rate | accuracy | (iv) full recompute | (v) reuse | (v+) delta bound |
|---|---|---|---|---|---|
| 0 | 0.0% | 99.20% | 4.85 | 4.85 | 4.85 |
| 1 | 0.2% | 99.20% | 4.87 | 4.87 | 4.87 |
| 2 | 0.3% | 99.20% | 4.88 | 4.87 | 4.87 |
| 4 | 0.8% | 99.20% | 4.92 | 4.90 | 4.90 |
| 6 | 1.4% | 99.24% | 4.97 | 4.94 | 4.93 |
| 8 | 1.7% | 99.24% | 4.99 | 4.95 | 4.94 |
| 12 | 2.9% | 99.17% | 5.09 | 5.02 | 5.00 |
| 16 | 4.3% | 99.17% | 5.21 | 5.11 | 5.07 |
| 24 | 7.2% | 99.13% | 5.45 | 5.28 | 5.22 |
| 32 | 11.7% | 99.13% | 5.82 | 5.55 | 5.44 |
| 64 | 49.6% | 99.13% | 8.93 | 7.78 | 7.31 |
| inf | 100.0% | 99.13% | 13.07 | 10.75 | 9.78 |

Escalation rate by SNR (noisy, `bp_aware/no_first`, threshold 8): [-4,-2) dB: 4% (cheap 97.61%, INT8 97.83%); [-2,0) dB: 1% (cheap 99.37%, INT8 98.53%); [0,2) dB: 1% (cheap 99.36%, INT8 99.57%); [2,4) dB: 1% (cheap 99.16%, INT8 99.37%); [4,6) dB: 1% (cheap 99.78%, INT8 99.56%); [6,8) dB: 2% (cheap 100.00%, INT8 100.00%)

Escalation rate by SNR (hard, `bp_aware/no_first`, threshold 8): [-10,-8) dB: 37% (cheap 65.88%, INT8 64.01%); [-8,-6) dB: 22% (cheap 85.29%, INT8 84.73%); [-6,-4) dB: 11% (cheap 95.12%, INT8 94.17%); [-4,-2) dB: 4% (cheap 96.87%, INT8 96.72%)

### Energy-level policy (EXIT / ESCALATE / ACCEPT_CHEAP / SKIP)

f_low = share of inferences arriving while energy_level < min_level (ACCEPT_CHEAP), f_skip = share below skip_level (SKIP). acc(answered) excludes skipped events, acc(all) counts them as misses.

| model | split | threshold | esc. rate (high energy) | f_low | f_skip | acc (answered) | acc (all events) | mean uJ |
|---|---|---|---|---|---|---|---|---|
| bp_ptq/no_first | noisy | 4 | 1.3% | 0.00 | 0.00 | 97.97% | 97.97% | 4.93 |
| bp_ptq/no_first | noisy | 4 | 1.3% | 0.00 | 0.20 | 97.97% | 78.38% | 3.94 |
| bp_ptq/no_first | noisy | 4 | 1.3% | 0.50 | 0.00 | 97.68% | 97.68% | 4.89 |
| bp_ptq/no_first | noisy | 4 | 1.3% | 1.00 | 0.00 | 97.39% | 97.39% | 4.85 |
| bp_ptq/no_first | noisy | 8 | 3.0% | 0.00 | 0.00 | 98.73% | 98.73% | 5.03 |
| bp_ptq/no_first | noisy | 8 | 3.0% | 0.00 | 0.20 | 98.73% | 78.99% | 4.03 |
| bp_ptq/no_first | noisy | 8 | 3.0% | 0.50 | 0.00 | 98.06% | 98.06% | 4.94 |
| bp_ptq/no_first | noisy | 8 | 3.0% | 1.00 | 0.00 | 97.39% | 97.39% | 4.85 |
| bp_ptq/no_first | noisy | 16 | 6.1% | 0.00 | 0.00 | 99.28% | 99.28% | 5.21 |
| bp_ptq/no_first | noisy | 16 | 6.1% | 0.00 | 0.20 | 99.28% | 79.42% | 4.17 |
| bp_ptq/no_first | noisy | 16 | 6.1% | 0.50 | 0.00 | 98.33% | 98.33% | 5.03 |
| bp_ptq/no_first | noisy | 16 | 6.1% | 1.00 | 0.00 | 97.39% | 97.39% | 4.85 |
| bp_ptq/no_first | noisy | 32 | 16.0% | 0.00 | 0.00 | 99.31% | 99.31% | 5.80 |
| bp_ptq/no_first | noisy | 32 | 16.0% | 0.00 | 0.20 | 99.31% | 79.45% | 4.64 |
| bp_ptq/no_first | noisy | 32 | 16.0% | 0.50 | 0.00 | 98.35% | 98.35% | 5.33 |
| bp_ptq/no_first | noisy | 32 | 16.0% | 1.00 | 0.00 | 97.39% | 97.39% | 4.85 |
| bp_ptq/no_first | hard | 4 | 8.9% | 0.00 | 0.00 | 84.28% | 84.28% | 5.38 |
| bp_ptq/no_first | hard | 4 | 8.9% | 0.00 | 0.20 | 84.28% | 67.42% | 4.31 |
| bp_ptq/no_first | hard | 4 | 8.9% | 0.50 | 0.00 | 83.37% | 83.37% | 5.12 |
| bp_ptq/no_first | hard | 4 | 8.9% | 1.00 | 0.00 | 82.46% | 82.46% | 4.85 |
| bp_ptq/no_first | hard | 8 | 18.2% | 0.00 | 0.00 | 85.43% | 85.43% | 5.93 |
| bp_ptq/no_first | hard | 8 | 18.2% | 0.00 | 0.20 | 85.43% | 68.35% | 4.74 |
| bp_ptq/no_first | hard | 8 | 18.2% | 0.50 | 0.00 | 83.95% | 83.95% | 5.39 |
| bp_ptq/no_first | hard | 8 | 18.2% | 1.00 | 0.00 | 82.46% | 82.46% | 4.85 |
| bp_ptq/no_first | hard | 16 | 34.6% | 0.00 | 0.00 | 86.05% | 86.05% | 6.89 |
| bp_ptq/no_first | hard | 16 | 34.6% | 0.00 | 0.20 | 86.05% | 68.84% | 5.51 |
| bp_ptq/no_first | hard | 16 | 34.6% | 0.50 | 0.00 | 84.26% | 84.26% | 5.87 |
| bp_ptq/no_first | hard | 16 | 34.6% | 1.00 | 0.00 | 82.46% | 82.46% | 4.85 |
| bp_ptq/no_first | hard | 32 | 64.5% | 0.00 | 0.00 | 86.20% | 86.20% | 8.66 |
| bp_ptq/no_first | hard | 32 | 64.5% | 0.00 | 0.20 | 86.20% | 68.96% | 6.92 |
| bp_ptq/no_first | hard | 32 | 64.5% | 0.50 | 0.00 | 84.33% | 84.33% | 6.76 |
| bp_ptq/no_first | hard | 32 | 64.5% | 1.00 | 0.00 | 82.46% | 82.46% | 4.85 |
| bp_aware/no_first | noisy | 4 | 0.8% | 0.00 | 0.00 | 99.20% | 99.20% | 4.90 |
| bp_aware/no_first | noisy | 4 | 0.8% | 0.00 | 0.20 | 99.20% | 79.36% | 3.92 |
| bp_aware/no_first | noisy | 4 | 0.8% | 0.50 | 0.00 | 99.20% | 99.20% | 4.88 |
| bp_aware/no_first | noisy | 4 | 0.8% | 1.00 | 0.00 | 99.20% | 99.20% | 4.85 |
| bp_aware/no_first | noisy | 8 | 1.7% | 0.00 | 0.00 | 99.24% | 99.24% | 4.95 |
| bp_aware/no_first | noisy | 8 | 1.7% | 0.00 | 0.20 | 99.24% | 79.39% | 3.96 |
| bp_aware/no_first | noisy | 8 | 1.7% | 0.50 | 0.00 | 99.22% | 99.22% | 4.90 |
| bp_aware/no_first | noisy | 8 | 1.7% | 1.00 | 0.00 | 99.20% | 99.20% | 4.85 |
| bp_aware/no_first | noisy | 16 | 4.3% | 0.00 | 0.00 | 99.17% | 99.17% | 5.11 |
| bp_aware/no_first | noisy | 16 | 4.3% | 0.00 | 0.20 | 99.17% | 79.33% | 4.09 |
| bp_aware/no_first | noisy | 16 | 4.3% | 0.50 | 0.00 | 99.18% | 99.18% | 4.98 |
| bp_aware/no_first | noisy | 16 | 4.3% | 1.00 | 0.00 | 99.20% | 99.20% | 4.85 |
| bp_aware/no_first | noisy | 32 | 11.7% | 0.00 | 0.00 | 99.13% | 99.13% | 5.55 |
| bp_aware/no_first | noisy | 32 | 11.7% | 0.00 | 0.20 | 99.13% | 79.30% | 4.44 |
| bp_aware/no_first | noisy | 32 | 11.7% | 0.50 | 0.00 | 99.17% | 99.17% | 5.20 |
| bp_aware/no_first | noisy | 32 | 11.7% | 1.00 | 0.00 | 99.20% | 99.20% | 4.85 |
| bp_aware/no_first | hard | 4 | 9.8% | 0.00 | 0.00 | 86.67% | 86.67% | 5.43 |
| bp_aware/no_first | hard | 4 | 9.8% | 0.00 | 0.20 | 86.67% | 69.33% | 4.34 |
| bp_aware/no_first | hard | 4 | 9.8% | 0.50 | 0.00 | 86.45% | 86.45% | 5.14 |
| bp_aware/no_first | hard | 4 | 9.8% | 1.00 | 0.00 | 86.23% | 86.23% | 4.85 |
| bp_aware/no_first | hard | 8 | 18.0% | 0.00 | 0.00 | 86.27% | 86.27% | 5.92 |
| bp_aware/no_first | hard | 8 | 18.0% | 0.00 | 0.20 | 86.27% | 69.01% | 4.73 |
| bp_aware/no_first | hard | 8 | 18.0% | 0.50 | 0.00 | 86.25% | 86.25% | 5.39 |
| bp_aware/no_first | hard | 8 | 18.0% | 1.00 | 0.00 | 86.23% | 86.23% | 4.85 |
| bp_aware/no_first | hard | 16 | 33.2% | 0.00 | 0.00 | 85.51% | 85.51% | 6.81 |
| bp_aware/no_first | hard | 16 | 33.2% | 0.00 | 0.20 | 85.51% | 68.41% | 5.45 |
| bp_aware/no_first | hard | 16 | 33.2% | 0.50 | 0.00 | 85.87% | 85.87% | 5.83 |
| bp_aware/no_first | hard | 16 | 33.2% | 1.00 | 0.00 | 86.23% | 86.23% | 4.85 |
| bp_aware/no_first | hard | 32 | 58.7% | 0.00 | 0.00 | 85.36% | 85.36% | 8.31 |
| bp_aware/no_first | hard | 32 | 58.7% | 0.00 | 0.20 | 85.36% | 68.29% | 6.65 |
| bp_aware/no_first | hard | 32 | 58.7% | 0.50 | 0.00 | 85.80% | 85.80% | 6.58 |
| bp_aware/no_first | hard | 32 | 58.7% | 1.00 | 0.00 | 86.23% | 86.23% | 4.85 |

Plots: `pareto_base_<split>_<sky130|macs>.png`, `policy_base.png`.


## Architecture `small`: 219296 MACs / inference, layer MACs [30720, 81920, 81920, 24576, 160]

Float (BN-folded) accuracy: clean 99.86%, noisy 98.77%, hard 84.17%

### Static operating points (bit-exact int8 golden model)

| model | INT4 layers | val acc | clean | noisy | hard | uJ/inf SKY130 | uJ/inf 45nm-sys | MAC-equiv. ratio |
|---|---|---|---|---|---|---|---|---|
| static INT8 (QAT) | - | - | 99.82% | 98.77% | 84.17% | 3.70 | 270 nJ | 1.000 |
| static INT4 (QAT) | all | - | 99.82% | 98.84% | 83.37% | 1.96 | 154 nJ | 0.500 |
| mixed (greedy+QAT) | - | 99.03% | 99.82% | 98.77% | 84.17% | 3.70 | 270 nJ | 1.000 |
| mixed (greedy+QAT) | [4] | 98.98% | 99.82% | 98.88% | 83.84% | 3.69 | 269 nJ | 1.000 |
| mixed (greedy+QAT) | [0, 4] | 98.92% | 99.82% | 98.73% | 84.35% | 3.45 | 253 nJ | 0.930 |
| mixed (greedy+QAT) | [0, 3, 4] | 98.92% | 99.78% | 98.70% | 84.24% | 3.26 | 240 nJ | 0.874 |
| mixed (greedy+QAT) | [0, 1, 3, 4] | 99.03% | 99.86% | 98.77% | 83.59% | 2.61 | 197 nJ | 0.687 |
| mixed (greedy+QAT) | [0, 1, 2, 3, 4] | 98.81% | 99.82% | 98.84% | 83.37% | 1.96 | 154 nJ | 0.500 |

Static INT8 on the INT8-only baseline core (13.54 pJ/MAC): 2.97 uJ.

Greedy path (validation accuracy of the PTQ probe that chose each step): [] 99.03% -> [4] 98.98% -> [4, 0] 98.92% -> [4, 0, 3] 98.98% -> [4, 0, 3, 1] 98.52% -> [4, 0, 3, 1, 2] 98.81%

### Bit-plane cascades: cheap pass vs exact INT8 pass

| weights / bit-plane layers | split | cheap-pass acc | INT8 (escalated) acc | reuse store | mean delta density of later bp-layer inputs |
|---|---|---|---|---|---|
| bp_ptq/all | clean | 99.67% | 99.82% | 8192 B | op2: 43%, op4: 49%, op6: 49%, op8: 79% |
| bp_ptq/all | noisy | 97.79% | 98.77% | 8192 B | op2: 48%, op4: 51%, op6: 55%, op8: 80% |
| bp_ptq/all | hard | 79.57% | 83.80% | 8192 B | op2: 50%, op4: 53%, op6: 62%, op8: 84% |
| bp_ptq/no_first | clean | 99.60% | 99.82% | 8192 B | op4: 47%, op6: 48%, op8: 79% |
| bp_ptq/no_first | noisy | 97.83% | 98.88% | 8192 B | op4: 50%, op6: 54%, op8: 81% |
| bp_ptq/no_first | hard | 80.14% | 84.13% | 8192 B | op4: 52%, op6: 59%, op8: 83% |
| bp_aware/all | clean | 99.71% | 99.86% | 8192 B | op2: 42%, op4: 47%, op6: 49%, op8: 76% |
| bp_aware/all | noisy | 98.77% | 98.73% | 8192 B | op2: 48%, op4: 49%, op6: 55%, op8: 76% |
| bp_aware/all | hard | 82.57% | 83.04% | 8192 B | op2: 51%, op4: 52%, op6: 62%, op8: 80% |
| bp_aware/no_first | clean | 99.71% | 99.86% | 8192 B | op4: 46%, op6: 48%, op8: 76% |
| bp_aware/no_first | noisy | 98.73% | 98.77% | 8192 B | op4: 48%, op6: 54%, op8: 76% |
| bp_aware/no_first | hard | 82.54% | 82.97% | 8192 B | op4: 49%, op6: 60%, op8: 79% |

### Iso-accuracy energy, noisy test (energy relative to static INT8; SKY130 per-MAC estimate)

| method | target = static INT8 (98.77%) | target INT8 - 0.25 pp (98.52%) | target INT8 - 1 pp (97.77%) |
|---|---|---|---|
| (i) static INT8 | 1.000x (98.77%) | 1.000x (98.77%) | 1.000x (98.77%) |
| (ii) static INT4 | 0.532x (98.84%) | 0.532x (98.84%) | 0.532x (98.84%) |
| (iii) static mixed (greedy + QAT) | 0.532x (98.84%) | 0.532x (98.84%) | 0.532x (98.84%) |
| (lit) INT4-model -> INT8-model | 0.532x (98.84%) | 0.532x (98.84%) | 0.532x (98.84%) |
| (iv) bp_ptq/no_first full recompute | 0.632x (98.80%) | 0.623x (98.62%) | 0.597x (97.83%) |
| (v) bp_ptq/no_first reuse (C impl.) | 0.621x (98.80%) | 0.615x (98.62%) | 0.597x (97.83%) |
| (v+) bp_ptq/no_first delta-reuse bound | 0.618x (98.80%) | 0.612x (98.62%) | 0.597x (97.83%) |
| (iv) bp_aware/no_first full recompute | 0.605x (98.80%) | 0.597x (98.73%) | 0.597x (98.73%) |
| (v) bp_aware/no_first reuse (C impl.) | 0.602x (98.80%) | 0.597x (98.73%) | 0.597x (98.73%) |
| (v+) bp_aware/no_first delta-reuse bound | 0.602x (98.80%) | 0.597x (98.73%) | 0.597x (98.73%) |
| (iv) bp_aware/all full recompute | 0.532x (98.77%) | 0.532x (98.77%) | 0.532x (98.77%) |
| (v) bp_aware/all reuse (C impl.) | 0.532x (98.77%) | 0.532x (98.77%) | 0.532x (98.77%) |
| (v+) bp_aware/all delta-reuse bound | 0.532x (98.77%) | 0.532x (98.77%) | 0.532x (98.77%) |

Same with pure MAC counts (W4 MAC = 1/2):

| method | target = static INT8 (98.77%) | target INT8 - 0.25 pp (98.52%) | target INT8 - 1 pp (97.77%) |
|---|---|---|---|
| (i) static INT8 | 1.000x (98.77%) | 1.000x (98.77%) | 1.000x (98.77%) |
| (ii) static INT4 | 0.500x (98.84%) | 0.500x (98.84%) | 0.500x (98.84%) |
| (iii) static mixed (greedy + QAT) | 0.500x (98.84%) | 0.500x (98.84%) | 0.500x (98.84%) |
| (lit) INT4-model -> INT8-model | 0.500x (98.84%) | 0.500x (98.84%) | 0.500x (98.84%) |
| (iv) bp_ptq/no_first full recompute | 0.605x (98.80%) | 0.595x (98.62%) | 0.570x (97.83%) |
| (v) bp_ptq/no_first reuse (C impl.) | 0.594x (98.80%) | 0.587x (98.62%) | 0.570x (97.83%) |
| (v+) bp_ptq/no_first delta-reuse bound | 0.590x (98.80%) | 0.584x (98.62%) | 0.570x (97.83%) |
| (iv) bp_aware/no_first full recompute | 0.577x (98.80%) | 0.570x (98.73%) | 0.570x (98.73%) |
| (v) bp_aware/no_first reuse (C impl.) | 0.575x (98.80%) | 0.570x (98.73%) | 0.570x (98.73%) |
| (v+) bp_aware/no_first delta-reuse bound | 0.574x (98.80%) | 0.570x (98.73%) | 0.570x (98.73%) |
| (iv) bp_aware/all full recompute | 0.500x (98.77%) | 0.500x (98.77%) | 0.500x (98.77%) |
| (v) bp_aware/all reuse (C impl.) | 0.500x (98.77%) | 0.500x (98.77%) | 0.500x (98.77%) |
| (v+) bp_aware/all delta-reuse bound | 0.500x (98.77%) | 0.500x (98.77%) | 0.500x (98.77%) |

### Iso-accuracy energy, hard test (energy relative to static INT8; SKY130 per-MAC estimate)

| method | target = static INT8 (84.17%) | target INT8 - 0.25 pp (83.92%) | target INT8 - 1 pp (83.17%) |
|---|---|---|---|
| (i) static INT8 | 1.000x (84.17%) | 1.000x (84.17%) | 1.000x (84.17%) |
| (ii) static INT4 | not reached | not reached | 0.532x (83.37%) |
| (iii) static mixed (greedy + QAT) | 0.882x (84.24%) | 0.882x (84.24%) | 0.532x (83.37%) |
| (lit) INT4-model -> INT8-model | 0.723x (84.20%) | 0.578x (83.95%) | 0.532x (83.37%) |
| (iv) bp_ptq/no_first full recompute | 0.902x (84.28%) | 0.873x (84.06%) | 0.771x (83.19%) |
| (v) bp_ptq/no_first reuse (C impl.) | 0.806x (84.28%) | 0.786x (84.06%) | 0.716x (83.19%) |
| (v+) bp_ptq/no_first delta-reuse bound | 0.779x (84.28%) | 0.762x (84.06%) | 0.701x (83.19%) |
| (iv) bp_aware/no_first full recompute | not reached | not reached | 0.729x (83.22%) |
| (v) bp_aware/no_first reuse (C impl.) | not reached | not reached | 0.688x (83.22%) |
| (v+) bp_aware/no_first delta-reuse bound | not reached | not reached | 0.675x (83.22%) |
| (iv) bp_aware/all full recompute | not reached | not reached | 0.668x (83.26%) |
| (v) bp_aware/all reuse (C impl.) | not reached | not reached | 0.659x (83.26%) |
| (v+) bp_aware/all delta-reuse bound | not reached | not reached | 0.637x (83.26%) |

Same with pure MAC counts (W4 MAC = 1/2):

| method | target = static INT8 (84.17%) | target INT8 - 0.25 pp (83.92%) | target INT8 - 1 pp (83.17%) |
|---|---|---|---|
| (i) static INT8 | 1.000x (84.17%) | 1.000x (84.17%) | 1.000x (84.17%) |
| (ii) static INT4 | not reached | not reached | 0.500x (83.37%) |
| (iii) static mixed (greedy + QAT) | 0.874x (84.24%) | 0.874x (84.24%) | 0.500x (83.37%) |
| (lit) INT4-model -> INT8-model | 0.691x (84.20%) | 0.546x (83.95%) | 0.500x (83.37%) |
| (iv) bp_ptq/no_first full recompute | 0.874x (84.28%) | 0.845x (84.06%) | 0.744x (83.19%) |
| (v) bp_ptq/no_first reuse (C impl.) | 0.775x (84.28%) | 0.755x (84.06%) | 0.687x (83.19%) |
| (v+) bp_ptq/no_first delta-reuse bound | 0.741x (84.28%) | 0.725x (84.06%) | 0.668x (83.19%) |
| (iv) bp_aware/no_first full recompute | not reached | not reached | 0.702x (83.22%) |
| (v) bp_aware/no_first reuse (C impl.) | not reached | not reached | 0.659x (83.22%) |
| (v+) bp_aware/no_first delta-reuse bound | not reached | not reached | 0.643x (83.22%) |
| (iv) bp_aware/all full recompute | not reached | not reached | 0.636x (83.26%) |
| (v) bp_aware/all reuse (C impl.) | not reached | not reached | 0.626x (83.26%) |
| (v+) bp_aware/all delta-reuse bound | not reached | not reached | 0.599x (83.26%) |

### Iso-accuracy energy, clean test (energy relative to static INT8; SKY130 per-MAC estimate)

| method | target = static INT8 (99.82%) | target INT8 - 0.25 pp (99.57%) | target INT8 - 1 pp (98.82%) |
|---|---|---|---|
| (i) static INT8 | 1.000x (99.82%) | 1.000x (99.82%) | 1.000x (99.82%) |
| (ii) static INT4 | 0.532x (99.82%) | 0.532x (99.82%) | 0.532x (99.82%) |
| (iii) static mixed (greedy + QAT) | 0.532x (99.82%) | 0.532x (99.82%) | 0.532x (99.82%) |
| (lit) INT4-model -> INT8-model | 0.532x (99.82%) | 0.532x (99.82%) | 0.532x (99.82%) |
| (iv) bp_ptq/no_first full recompute | 0.627x (99.82%) | 0.597x (99.60%) | 0.597x (99.60%) |
| (v) bp_ptq/no_first reuse (C impl.) | 0.617x (99.82%) | 0.597x (99.60%) | 0.597x (99.60%) |
| (v+) bp_ptq/no_first delta-reuse bound | 0.614x (99.82%) | 0.597x (99.60%) | 0.597x (99.60%) |
| (iv) bp_aware/no_first full recompute | 0.602x (99.82%) | 0.597x (99.71%) | 0.597x (99.71%) |
| (v) bp_aware/no_first reuse (C impl.) | 0.601x (99.82%) | 0.597x (99.71%) | 0.597x (99.71%) |
| (v+) bp_aware/no_first delta-reuse bound | 0.600x (99.82%) | 0.597x (99.71%) | 0.597x (99.71%) |
| (iv) bp_aware/all full recompute | 0.540x (99.82%) | 0.532x (99.71%) | 0.532x (99.71%) |
| (v) bp_aware/all reuse (C impl.) | 0.540x (99.82%) | 0.532x (99.71%) | 0.532x (99.71%) |
| (v+) bp_aware/all delta-reuse bound | 0.538x (99.82%) | 0.532x (99.71%) | 0.532x (99.71%) |

Same with pure MAC counts (W4 MAC = 1/2):

| method | target = static INT8 (99.82%) | target INT8 - 0.25 pp (99.57%) | target INT8 - 1 pp (98.82%) |
|---|---|---|---|
| (i) static INT8 | 1.000x (99.82%) | 1.000x (99.82%) | 1.000x (99.82%) |
| (ii) static INT4 | 0.500x (99.82%) | 0.500x (99.82%) | 0.500x (99.82%) |
| (iii) static mixed (greedy + QAT) | 0.500x (99.82%) | 0.500x (99.82%) | 0.500x (99.82%) |
| (lit) INT4-model -> INT8-model | 0.500x (99.82%) | 0.500x (99.82%) | 0.500x (99.82%) |
| (iv) bp_ptq/no_first full recompute | 0.599x (99.82%) | 0.570x (99.60%) | 0.570x (99.60%) |
| (v) bp_ptq/no_first reuse (C impl.) | 0.590x (99.82%) | 0.570x (99.60%) | 0.570x (99.60%) |
| (v+) bp_ptq/no_first delta-reuse bound | 0.586x (99.82%) | 0.570x (99.60%) | 0.570x (99.60%) |
| (iv) bp_aware/no_first full recompute | 0.575x (99.82%) | 0.570x (99.71%) | 0.570x (99.71%) |
| (v) bp_aware/no_first reuse (C impl.) | 0.573x (99.82%) | 0.570x (99.71%) | 0.570x (99.71%) |
| (v+) bp_aware/no_first delta-reuse bound | 0.573x (99.82%) | 0.570x (99.71%) | 0.570x (99.71%) |
| (iv) bp_aware/all full recompute | 0.508x (99.82%) | 0.500x (99.71%) | 0.500x (99.71%) |
| (v) bp_aware/all reuse (C impl.) | 0.508x (99.82%) | 0.500x (99.71%) | 0.500x (99.71%) |
| (v+) bp_aware/all delta-reuse bound | 0.506x (99.82%) | 0.500x (99.71%) | 0.500x (99.71%) |

### Threshold sweep, `bp_ptq/no_first`, noisy test (SKY130 uJ/inference; static INT8 = 3.70)

| threshold | escalation rate | accuracy | (iv) full recompute | (v) reuse | (v+) delta bound |
|---|---|---|---|---|---|
| 0 | 0.0% | 97.83% | 2.21 | 2.21 | 2.21 |
| 1 | 0.1% | 97.83% | 2.21 | 2.21 | 2.21 |
| 2 | 0.4% | 97.93% | 2.22 | 2.22 | 2.22 |
| 4 | 1.1% | 98.15% | 2.25 | 2.23 | 2.23 |
| 6 | 1.6% | 98.41% | 2.27 | 2.25 | 2.24 |
| 8 | 2.5% | 98.62% | 2.30 | 2.27 | 2.26 |
| 12 | 4.5% | 98.66% | 2.37 | 2.32 | 2.31 |
| 16 | 6.8% | 98.70% | 2.46 | 2.38 | 2.36 |
| 24 | 12.0% | 98.84% | 2.65 | 2.51 | 2.47 |
| 32 | 19.6% | 98.88% | 2.93 | 2.70 | 2.63 |
| 64 | 65.5% | 98.88% | 4.63 | 3.86 | 3.63 |
| inf | 100.0% | 98.88% | 5.90 | 4.74 | 4.38 |

Escalation rate by SNR (noisy, `bp_ptq/no_first`, threshold 8): [-4,-2) dB: 6% (cheap 93.91%, INT8 97.17%); [-2,0) dB: 4% (cheap 97.89%, INT8 98.32%); [0,2) dB: 2% (cheap 98.51%, INT8 98.72%); [2,4) dB: 1% (cheap 98.52%, INT8 99.37%); [4,6) dB: 1% (cheap 99.34%, INT8 100.00%); [6,8) dB: 2% (cheap 98.83%, INT8 99.77%)

Escalation rate by SNR (hard, `bp_ptq/no_first`, threshold 8): [-10,-8) dB: 38% (cheap 58.37%, INT8 60.25%); [-8,-6) dB: 26% (cheap 76.61%, INT8 84.17%); [-6,-4) dB: 13% (cheap 90.09%, INT8 93.35%); [-4,-2) dB: 6% (cheap 93.73%, INT8 96.72%)

### Threshold sweep, `bp_aware/no_first`, noisy test (SKY130 uJ/inference; static INT8 = 3.70)

| threshold | escalation rate | accuracy | (iv) full recompute | (v) reuse | (v+) delta bound |
|---|---|---|---|---|---|
| 0 | 0.0% | 98.73% | 2.21 | 2.21 | 2.21 |
| 1 | 0.1% | 98.73% | 2.21 | 2.21 | 2.21 |
| 2 | 0.4% | 98.70% | 2.22 | 2.22 | 2.22 |
| 4 | 1.1% | 98.91% | 2.25 | 2.23 | 2.23 |
| 6 | 1.6% | 98.80% | 2.26 | 2.25 | 2.24 |
| 8 | 2.0% | 98.80% | 2.28 | 2.26 | 2.25 |
| 12 | 3.6% | 98.73% | 2.34 | 2.30 | 2.29 |
| 16 | 5.3% | 98.77% | 2.40 | 2.34 | 2.32 |
| 24 | 10.4% | 98.77% | 2.59 | 2.47 | 2.43 |
| 32 | 16.8% | 98.77% | 2.83 | 2.63 | 2.57 |
| 64 | 66.8% | 98.77% | 4.68 | 3.90 | 3.65 |
| inf | 100.0% | 98.77% | 5.90 | 4.74 | 4.37 |

Escalation rate by SNR (noisy, `bp_aware/no_first`, threshold 8): [-4,-2) dB: 5% (cheap 96.74%, INT8 96.96%); [-2,0) dB: 2% (cheap 98.53%, INT8 98.53%); [0,2) dB: 2% (cheap 99.15%, INT8 98.51%); [2,4) dB: 1% (cheap 98.73%, INT8 99.16%); [4,6) dB: 0% (cheap 99.78%, INT8 100.00%); [6,8) dB: 1% (cheap 99.53%, INT8 99.53%)

Escalation rate by SNR (hard, `bp_aware/no_first`, threshold 8): [-10,-8) dB: 45% (cheap 58.22%, INT8 58.22%); [-8,-6) dB: 28% (cheap 81.23%, INT8 82.91%); [-6,-4) dB: 13% (cheap 92.67%, INT8 92.13%); [-4,-2) dB: 6% (cheap 95.97%, INT8 96.57%)

### Energy-level policy (EXIT / ESCALATE / ACCEPT_CHEAP / SKIP)

f_low = share of inferences arriving while energy_level < min_level (ACCEPT_CHEAP), f_skip = share below skip_level (SKIP). acc(answered) excludes skipped events, acc(all) counts them as misses.

| model | split | threshold | esc. rate (high energy) | f_low | f_skip | acc (answered) | acc (all events) | mean uJ |
|---|---|---|---|---|---|---|---|---|
| bp_ptq/no_first | noisy | 4 | 1.1% | 0.00 | 0.00 | 98.15% | 98.15% | 2.23 |
| bp_ptq/no_first | noisy | 4 | 1.1% | 0.00 | 0.20 | 98.15% | 78.52% | 1.79 |
| bp_ptq/no_first | noisy | 4 | 1.1% | 0.50 | 0.00 | 97.99% | 97.99% | 2.22 |
| bp_ptq/no_first | noisy | 4 | 1.1% | 1.00 | 0.00 | 97.83% | 97.83% | 2.21 |
| bp_ptq/no_first | noisy | 8 | 2.5% | 0.00 | 0.00 | 98.62% | 98.62% | 2.27 |
| bp_ptq/no_first | noisy | 8 | 2.5% | 0.00 | 0.20 | 98.62% | 78.90% | 1.82 |
| bp_ptq/no_first | noisy | 8 | 2.5% | 0.50 | 0.00 | 98.22% | 98.22% | 2.24 |
| bp_ptq/no_first | noisy | 8 | 2.5% | 1.00 | 0.00 | 97.83% | 97.83% | 2.21 |
| bp_ptq/no_first | noisy | 16 | 6.8% | 0.00 | 0.00 | 98.70% | 98.70% | 2.38 |
| bp_ptq/no_first | noisy | 16 | 6.8% | 0.00 | 0.20 | 98.70% | 78.96% | 1.90 |
| bp_ptq/no_first | noisy | 16 | 6.8% | 0.50 | 0.00 | 98.26% | 98.26% | 2.29 |
| bp_ptq/no_first | noisy | 16 | 6.8% | 1.00 | 0.00 | 97.83% | 97.83% | 2.21 |
| bp_ptq/no_first | noisy | 32 | 19.6% | 0.00 | 0.00 | 98.88% | 98.88% | 2.70 |
| bp_ptq/no_first | noisy | 32 | 19.6% | 0.00 | 0.20 | 98.88% | 79.10% | 2.16 |
| bp_ptq/no_first | noisy | 32 | 19.6% | 0.50 | 0.00 | 98.35% | 98.35% | 2.46 |
| bp_ptq/no_first | noisy | 32 | 19.6% | 1.00 | 0.00 | 97.83% | 97.83% | 2.21 |
| bp_ptq/no_first | hard | 4 | 10.4% | 0.00 | 0.00 | 82.39% | 82.39% | 2.47 |
| bp_ptq/no_first | hard | 4 | 10.4% | 0.00 | 0.20 | 82.39% | 65.91% | 1.98 |
| bp_ptq/no_first | hard | 4 | 10.4% | 0.50 | 0.00 | 81.27% | 81.27% | 2.34 |
| bp_ptq/no_first | hard | 4 | 10.4% | 1.00 | 0.00 | 80.14% | 80.14% | 2.21 |
| bp_ptq/no_first | hard | 8 | 20.4% | 0.00 | 0.00 | 83.55% | 83.55% | 2.72 |
| bp_ptq/no_first | hard | 8 | 20.4% | 0.00 | 0.20 | 83.55% | 66.84% | 2.18 |
| bp_ptq/no_first | hard | 8 | 20.4% | 0.50 | 0.00 | 81.85% | 81.85% | 2.47 |
| bp_ptq/no_first | hard | 8 | 20.4% | 1.00 | 0.00 | 80.14% | 80.14% | 2.21 |
| bp_ptq/no_first | hard | 16 | 38.4% | 0.00 | 0.00 | 84.13% | 84.13% | 3.18 |
| bp_ptq/no_first | hard | 16 | 38.4% | 0.00 | 0.20 | 84.13% | 67.30% | 2.54 |
| bp_ptq/no_first | hard | 16 | 38.4% | 0.50 | 0.00 | 82.14% | 82.14% | 2.69 |
| bp_ptq/no_first | hard | 16 | 38.4% | 1.00 | 0.00 | 80.14% | 80.14% | 2.21 |
| bp_ptq/no_first | hard | 32 | 68.6% | 0.00 | 0.00 | 84.13% | 84.13% | 3.94 |
| bp_ptq/no_first | hard | 32 | 68.6% | 0.00 | 0.20 | 84.13% | 67.30% | 3.16 |
| bp_ptq/no_first | hard | 32 | 68.6% | 0.50 | 0.00 | 82.14% | 82.14% | 3.08 |
| bp_ptq/no_first | hard | 32 | 68.6% | 1.00 | 0.00 | 80.14% | 80.14% | 2.21 |
| bp_aware/no_first | noisy | 4 | 1.1% | 0.00 | 0.00 | 98.91% | 98.91% | 2.23 |
| bp_aware/no_first | noisy | 4 | 1.1% | 0.00 | 0.20 | 98.91% | 79.13% | 1.79 |
| bp_aware/no_first | noisy | 4 | 1.1% | 0.50 | 0.00 | 98.82% | 98.82% | 2.22 |
| bp_aware/no_first | noisy | 4 | 1.1% | 1.00 | 0.00 | 98.73% | 98.73% | 2.21 |
| bp_aware/no_first | noisy | 8 | 2.0% | 0.00 | 0.00 | 98.80% | 98.80% | 2.26 |
| bp_aware/no_first | noisy | 8 | 2.0% | 0.00 | 0.20 | 98.80% | 79.04% | 1.81 |
| bp_aware/no_first | noisy | 8 | 2.0% | 0.50 | 0.00 | 98.77% | 98.77% | 2.23 |
| bp_aware/no_first | noisy | 8 | 2.0% | 1.00 | 0.00 | 98.73% | 98.73% | 2.21 |
| bp_aware/no_first | noisy | 16 | 5.3% | 0.00 | 0.00 | 98.77% | 98.77% | 2.34 |
| bp_aware/no_first | noisy | 16 | 5.3% | 0.00 | 0.20 | 98.77% | 79.01% | 1.87 |
| bp_aware/no_first | noisy | 16 | 5.3% | 0.50 | 0.00 | 98.75% | 98.75% | 2.27 |
| bp_aware/no_first | noisy | 16 | 5.3% | 1.00 | 0.00 | 98.73% | 98.73% | 2.21 |
| bp_aware/no_first | noisy | 32 | 16.8% | 0.00 | 0.00 | 98.77% | 98.77% | 2.63 |
| bp_aware/no_first | noisy | 32 | 16.8% | 0.00 | 0.20 | 98.77% | 79.01% | 2.11 |
| bp_aware/no_first | noisy | 32 | 16.8% | 0.50 | 0.00 | 98.75% | 98.75% | 2.42 |
| bp_aware/no_first | noisy | 32 | 16.8% | 1.00 | 0.00 | 98.73% | 98.73% | 2.21 |
| bp_aware/no_first | hard | 4 | 10.2% | 0.00 | 0.00 | 82.86% | 82.86% | 2.46 |
| bp_aware/no_first | hard | 4 | 10.2% | 0.00 | 0.20 | 82.86% | 66.29% | 1.97 |
| bp_aware/no_first | hard | 4 | 10.2% | 0.50 | 0.00 | 82.70% | 82.70% | 2.34 |
| bp_aware/no_first | hard | 4 | 10.2% | 1.00 | 0.00 | 82.54% | 82.54% | 2.21 |
| bp_aware/no_first | hard | 8 | 22.5% | 0.00 | 0.00 | 83.15% | 83.15% | 2.78 |
| bp_aware/no_first | hard | 8 | 22.5% | 0.00 | 0.20 | 83.15% | 66.52% | 2.22 |
| bp_aware/no_first | hard | 8 | 22.5% | 0.50 | 0.00 | 82.84% | 82.84% | 2.49 |
| bp_aware/no_first | hard | 8 | 22.5% | 1.00 | 0.00 | 82.54% | 82.54% | 2.21 |
| bp_aware/no_first | hard | 16 | 39.4% | 0.00 | 0.00 | 82.97% | 82.97% | 3.21 |
| bp_aware/no_first | hard | 16 | 39.4% | 0.00 | 0.20 | 82.97% | 66.38% | 2.56 |
| bp_aware/no_first | hard | 16 | 39.4% | 0.50 | 0.00 | 82.75% | 82.75% | 2.71 |
| bp_aware/no_first | hard | 16 | 39.4% | 1.00 | 0.00 | 82.54% | 82.54% | 2.21 |
| bp_aware/no_first | hard | 32 | 70.1% | 0.00 | 0.00 | 82.97% | 82.97% | 3.98 |
| bp_aware/no_first | hard | 32 | 70.1% | 0.00 | 0.20 | 82.97% | 66.38% | 3.19 |
| bp_aware/no_first | hard | 32 | 70.1% | 0.50 | 0.00 | 82.75% | 82.75% | 3.10 |
| bp_aware/no_first | hard | 32 | 70.1% | 1.00 | 0.00 | 82.54% | 82.54% | 2.21 |

Plots: `pareto_small_<split>_<sky130|macs>.png`, `policy_small.png`.

