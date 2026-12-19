# NeuralRV ASIC: Tiny Tapeout slice of the adaptive NPU (SKY130, open-source RTL-to-GDS)

This folder hardens a small, testable slice of the NeuralRV NPU v2
(`rtl/npu_v2`) with the open-source LibreLane / OpenROAD flow on SkyWater
SKY130. It contains:

| path | content |
|---|---|
| `src/tt_um_neuralrv_vmm.v` | Tiny Tapeout top: byte-serial command interface around `nrv_vmm_core` (N=4), requantizer and `nrv_confidence`, plus an on-chip `BENCH` activation generator for silicon energy measurements |
| `src/nrv_vmm_core.v`, `nrv_vmm_row.v`, `nrv_requant.v`, `nrv_confidence.v` | **unchanged** copies of `rtl/npu_v2` at commit `7dc53a9e` (`src/SNAPSHOT*.txt` has the SHA-1 of every file) |
| `src/nrv_icg.v` | same ports as `rtl/npu_v2/nrv_icg.v`; maps to `sky130_fd_sc_hd__sdlclkp_1` (`NRV_ICG_SKY130`) or `gf180mcu_fd_sc_mcu7t5v0__icgtp_1` (`NRV_ICG_GF180`); behavioural otherwise |
| `src/nrv_requant_mc.v` | **new**: bit-exact, area-reduced multi-cycle requantizer (one 32×9 multiplier, 8 cycles/value) used by the TT top. `-DNRV_REQUANT_FULL` switches back to the pipelined `nrv_requant` |
| `src/config.json`, `flow/*.json` | LibreLane 3 configuration and per-variant overrides |
| `test/test.py`, `test/nrv_golden.py`, `test/tb.v`, `test/Makefile` | cocotb test (TT template layout), bit-exact golden model, RTL and gate-level |
| `test/tb_requant_mc.v` | equivalence simulation: `nrv_requant_mc` vs `nrv_requant` |
| `test/tb_power.v` | switching-activity bench (BENCH bursts, idle, MCU-driven job) for power analysis |
| `scripts/` | `env.sh`, `run_flow.py` (runs a variant outside the repo), `power.py` (gate-level sim + OpenROAD power), `block_slack.tcl`, `collect.py`, `render_gds.py` |
| `info.yaml`, `docs/info.md` | Tiny Tapeout project description (yaml_version 6) |
| `results/<variant>/` | small reports only: `summary.json`, `metrics.json`, STA summary, per-corner power/slack reports, worst paths, synthesis statistics, `power_vcd.json`, `layout.png` |

> **All numbers below are estimates from open-source tools.**
> * **Area and timing** are post-layout: placed, CTS, routed, RC-extracted
>   (OpenROAD RCX), and multi-corner STA.
> * **Power** comes from post-layout STA (OpenSTA `report_power`, tt_025C_1v80,
>   post-route SPEF), using switching activity from a **unit-delay functional
>   gate-level simulation** of the final netlist. Glitch power is therefore
>   *not* captured.
> * The PDK is the open SKY130A, open_pdks 1.0.471 (see "Tool versions").
>
> None of this is silicon-measured. The `BENCH` command exists so that the TT
> chip can measure these quantities for real.

---

## 1. What was run

| step | adaptive 50 MHz | baseline 50 MHz | adaptive 100 MHz | GF180 adaptive 50 MHz |
|---|---|---|---|---|
| RTL lint (verilator `-Wall`, 3 configs) | clean | clean | | |
| cocotb RTL test vs golden model | PASS (300 jobs + BENCH) | PASS (200 jobs) | | |
| synthesis (Yosys 0.72 via LibreLane) | ✓ | ✓ | ✓ | ✓ |
| floorplan / PDN / placement / CTS / resizer | ✓ | ✓ | ✓ | ✓ (stopped after global-route STA) |
| global + detailed routing (0 DRC) | ✓ | ✓ | global ✓, detailed: see §4 | – |
| antenna repair | 1 residual net (ratio 1.05) | 0 | | |
| RCX + multi-corner STA (9 corners) | ✓ | ✓ | | |
| Magic stream-out + Magic DRC | **0 errors** | **0 errors** | | |
| Netgen LVS | **0 errors** | **0 errors** | | |
| gate-level cocotb test of the final netlist (`pnl.v`) | PASS | PASS | | |
| VCD-based power (12 / 5 workloads) | ✓ | ✓ | | |

LibreLane flow: `Classic`. KLayout DRC and XOR were disabled to save time;
Magic DRC is the sign-off DRC. The die is a fixed 1378.16 × 225.76 µm, which is
the approximate Tiny Tapeout 8x2 tile; see §5.

## 2. Area (SKY130 `sky130_fd_sc_hd`, Tiny Tapeout 8x2 die)

| | **adaptive** (ADAPTIVE=1, COUNTERS=1, ICG) | **baseline** (INT8-only, ADAPTIVE=0, COUNTERS=0) | overhead |
|---|---|---|---|
| synthesis cell area (flattened, LibreLane) | 200 670 µm² | 165 020 µm² | **+21.6 %** |
| flip-flops (synthesis) | 1 667 + 4 ICG | 1 250 | +417 FF |
| post-layout std-cell area (incl. buffers, CTS, taps, diodes) | 236 644 µm² | 195 809 µm² | **+20.9 %** |
| post-layout std-cell count | 25 978 | 22 098 | +17.6 % |
| core area / die area | 278 892 / 311 133 µm² | same | |
| **utilization** | **84.9 %** | 70.2 % | |
| routed wirelength | 837 mm | 571 mm | +46.6 % |

**Hierarchical breakdown.** These numbers are from a Yosys run on the same cell
set with hierarchy kept (`results/*/synth_hierarchical_yosys.rpt`), so they are
slightly different from the flattened run.

| block | adaptive | baseline |
|---|---|---|
| `nrv_vmm_core` N=4 | **118 006 µm²** (4 rows × 26 299 + 12 810 control/counters) | **91 577 µm²** |
| → core overhead of adaptivity | **+28.9 %** | – |
| `nrv_requant_mc` | 33 991 µm² | 34 227 µm² |
| `nrv_confidence` | 20 560 µm² | 20 306 µm² |
| TT wrapper (command FSM, parameter regs, read mux, BENCH PRNG) | 26 497 µm² | 25 625 µm² |
| total | 199 128 µm² | 171 733 µm² |

Why `nrv_requant_mc`? With the original fully pipelined `nrv_requant`, a
32×32 multiplier of about 53 k µm² on this cell set, the adaptive slice
synthesised to about 245 k µm². That does not fit an 8x2 tile at a routable
density. Post-processing in the TT slice is limited by the byte-serial I/O,
not by the requantizer, so a 4-step Horner multiplier is enough. It is
bit-exact: 300 000 random and corner vectors show 0 mismatches against
`nrv_requant`, and a mutation, the top M0 byte made unsigned, was caught.

## 3. Timing

The SDC is LibreLane's generic one:
* clock uncertainty 0.25 ns;
* I/O delay 20 % of the period;
* propagated clock after CTS.

Fmax is estimated as `1 / (T − WS)` from the worst setup slack (WS) at 20 ns.

| corner (post-route, SPEF) | adaptive WS @20 ns | adaptive Fmax | baseline WS @20 ns | baseline Fmax |
|---|---|---|---|---|
| tt 25 °C 1.80 V (nom RC) | +3.45 ns | **≈ 60 MHz** (max-RC 59.9) | +3.72 ns | **≈ 61 MHz** |
| ss 100 °C 1.60 V (nom RC) | −11.96 ns | ≈ 31 MHz | −10.79 ns | ≈ 32 MHz |
| ff −40 °C 1.95 V (nom RC) | +9.45 ns | ≈ 95 MHz | +9.67 ns | ≈ 97 MHz |

**Worst slack per RTL block.** Computed by `scripts/block_slack.tcl`, with
flops grouped by their RTL name, at 20 ns:

| block | adaptive tt / ss | baseline tt / ss |
|---|---|---|
| core (`nrv_vmm_core`) | +3.77 / −11.96 ns | +6.11 / −6.31 ns |
| requant (`nrv_requant_mc`, multiply step) | +3.45 / −11.23 ns | +3.72 / −10.79 ns |
| wrapper | +5.25 / −8.44 ns | +5.41 / −8.04 ns |
| confidence | +13.13 / +6.52 ns | +13.50 / +7.42 ns |

* At the typical corner the slice runs at about **60 MHz**, close to TT's
  documented maximum of about 66 MHz (I/O-pad limit).
* At the slow corner it runs at about **31 MHz**. For a TT chip clocked from
  the RP2040, **use 25–50 MHz**.
* The adaptive core's critical path is about 2.3 ns longer than the
  baseline's at tt. The cause is the bit-split recombination
  `(Σ P_hi << 4) + Σ P_lo` feeding the 32-bit accumulator.

**Hold.** Register-to-register hold is met at every corner, with ≥ 0.02 ns at
ff and ≥ 0.84 ns at ss. Two endpoints are flagged at the ss corners: the
removal check from the `rst_n` *input port* into the 2-FF reset synchronizer.
These are false paths, caused by the generic SDC applying a 4 ns input delay
to `rst_n`; add `set_false_path -from [get_ports rst_n]` in a project SDC.

**Max-slew / max-cap.** At nom-tt there are 431 max-slew and 48 max-cap
warnings (adaptive) and 99 / 13 (baseline). They are mostly at the high-fanout
`clk` input port and on long nets; they rise at ss because of the 85 %
utilization. Both are listed as remaining work in §7.

## 4. 100 MHz attempt

`flow/sky130_adaptive_100.json` sets a 10 ns clock and one antenna pass.
Timing-driven synthesis and the resizer **cannot close 10 ns**:
* after CTS and global-route repair, the tt WNS is **−6.11 ns**. The critical
  path arrives at 17.3 ns, so **Fmax ≈ 62 MHz**. That is the same as the 20 ns
  run (path ≈ 16.3 ns), so the tighter target bought nothing;
* area and utilization are unchanged: 236 433 µm², 84.8 %;
* the critical paths are architectural: the 32×9 multiply + 64-bit add of
  `nrv_requant_mc`, and the core's tree + bit-split recombination + 32-bit
  accumulate.

The data is in `results/sky130_adaptive_100/summary_postgrt.json` and the
worst path. Detailed routing at 85 % utilization got down to 0 to 1 violations, but was
still in its antenna re-route "stubborn tile" iterations after about 2.5 h.
The run was stopped there, so post-route sign-off (RCX, multi-corner STA,
DRC, LVS) of the 100 MHz variant was **not** completed. The Fmax conclusion
comes from the post-CTS / global-route STA above.

Reaching 100 MHz on SKY130 needs:
* one more pipeline stage in `nrv_vmm_row`, registering `slo` and `shi` before
  the recombination and accumulate;
* splitting the requant multiply step;
* the slow corner still needs about 3× slack.


## 5. Power and energy per MAC (post-layout, VCD-based)

**Method** (`scripts/power.py`):

1. Run `test/tb_power.v` on the **final post-layout netlist** with Icarus,
   using the sky130_fd_sc_hd functional models with unit delay.
2. The `BENCH` command streams 2 000 back-to-back activation chunks from the
   on-chip PRNG, with weights stationary. That is a full-throughput array: 16
   lane-ops per cycle at 50 MHz. The VCD covers only that window, 2 005 cycles.
3. OpenROAD reads the final ODB, `tt_025C_1v80` liberty, the nominal
   post-route SPEF and the VCD, then runs `report_power`. All 63 k pins were
   annotated from the VCD, with 0 unannotated.
4. MAC counts come from the golden model, which uses the same PRNG. The
   activity counters are checked bit-exactly by `test.py`.

**pJ/MAC (chip)** is the whole tile's energy divided by dense MACs. One W4A8
MAC (4-bit weight × 8-bit activation) counts as 1 MAC. **pJ/MAC above idle**
subtracts the idle power: clock running, no activity.

| workload @50 MHz, tt, 1.8 V | baseline P [mW] | baseline pJ/MAC (chip / above idle) | adaptive P [mW] | adaptive pJ/MAC (chip / above idle) |
|---|---|---|---|---|
| idle (clock running) | 4.49 | – | **4.07** | – |
| W8A8, 0 % activation sparsity | 10.80 | **13.54** / 7.92 | 13.44 (zero-skip on) | 16.85 / 11.75 |
| W8A8, 50 % | 9.42 | **11.80** / 6.18 | 11.86 (zero-skip on) | 14.86 / 9.77 |
| W8A8, 80 % | 7.31 | **9.17** / 3.54 | 9.79 (zero-skip on) | 12.27 / 7.18 |
| **W4A8**, 0 % | – | – | 14.29 | **8.96** / 6.41 |
| **W4A8**, 50 % | – | – | 12.57 | **7.87** / 5.33 |
| **W4A8**, 80 % | – | – | 10.10 | **6.33** / 3.78 |
| W8A8 dense, zero-skip **off** (adaptive) | | | 13.57 | 17.01 / 11.92 |
| W8A8 50 % / 80 %, zero-skip **off** (adaptive) | | | 12.56 / 10.03 | 15.75 / 12.57 |
| W8A8 half width (`row_en`=0x3), 0 % | | | 9.40 | 23.56 / 13.37 |
| MCU-driven byte-serial job, K=64, 4 rows, + POST (2 086 cycles, 256 MACs) | 4.67 | 760 / 29 | 4.36 | 711 / 48 |

**Power split** for adaptive W8A8 dense: sequential 4.06 mW, combinational
6.28 mW, clock 3.24 mW. The baseline's is 2.83 / 6.01 / 1.96 mW. Leakage at
tt is about 0.1–0.3 µW, which is negligible.

**Vectorless power** (OpenSTA default activity) for comparison:
* adaptive 8.08 mW, baseline 11.09 mW;
* LibreLane sign-off metric `power__total`: 9.65 mW and 13.09 mW.

Vectorless analysis ranks the two designs in the **wrong order**: it says the
adaptive design is 27 % lower, while VCD-based analysis says it is 26 % higher
when dense. Vectorless numbers must not be used for these claims.

### What these numbers say (honest reading)

1. **W4A8 is the real energy win.** It costs 8.96 pJ/MAC against 13.54 for
   the INT8-only baseline, **0.66×**, and gives 2 output channels per pass.
   At 80 % sparsity it is 6.33 pJ/MAC, 0.69× of the baseline at the same
   sparsity.
2. **In W8A8 the adaptive core costs energy.** It is +24 % pJ/MAC at 0 %
   sparsity and +34 % at 80 %, because of:
   * 417 more flip-flops: the isolation registers, the second accumulator
     bank and the counters;
   * +65 % clock power;
   * a longer routed design at 85 % utilization.
3. **Zero-skip with operand isolation gains only 1–6 %** over the same core
   with zero-skip off, and the baseline already benefits from zeros on its
   own. With `x_zp = 0`, zero activations make the partial products 0 and
   toggling drops in both designs. Isolation additionally removes
   non-zero → 0 → non-zero toggles and multiplier **glitches**. A unit-delay
   simulation cannot see glitches, so the real isolation benefit is probably
   larger. It must be measured with an SDF-annotated simulation (commercial
   simulator) or **on silicon with `BENCH`**.
4. **Row clock gating works for idle.** Idle power is −9.4 % despite +33 %
   more flops. But "half width" is *worse* per MAC, because the ungated
   wrapper, requant, confidence and counters and the clock tree (≈ 4 mW) are
   fixed costs.
5. **The system level is I/O-bound.** With the MCU bit-banging bytes, the
   array is busy for < 2 % of cycles, and the idle clock dominates: about
   700 pJ/MAC at chip level.

**Concrete design changes this suggests, before any tapeout:**
* add a top-level ICG for the requant + confidence + parameter registers, and
  for the core when no `x_valid`/`w_we` is pending;
* gate the counters;
* use non-reset flops (`dfxtp`) for datapath registers: smaller, and less
  clock-pin capacitance;
* add a weight/activation FIFO or SPI burst mode so the array is not starved;
* make zero-skip claims only with glitch-aware or silicon data.

## 6. GF180MCU

Setup:
* PDK: gf180mcuC from open_pdks 1.0.471, cells `gf180mcu_fd_sc_mcu7t5v0`, ICG
  `icgtp_1`;
* clock period 20 ns, relative floorplan at 45 % core utilization (not a TT
  tile);
* the flow ran through synthesis, floorplan, placement, CTS and the
  global-route resizer, then stopped before detailed routing to free CPU.

The STA corner is this PDK build's nominal `tt_025C_5v00`.

| | GF180 (mid-PnR) | SKY130 (post-route) |
|---|---|---|
| synthesis cell area | 463 071 µm² | 200 670 µm² |
| placed std-cell area / count | 577 540 µm² / 29 478 | 236 644 µm² / 25 978 |
| die (at 56 % utilization) | 1.075 mm² | 0.311 mm² (TT 8x2, 85 %) |
| tt WNS @ 20 ns → Fmax | −7.13 ns → **≈ 37 MHz** (5.0 V) | +3.45 ns → ≈ 60 MHz (1.8 V) |
| vectorless power | 146 mW (5.0 V) | 9.6 mW (1.8 V) |

**Why GF180 is not the first choice for this design.** It needs about 3.5×
the die area and is about 1.6× slower. Energy is roughly 15× at 5 V, and
CV² would bring that down at 3.3 V. Tiny Tapeout GF runs (TTGF, wafer.space)
use **gf180mcuD**; the operating voltage and tile geometry must be checked in
the current TTGF docs, because we could not reach them. The full slice would
need many TTGF tiles. If a GF180 run is wanted (TTGF27a, ~April 2027), use
N=2 and drop BENCH/COUNTERS. The data is in
`results/gf180_adaptive_50/summary_postgrt.json`.

## 7. Tiny Tapeout fit and what remains before submission

**Tile count.** **8x2 = 16 tiles**, about 1378 × 226 µm on SKY130, the
largest common TT digital tile. The TT docs give 1x2 ≈ 160 × 225 µm and
2x2 ≈ 334 × 225 µm; 8x2 was extrapolated from the same pitch. The adaptive
slice uses 84.9 % of it, the baseline 70.2 %. Smaller tiles do not fit:
4x2 ≈ 140 k µm² of core is less than the 200 k µm² of cells.

**Shuttles.** From tinytapeout.com/runs, checked 2026-12-19. **Re-check
these**; future dates are estimates on that page.

| run | PDK | submission deadline | est. chips |
|---|---|---|---|
| TTIHP27a | IHP SG13G2 (different PDK, needs re-hardening) | 2027-03-08 | 2027-08 |
| TTGF27a | GF180 (wafer.space) | ~April 2027 | ~Oct 2027 |
| **TTSKY27a** | **SKY130** | **~May 2027** | **~Nov 2027** |
| TTSKY27b | SKY130 | ~Sep 2027 | ~Apr 2028 |
| TTSKY27c | SKY130 | ~Dec 2027 | ~Jun 2028 |

For the April 2028 goal, **TTSKY27a is the target**. TTSKY27b is the last
SKY130 run whose chips are expected by about April 2028.

**Remaining work before submitting:**

1. **Repository.** Create a GitHub repo from the TT SKY130 Verilog template.
   Copy `src/*.v`, `test/`, `docs/info.md` and `info.yaml`. Use the
   *template's* `src/config.json` (TT pin DEF template, PDN, `met4` limit)
   and add `VERILOG_DEFINES ["NRV_ASIC","NRV_ICG_SKY130"]`. Check that the
   template's cocotb version matches `test/requirements.txt` (cocotb 2.1.0:
   `Clock(..., unit="ns")`).
2. **GDS action.** Run the TT **GDS GitHub action**. It hardens with TT's
   pinned LibreLane, PDK and pin template; this run used a generic die and
   IO placement. Then run the precheck and the gate-level test action. At
   85 % utilization, detailed routing plus 3 antenna re-route passes took
   about 2.5 h on 2 shared cores. If the action times out:
   * lower `PL_TARGET_DENSITY_PCT`;
   * or drop the BENCH PRNG and the ID/INFO/CFG readback (about 5 k µm²);
   * or go to `COUNTERS=0` (about 7 k µm²).
3. **Clean-ups:**
   * add a project SDC (`set_false_path -from rst_n`, real `ui_in`/`uio_in`
     input delays from the TT docs, which the TT flow supplies);
   * fix the one antenna net;
   * review max-slew/max-cap.
4. **Docs.** Complete `docs/info.md` with the RP2040 MicroPython driver
   snippet and the BENCH measurement procedure.
5. **Purchase.** Buy 16 tiles for the chosen shuttle; check the current
   per-tile price.

## 8. India Chips-to-Startup (C2S) / SCL 180 nm route

* SCL Mohali's 180 nm CMOS MPW through MeitY's C2S programme is accessed via
  a **participating institution, and is faculty-led**.
* It uses the **SCL PDK under NDA** with **commercial EDA tools** provided
  under the programme, e.g. Cadence/Synopsys flows. The open-source flow here
  cannot sign off for SCL, because there is no open SCL PDK.
* What carries over:
  * the RTL (plain Verilog-2005);
  * the testbenches (cocotb + Icarus/Verilator, or reuse the golden vectors);
  * the methodology: gate-level VCD → power analysis, per-block slack.
* What changes:
  * `nrv_icg` must map to the SCL library's clock-gating cell;
  * memories must come from SCL's SRAM compiler;
  * timing and power must be re-signed-off with the commercial flow.
* Confirm current C2S call dates, MPW slots and eligibility with your faculty
  coordinator.

## 9. Tool versions (this run)

| tool | version / source |
|---|---|
| LibreLane | **3.0.19** (PyPI), Classic flow |
| OpenROAD | `e1af4a192d` from PyPI `lln-openroad` 26.4.post5 (binary + Python bindings) |
| OpenSTA | 3.1.0 `e983e15b2c` (inside OpenROAD) |
| Yosys | **0.72** (conda-forge binary) + **pyosys 0.72** (PyPI) for LibreLane's Python synthesis scripts; slang-verilog 12.0 present but not used |
| Magic | 8.3.678 (conda-forge) |
| Netgen | 1.5.337 (conda-forge `netgen-lvs`) |
| KLayout | 0.30.14 (conda-forge), used for stream-out and the PNG render |
| PDK | **sky130A, open_pdks 1.0.471** (`open_pdks.sky130a-1.0.471_0_g97d0844`, litex-hub conda build of 2024-02-23); **gf180mcuC** 1.0.471 (same source) |
| Icarus Verilog | 12.0 · Verilator 5.020 · cocotb 2.1.0 · Python 3.14.11 (conda-forge, LibreLane needs `tkinter`) |

**Deviations from a stock LibreLane install, caused by the sandbox network.**
GitHub, the Nix caches and the ciel PDK index were unreachable here.
* **PDK.** LibreLane 3.0.19 pins sky130 open_pdks commit `8afc8346…`, which
  ciel could not download. The 2024 open_pdks 1.0.471 build was used via
  `--manual-pdk` (LibreLane falls back to its `libs.tech/openlane` configs).
* **Tool shims.** Two small shims in the tool directory, not in the repo:
  * `yosys -y script.py` runs the script with pyosys, because the conda yosys
    has no embedded Python;
  * `openroad -python script.py` runs the script with the `openroad` Python
    modules of the lln-openroad wheel, because its binary has no embedded
    Python.

On a normal machine, use the official install (below) and expect small
differences in the numbers.

## 10. Reproduce on Linux / WSL2

**Recommended: official LibreLane, with Docker or Nix.**

```bash
python3 -m pip install --user librelane==3.0.19        # or: nix run github:librelane/librelane/3.0.19
cd asic
# RTL tests
pip install cocotb==2.1.0 && make -C test && make -C test NRV_BASELINE=1
iverilog -g2012 -o /tmp/trq test/tb_requant_mc.v src/nrv_requant.v src/nrv_requant_mc.v && vvp /tmp/trq +n=300000
# Flow: Docker pulls the pinned tools; ciel downloads the pinned sky130 PDK.
# Build a merged config with absolute paths outside the repo (scripts/run_flow.py),
# or run directly on src/config.json:
librelane --dockerized --pdk sky130A src/config.json                       # adaptive, 50 MHz
# variants: run_flow.py merges flow/<variant>.json onto src/config.json
#   (sky130_baseline_50, sky130_adaptive_100, gf180_adaptive_50)
```

**Exactly what was used here (no Docker/Nix):**

```bash
T=$HOME/nrv-tools; mkdir -p $T && cd $T
# 1) EDA binaries from conda-forge (micromamba)
micromamba create -y -p $T/eda -c conda-forge yosys=0.72 magic netgen-lvs klayout tcllib
# 2) Python env on that interpreter (has tkinter)
$T/eda/bin/python3 -m venv $T/venv && . $T/venv/bin/activate
pip install librelane==3.0.19 lln-openroad==26.4.post5 pyosys==0.72 cocotb==2.1.0 numpy
# 3) PDK: ciel (normal network) ...
ciel enable --pdk-family sky130 --pdk-root $T/pdk 8afc8346a57fe1ab7934ba5a6056ea8b43078e71
#    ... or the litex-hub conda package used here (open_pdks.sky130a 1.0.471), linked as $T/pdk/sky130A
# 4) shims $T/shim/{yosys,openroad} (only needed if yosys/openroad lack embedded Python)
export ASIC_TOOLS=$T PDK_ROOT=$T/pdk
cd <repo>/asic && . scripts/env.sh
python scripts/run_flow.py sky130_adaptive_50            # 1.5-3 h on 2 cores (detailed routing + antenna passes dominate)
python scripts/run_flow.py sky130_baseline_50
python scripts/collect.py $ASIC_TOOLS/runs/sky130_adaptive_50/runs/run sky130_adaptive_50
python scripts/power.py  $ASIC_TOOLS/runs/sky130_adaptive_50/runs/run adaptive results/sky130_adaptive_50/power_vcd.json
python scripts/power.py  $ASIC_TOOLS/runs/sky130_baseline_50/runs/run baseline results/sky130_baseline_50/power_vcd.json
make -C test GATES=yes GL_NETLIST=$ASIC_TOOLS/runs/sky130_adaptive_50/runs/run/final/pnl/tt_um_neuralrv_vmm.pnl.v
ODB=... LIB=... SPEF=... SDC=... openroad -exit scripts/block_slack.tcl
klayout -zz -rd gds=<final gds> -rd lyp=$PDK_ROOT/sky130A/libs.tech/klayout/tech/sky130A.lyp \
        -rd only=67/20,68/20,69/20,70/20,71/20 -rd png=layout.png -r scripts/render_gds.py
```

Run directories, GDS (≈ 37 MB) and VCDs stay outside the repo. Only the
small reports in `results/` are kept.

## 11. RTL issue found while doing this

**Fixed in rtl/ on 19 Dec 2026 (clocked hold-at-zero block).** Original note: `rtl/npu_v2/nrv_vmm_core.v`, `COUNTERS=0` branch: the counters are driven by
an `always @*` block that reads **no signals**. Icarus never executes it, so
the counter outputs stay **X** in simulation; synthesis ties them to 0
correctly. The TT wrapper masks them (`COUNTERS != 0 ? cnt : 0`). The clean
fix in `rtl/` is to drive constant zeros with continuous assignments: declare
the five counter outputs as `wire` with a register only in the `COUNTERS=1`
branch, or use a clocked/reset block that holds them at 0.
