# P3: one INT8 NPU, two couplings, open RISC-V platform (Gaps 4 + 8)

**Targets:** tinyML Research Symposium, CARRV (workshop with ISCA), or the RISC-V Summit Europe poster
track. VLSID 2028 (~Aug 2027) is an alternative. **All of these dates are unverified**: check each CFP.
The draft uses `IEEEtran` conference format (4 pages). If the venue uses an ACM or custom template,
re-format it at submission.

```
pdflatex main && bibtex main && pdflatex main && pdflatex main
```

## Claim (narrow)
For one INT8 datapath design attached to VexRiscv/LiteX through a CFU and through a bus
port (+DMA), the paper reports per-layer and whole-model cycles on real model layers, a measured
crossover rule, the Amdahl cap from CPU-side work, and (still to do) board energy. Do **not** call the
two ports "one physical array": they are two instances of the same RTL library.

## Where the numbers come from
| Paper item | Source | Level |
|---|---|---|
| Tables I, II, crossover rule, hybrid results | `litex/RESULTS_v2.md` Tables 1-3, section 3; raw: `litex/sim/coupling_results.csv` | Verilator cycle-accurate |
| Table III, Amdahl cap, INT4 policy miss, hybrid dispatch cost | `litex/RESULTS_v2.md` Tables 6-7, "What the whole-model runs show" | Verilator cycle-accurate |
| Own-core Quartus numbers | `docs/QUARTUS_RESULTS.md` | Quartus fitter (measured in the tool) |
| Legacy NPU 0.73x (4,368 vs 3,174 cycles) | `README.md`, `build/regress/tb_soc_top_pipeline.log` | RTL simulation |
| LiteX resource estimates | `litex/RESULTS_v2.md` section 5 | yosys estimate |
| Figures | `litex/coupling_crossover.png`, `litex/cwru_models.png` (copied to `figs/`) | |

## Experiments that remain (in order)
1. **Quartus fit of the LiteX SoC** on the DE2-115:
   `cd litex && python3 boards/de2_115_nrv.py`. Compile `gateware/` in Quartus 24.1 and add LEs,
   M9K, multipliers and Fmax as a new row in `docs/QUARTUS_RESULTS.md`. If 50 MHz fails, regenerate with
   `--sys-clk-freq 40e6`. Optionally, fit for an Arty A7 with `boards/arty_nrv.py` in Vivado.
2. **Board run of the benchmark.** Flash the LiteX bitstream, then run `coupling_bench`, which prints
   the same `RES,` lines as the simulation. Compare the board cycles with the simulated ones; the main
   difference will be SDRAM.
3. **Energy above idle** with the INA226 kit (`docs/ENERGY_METHOD.md`, level 2). Run each backend in a loop.
   For the loose backends, let the CPU sleep in WFI on the VMM interrupt.
4. **Apply the INT4 policy fix** in `nrv_backend_matvec_bp` (re-used AND fits WMEM -> loose), then rerun
   `python3 run_cwru.py`.
5. **Investigate the hybrid dispatch cost** with the VexRiscv I$ miss counter.
6. **Native BP job** (`CTRL.BP`, ACCRAM reuse) and CFU `MAC4_BPHI` in the `_bp` backends; repeat Table 4
   of `litex/RESULTS_v2.md`.
7. **MLPerf Tiny reference models** (KWS DS-CNN, AD autoencoder, IC ResNet-8) through `nrvc` and all
   backends. Report memory traffic next to MACs, following the memory-wall benchmark methodology.
8. **Optional:** a CV-X-IF variant on X-HEEP, only if reviewers ask "is this a VexRiscv quirk?".

Reproduce the current tables: `cd litex/sim && python3 run_coupling.py && python3 make_coupling_report.py coupling_results.csv && python3 run_cwru.py && python3 make_results_v2.py`.
