# P2 (flagship): confidence- and energy-gated bit-plane cascade (Gap 1, with Gap 2 as the exit action)

**Target:** ISCAS 2028. The deadline is expected around mid-October 2027, but this is **unverified**:
check the ISCAS 2028 CFP. Alternative: DATE 2028 (~Sep 2027, unverified). Journal version with
silicon: IEEE TCAS-II brief or IEEE Embedded Systems Letters.
The draft is set in `IEEEtran` conference format and compiles to 4 pages. Note that ISCAS allows 4
pages + 1 page of references. Keep the "Missing experiments" block until it is empty.

```
pdflatex main && bibtex main && pdflatex main && pdflatex main
```

## The claim, worded narrowly (do not widen it)
Use a hardware escalation controller for a tiny INT8 VMM. It combines an output-confidence margin with an
energy-level input. It uses bit-plane (MSB-shared) weights, so that INT4 -> INT8 escalation adds only
the low-plane partial sums. The escalated result is bit-identical to W8A8, and weight storage is 1.0x.
**Not** "first confidence-gated escalation" and **not** "first runtime precision switching".
The energy claim must be made against a **tuned static mixed-precision** baseline.
The current real-data evidence (CWRU) does **not** yet support a general energy-saving claim; see the
honest findings in `models/flagship_study/RESULTS.md`.

## Where every number comes from

| Paper item | Repo source | Level |
|---|---|---|
| Lemma / proposition, 15.7 M exhaustive products, 10^4 layers | `CONTRACTS.md` section 5, `sim/npu_v2/bp_proof.py`, `sim/npu_v2/RESULTS_v2_1.md` section 2.1 | proof + exhaustive check |
| About 258 k RTL checks per simulator, mutation table | `sim/npu_v2/RESULTS_v2_1.md` sections 2.2, 2.3 | RTL simulation |
| 1,200 BP jobs, 1,632 escalated outputs, gate-level PASS | `asic/README.md` section 1 | cocotb RTL + gate level |
| BP mode area (24,798 vs 25,267 GE) | `sim/npu_v2/RESULTS_v2_1.md` section 3.1 | yosys generic GE |
| Table I (v2.1 slice) | `asic/README.md` sections 2, 3, 5 | synthesis / post-GRT estimated RC |
| RTL-model p* 0.45 -> 0.81-0.83, 1.09-1.11x | `sim/npu_v2/RESULTS_v2_1.md` sections 4.1, 4.2 | RTL activity x 45 nm model |
| Table II (post-layout p*) | `asic/README.md` section 5 | GR (v2.1) and PL (v2.0 baseline) |
| Table III, static points, SNR breakdown, policy numbers | `models/flagship_study/RESULTS.md` | bit-exact golden model x PL per-MAC |
| SoC cycles 3.98 M / 8.73 M, 217 k busy | `TESTING.md` | full-SoC RTL simulation |
| Figures | `models/flagship_study/pareto_small_hard_sky130.png`, `policy_base.png` (copied to `figs/`) | |

## Missing experiments (in order) and how to run them

1. **DONE — Seeds (3 seeds, `small` + `base`).** Added `--seed` to
   `models/flagship_study/train_variants.py` and `study.py`, ran seeds `0, 1, 2`, aggregated mean/std
   and 95% CIs via `aggregate_seeds.py` (`MULTISEED_SUMMARY.md`), and updated Table III (`tab:iso`).
2. **DONE — Distribution-shift protocol.** Evaluated static mixed precision selected on pre-shift
   `val_noisy_acc` (or `val_acc`) vs the un-retuned `bp_ptq/no_first` cascade on `hard` (`dist_shift`
   in `study.py` & `MULTISEED_SUMMARY.md`), and added to Section V.
3. **DONE — KWS (Google Speech Commands v0.02).** Trained 30-epoch `dscnn64` and `dscnn32` on real
   data (`81,918` train / `5,055` val / `5,688` test) via `models/kws_dscnn/run_kws_pc.py`, verified
   bit-exact golden INT8/W4A8/cascade sweep (`models/kws_dscnn/RESULTS.md` & `runs/full_20261220/`),
   and added Section V-C to `main.tex`.
   **Still open, script ready:** `python models/kws_dscnn/kws_static_vs_cascade.py` on the PC that holds the KWS
   features. It compares the cascade with the best of all 64 static INT4/INT8 assignments (choices on validation,
   test once, exact McNemar and 95 % interval). **This decides P2 on KWS: if the static mix wins at equal accuracy,
   the energy claim is dropped.** Checked here only on augmented copies of the 60 stored clips, not on the dataset.
4. **MIMII (or ToyADMOS) anomaly detection.** Open: Zenodo raw MIMII archives are 6.6–10.4 GB each
   (DCASE2020 single-channel MIMII is ~1.0–1.3 GB per machine). Needs full training pipeline if added.
5. **Software-gated vs hardware-gated baseline.** RTL SoC cycle comparison already measured (`sdk`
   `always_on_vibration` `CASCADE=1` vs `CASCADE=1 VMM=1`: `5.37M/10.64M` vs `3.98M/8.73M` cycles);
   DE2-115 board measurement pending physical hardware.
6. **Board energy per decision** (EXIT / ESCALATE / ACCEPT_CHEAP / SKIP): DE2-115 QSF compiled cleanly
   (Quartus Run 7: 23,402 LEs, 42.01 MHz); board INA226 logging pending physical DE2-115 + INA226.
7. **v2.1 sign-off power & Tiny Tapeout GDS.** Wrapper pipeline register fix (`cf_valid_r` etc.) added
   in `asic/tt_submission/src/tt_um_neuralrv_vmm.v` (Questa `vlog` 0 errors); full LibreLane P&R,
   DRC/LVS, and v2.1 baseline hardening require Docker/Linux or TT GitHub Action (`gds.yaml`).
8. **Silicon** (only if TTSKY27a chips return in ~Nov 2027). Run BENCH on TT demo board.

## Prior work to read in full before submission
Springer 2026 cascade paper (DOI 10.1007/s44443-026-01526-4; title and authors still unknown),
Precision on Demand (arXiv 2611.14418), DATE 2026 bit-shareable paper, SLICE-CiM, POLARON, and any
2027 follow-ups from the IIT Indore (Vishvakarma) group. Rerun the quarterly searches listed in
`docs/research/research-gaps-verified.md` section 6 two weeks before submitting.
