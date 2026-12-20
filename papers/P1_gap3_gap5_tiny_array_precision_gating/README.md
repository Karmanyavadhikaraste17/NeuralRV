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

1. **Per-layer activation sparsity of the CWRU layers** (re-weights Table IV with the 50 % / 80 %
   per-MAC energies). There is no script for this yet. Write
   `papers/P1_gap3_gap5_tiny_array_precision_gating/scripts/layer_sparsity.py`. It should load the nrvc
   golden model used by `models/flagship_study/study.py` and count `x == x_zp` per layer input over the
   2,760 test windows per split. Then interpolate the per-MAC energy between the 0 / 50 / 80 % rows of
   Table II.
2. **v2.1 sign-off numbers** (replace every GR number). Run the full TT flow:
   ```
   cd asic && . scripts/env.sh
   python scripts/run_tt.py tt_v21_50
   python scripts/power.py <run dir> adaptive results/tt_v21_50/power_vcd.json
   python scripts/energy_table.py results/tt_v21_50/power_vcd.json \
          results/sky130_adaptive_50/power_vcd.json results/sky130_baseline_50/power_vcd.json
   ```
   Or push `asic/tt_submission` to GitHub and let the TT GDS action run (see `asic/README.md` section 6).
   **Also harden a v2.1 *baseline* (`NRV_BASELINE=1`).** Without it, Table III's v2.1 rows mix bases.
3. **Quartus v2.1** (Table V, run 5+): uncomment `VERILOG_MACRO "NRV_NPU_V2=1"` in
   `synth/NeuralRV_DE2_115.qsf`, then compile at 25 MHz and at 50 MHz. Record the results in
   `docs/QUARTUS_RESULTS.md` using the same columns.
4. **Board energy (level 2, `docs/ENERGY_METHOD.md`)**: INA226 on the 12 V input of the DE2-115. Replace
   `work()` in `sdk/examples/power_monitor` with a loop of NPU v2 jobs (W8A8, W4A8, zero-skip on/off;
   use `sdk/examples/vmm_adaptive_demo` as the driver example). Then run:
   ```
   make -C sdk APP=examples/power_monitor flash-jtag
   python tools/energy/ina226_logger.py --port COMx --out p1_w8a8.csv
   ```
   Report E = (P_active - P_idle) * t with the 95 % confidence interval that the logger prints. Mind
   the observer effect described in ENERGY_METHOD.md: read the INA226 from a second MCU or PC if you can.
5. **Glitch-aware power**: SDF-annotated gate-level simulation (Questa with an SDF from OpenROAD) or the
   OpenROAD glitch flow. This one is needed only to strengthen the zero-gating claim.
6. **N = 8** hardening (the array-size axis of the break-even map). This one is optional for AICAS.
7. **3 training seeds** for Table IV. `train_variants.py` has no `--seed` option yet (only `--arch`,
   `--steps`, `--qsteps`). Add one that seeds torch/numpy and writes to `ckpt/seed<S>/`, then rerun
   `study.py` and `make_report.py` for each seed and report mean and std.

## Before submission
* Read MaskPE (arXiv 2611.26432) in full. If it gates activations on tiny arrays, reword the related
  work.
* Fill in the `VERIFY` notes in `refs.bib`. Check the AICAS page limit and the double-blind rules.
* Remove the repository name if the review is double-blind (`\cite{neuralrv}` is anonymised).
