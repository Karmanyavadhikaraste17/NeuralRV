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
