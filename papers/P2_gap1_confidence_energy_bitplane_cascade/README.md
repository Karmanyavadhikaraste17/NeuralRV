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

1. **Seeds.** Add a `--seed` option to `models/flagship_study/train_variants.py` (it does not exist yet).
   Then, for S in 1 2 3:
   ```
   python models/flagship_study/train_variants.py --seed S
   python models/flagship_study/train_variants.py --arch small --seed S
   python models/flagship_study/study.py ; python models/flagship_study/study.py --arch small
   python models/flagship_study/make_report.py
   ```
   Report the mean and a 95 % CI for every row of Table III. Budget: about 1.5 h per seed on 2 cores.
2. **Distribution-shift protocol** (the experiment that decides the framing). Tune the static
   mixed-precision model on the *noisy* validation split. Then evaluate it and the cascade on *hard*.
   If the cascade recovers INT8 accuracy at lower energy than the shifted static model, that is the
   robustness claim.
3. **KWS (Google Speech Commands v2).** The download failed with HTTP 403 in the build container. On your
   PC: `models/kws_dscnn/` has the DS-CNN. Download the dataset (TensorFlow Datasets or the original
   tarball), train with QAT, and add the variant pipeline of `flagship_study` for it.
4. **MIMII (or ToyADMOS) anomaly detection.** This is a task where INT4 may lose 1-2 pp. Without such
   a task the cascade has nothing to recover.
5. **Software-gated baseline.** Make the same decision on the CPU (C `nrv_nn` cascade, which already
   exists: `sdk/examples/always_on_vibration CASCADE=1`). Compare cycles with the VMM path
   (`CASCADE=1 VMM=1`). Then measure the energy of both on the board.
6. **Board energy per decision** (EXIT / ESCALATE / ACCEPT_CHEAP / SKIP): build the NPU v2 SoC
   (`NRV_NPU_V2=1` in the .qsf, 25 MHz) and flash `always_on_vibration` with `CASCADE=1 VMM=1`.
   Measure with the INA226 kit (`docs/ENERGY_METHOD.md`, level 2). Also run the FPGA level-1 estimate:
   ```
   python tools/energy/estimate.py --power tools/energy/power_fpga_de2115.yaml \
          --from-log sdk/build/simapps/logs/always_on_vibration-cascade-vmm.log
   ```
7. **v2.1 sign-off power.** Run the full TT flow (`asic/README.md` section 8) and replace every GR
   number. Also harden an INT8-only v2.1 baseline (`NRV_BASELINE=1`), so that Table II has a
   same-generation reference.
8. **Silicon** (only if TTSKY27a chips return in ~Nov 2027). Run BENCH in BP hi, BP lo and W8A8 at swept
   sparsity on the TT demo board (`asic/tt_submission/docs/info.md`).

## Prior work to read in full before submission
Springer 2026 cascade paper (DOI 10.1007/s44443-026-01526-4; title and authors still unknown),
Precision on Demand (arXiv 2611.14418), DATE 2026 bit-shareable paper, SLICE-CiM, POLARON, and any
2027 follow-ups from the IIT Indore (Vishvakarma) group. Rerun the quarterly searches listed in
`docs/research/NeuralRV research gaps verified.md` section 6 two weeks before submitting.
