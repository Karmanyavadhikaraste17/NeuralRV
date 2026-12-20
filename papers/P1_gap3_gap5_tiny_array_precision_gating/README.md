# P1: Where precision scaling and zero gating stop paying on a 4x4 INT8 NPU (Gaps 3 + 5)

**Target:** AICAS 2027, paper deadline **13 Apr 2027** (verified in the IEEE CASS CFP, see
`docs/research/NeuralRV research gaps verified.md`). Fallback: APCCAS 2027, 27 Apr 2027.
Format: IEEE conference, 4 pages (`IEEEtran`, `conference` option). The current draft compiles to
4 pages including references.

```
pdflatex main && bibtex main && pdflatex main && pdflatex main
```

Files: `main.tex`, `refs.bib`, `figs/` (copied from `asic/results/sky130_adaptive_50/layout.png` and
`models/flagship_study/pareto_base_noisy_sky130.png`). Red `[TODO: ...]` marks in the PDF are the
places where numbers are still missing. Remove all of them before you submit.

## Where every number comes from

| Paper item | Repo source | Evidence level |
|---|---|---|
| Table II (pJ/MAC, v2.0 baseline and adaptive) | `asic/README.md` section H5 | post-route SPEF + unit-delay VCD (PL) |
| Table II (v2.1 column) | `asic/README.md` section 5, `asic/results/tt_v21_50/power_vcd_postgrt_est.json` | post-global-route, estimated RC (GR) |
| Table III (f*) | computed from Table II (formulas are in comments in `main.tex`) | derived |
| Zero-skip gate-level toggles | `sim/npu_v2/RESULTS.md` section 3.4 | gate-level (GL) |
| Tile skip 0.59x, SRAM about half of the energy | `sim/npu_v2/RESULTS.md` section 3.2 | RTL activity x 45 nm model (MD) |
| Table IV (CWRU uJ/inference, accuracies) | `models/flagship_study/RESULTS.md`, architecture `base`, static operating points | PL per-MAC x real MAC counts |
| Spatial utilisation of the layers | computed from the layer shapes in `litex/RESULTS_v2.md` Table 1 | derived |
| Temporal utilisation (217 k of 3.98 M cycles; 112 of 4,368) | `TESTING.md`, `README.md` | RTL simulation |
| Table V (Quartus) | `docs/QUARTUS_RESULTS.md` runs 1 and 3 | Quartus fitter (QM), PowerPlay vectorless (QV) |
| Logic depth 64 -> 34 | `sim/npu_v2/RESULTS_v2_1.md` section 3.1 | yosys `ltp` |

## Experiments that remain (in priority order), with exact commands

1. **DONE — `papers/P1_gap3_gap5_tiny_array_precision_gating/scripts/layer_sparsity.py`**: measured
   per-layer `x == x_zp` over all 2,760 CWRU test windows in `nrvc` (`36.2%` noisy / `34.0%` hard
   weighted on `base` QAT INT8; Conv0/FC 0.5–5.6%, Conv1–3 34–52%). Results saved to
   `scripts/layer_sparsity_results.json` and integrated into Section V (`tab:cwru` discussion).
2. **v2.1 sign-off numbers** (replace every GR number). Note: the `rq_q -> nrv_confidence`
   1-cycle pipeline register fix has been applied in `asic/src/tt_um_neuralrv_vmm.v` and
   `asic/tt_submission/src/tt_um_neuralrv_vmm.v` (+ Questa `vlog` 0 errors/0 warnings), but
   full LibreLane P&R + DRC/LVS still needs Docker/Linux or Tiny Tapeout GitHub Actions (`gds.yaml`).
   **Also harden a v2.1 *baseline* (`NRV_BASELINE=1`).** Without it, Table III's v2.1 rows mix bases.
3. **DONE — Quartus v2.1** (Table V, Runs 5–7): compiled legacy+WFI (25/50 MHz) and NPU v2.1
   (`PIPE_RECOMB=1`, 25 MHz) in Quartus 24.1; recorded in `docs/QUARTUS_RESULTS.md` and `tab:fpga`.
4. **Board energy (level 2, `docs/ENERGY_METHOD.md`)**: pending physical DE2-115 + INA226 hardware.
5. **Glitch-aware power**: SDF-annotated gate-level simulation (or OpenROAD glitch flow); requires
   post-route SDF from Linux EDA tools.
6. **N = 8** hardening (the array-size axis of the break-even map, optional for AICAS; requires Linux EDA).
7. **DONE — 3 training seeds** for CWRU (`--seed 0 1 2` in `models/flagship_study/train_variants.py` and
   `study.py`, summarized in `models/flagship_study/MULTISEED_SUMMARY.md` and integrated into Section V).

## Before submission
* Read MaskPE (arXiv 2611.26432) in full. If it gates activations on tiny arrays, reword the related
  work.
* Fill in the `VERIFY` notes in `refs.bib`. Check the AICAS page limit and the double-blind rules.
* Remove the repository name if the review is double-blind (`\cite{neuralrv}` is anonymised).
