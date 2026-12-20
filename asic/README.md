# NeuralRV ASIC: Tiny Tapeout slice of the adaptive NPU v2.1 (SKY130, open-source RTL-to-GDS)

This folder hardens a small, testable slice of the NeuralRV NPU (`rtl/npu_v2`, now **v2.1**)
with LibreLane / OpenROAD on SkyWater SKY130. It also holds a **Tiny Tapeout submission
package** (`tt_submission/`).

> **What kind of evidence each number is** (read before quoting anything):
> * **RTL and gate-level function**: cocotb, bit-exact against a Python golden model.
>   Gate-level runs on the hardened netlist.
> * **Area / timing / power of v2.1**: see the status line in §3. Every v2.1 number is
>   labelled with the stage it comes from.
> * **Power** comes from OpenSTA `report_power` with VCD activity from a **unit-delay**
>   gate-level simulation, so glitch power is not included.
> * Nothing here is silicon-measured. The `BENCH` command exists so that the TT chip can
>   measure these numbers for real.

| path | content |
|---|---|
| `tt_submission/` | **TT submission package**, laid out like the official `ttsky-verilog-template` (template commit `9b7c4c54`, GDS action `ttsky27a`): `info.yaml`, `src/` (Verilog, `config.json`, `nrv_tt.sdc`), `test/` (cocotb `Makefile`, `tb.v`, `test.py`, golden model), `docs/info.md`, `.github/workflows/` |
| `src/` | development copy of the RTL (identical to `tt_submission/src/*.v`). `nrv_vmm_core.v`, `nrv_vmm_row.v`, `nrv_requant.v` and `nrv_confidence.v` are **unchanged copies of `rtl/npu_v2` v2.1** at commit `0979aa92` (`src/SNAPSHOT*.txt` has their SHA-1s). `nrv_icg.v` maps to the library ICG. `nrv_requant_mc.v` and `tt_um_neuralrv_vmm.v` are TT-only. `config.json` and `flow/*.json` are the **v2.0** flow configs, kept for the history section |
| `test/` | development tests: `test.py` / `nrv_golden.py` (identical to the submission's), `tb_power.v` (switching-activity bench incl. BP passes), `tb_requant_mc.v` (equivalence) |
| `scripts/` | `run_tt.py` (hardens `tt_submission` exactly like the TT tools merge their config), `power.py` (gate-level VCD → OpenSTA power), `energy_table.py` (pJ/MAC + break-even), `sta_corners.tcl` (multi-corner STA at any period), `block_slack.tcl`, `collect.py`, `render_gds.py`, `env.sh`; `run_flow.py` is the v2.0 runner |
| `results/tt_v21_50/` | v2.1 reports (small files only) |
| `results/sky130_*`, `results/gf180_*` | v2.0 reports (history, §H) |

---

## 0. What changed v2.0 → v2.1

| | v2.0 TT slice (Dec 19) | **v2.1 TT slice** |
|---|---|---|
| core RTL | `rtl/npu_v2` @ `7dc53a9e` | `rtl/npu_v2` v2.1 @ `0979aa92`: bit-plane ×16 mode, `PIPE_RECOMB`, `DP_RESET`, ICG on the control bank / requant / confidence |
| core parameters | ADAPTIVE=1, COUNTERS=1, PIPE=–, all-reset | ADAPTIVE=1, **PIPE_RECOMB=1, DP_RESET=0, core COUNTERS=0** |
| counters | 5 × 32-bit core counters | **minimal**: 32-bit lane-ops, 32-bit lane-ops of BP lo passes, 4 × 8-bit BP decision counters (all in the wrapper) |
| new commands | – | `0C` BPCFG (BP_FULL, AUTO_ESC, SKIP_EN, LVL_SRC), `0D` ENERGY_LEVEL, `0E` SKIP_LEVEL, `0F` BP_START; the POST of a BP hi pass gives the hardware decision **EXIT / ESCALATE / ACCEPT_CHEAP / SKIP**; ESCALATE enters the lo pass **without clearing the accumulators** |
| energy level | – | 16-bit register (firmware, e.g. INA226) **or** `uio[3:2]` comparator pins (2-FF synchronised), selected by `BPCFG.LVL_SRC` |
| read map | | `0x29` DECISION `{valid, phase, code}`, `0x2A` BPCFG, `0x2B` ELVL pins, `0x40/0x44/0x48` counters, `0x4C/0x50` levels, INFO = `{0x21, FEATURES, N, 2N}` |
| BENCH | W8A8 / W4A8 | unchanged; also runs **inside BP hi and lo passes**, for silicon energy of the cheap and the escalation pass |
| `nrv_requant_mc` | 8-cycle, all-reset | 14 cycles (v2.1b): **product registered before the Horner add, every 64-bit add split into two 32-bit halves, M0 byte select registered**, reset-less datapath, ICG while idle |
| SDC | LibreLane generic (rst_n false path missing) | `nrv_tt.sdc`: base SDC + **false paths for `rst_n`, `ui_in`, `uio_in`, `ena`** |
| flow config | generic die and IO | **TT template `config.json`** + TT user config (8x2 DIE_AREA, `tt_block_8x2_pg.def`, VPWR/VGND, met4), project additions in the editable section |
| antenna | 1 residual net | port diodes (`DIODE_ON_PORTS=in`), GRT/DRT repair margin 15 %, 5 GRT iterations |
| slew / cap | default repair margins | `DESIGN_REPAIR_MAX_SLEW/CAP_PCT` 30, `GRT_…` 20 |

## 1. What ran

| step | result |
|---|---|
| verilator `-Wall` lint of the TT top: adaptive, `NRV_BASELINE`, `NRV_REQUANT_FULL` | clean |
| `tb_requant_mc` vs `nrv_requant` (pipelined multiply), ± `NRV_ASIC` | 100 000 + 100 000 vectors, **0 mismatches** |
| cocotb RTL (submission test, default size: 40 legacy jobs, 40 BP jobs, BENCH, BP BENCH) | **PASS** |
| cocotb RTL, 3 seeds × (200 legacy + 400 BP jobs) | **PASS**: 1 200 BP jobs (420 EXIT, 345 ESCALATE, 232 ACCEPT, 203 SKIP), **1 632 escalated outputs == independent W8A8 reference**, 165 layers re-run as W8A8 jobs on the chip with identical ACC |
| cocotb RTL baseline (`NRV_BASELINE`) and `NRV_REQUANT_FULL` | PASS |
| mutation checks (each must fail): lo pass clears the kept sums; `level > MIN_LEVEL`; no ×16 in the hi pass; ELVL pins ignored | **all caught** (470 / 133 / 854 / 88 failing compares) |
| LibreLane 3.0.19 on `tt_submission`, 50 MHz: synthesis → floorplan (TT DEF template) → placement → CTS → resizer → global routing → GRT antenna repair | ✓ |
| gate-level cocotb (`GATES=yes`, same `make` as the TT GL action) on the placed/CTS/resized netlist | **PASS** (40 + 40 jobs, and 20 + 30 jobs without dump) |
| multi-corner STA (tt / ss / ff) at 20 ns and 25 ns, placement-estimated RC | ✓ (§3) |
| gate-level VCD power, 17 workloads incl. BP cheap / escalation passes | ✓, **placement-estimated RC** (§5) |
| detailed routing | **pass 1 complete: 0 DRC violations** after 17 iterations (83 min, 2 cores), wirelength 1.06 m (v2.0: 0.84 m) |
| post-route antenna check + DRT antenna repair | 127 violating nets found, 229 diodes inserted, **re-route pass 2 stopped at iteration 1** at the time budget |
| RCX, sign-off STA (9 corners), Magic DRC, Netgen LVS, final GDS | **not reached** (the run was stopped) |

**Flow incidents.**
1. `RUN_HEURISTIC_DIODE_INSERTION=true` failed its detailed placement at about 82 %
   utilization (DPL-0033, 19 overlaps). It is off in the submission config. Antenna
   repair now relies on the port diodes plus GRT/DRT repair with a 15 % margin. GRT
   repair took the design from 316 to 2 violating nets (61 jumpers plus diodes; 815 diode
   cells in total including the input-port diodes).
2. In this sandbox, `Odb.ApplyDEFTemplate` crashed with
   `KeyError: 'design__die__bbox'`. The Python bindings of the lln-openroad wheel lose
   `utl` metrics after a second database read. The tool venv was patched so that the
   step falls back to the design bbox; the step only uses this value for a warning. The
   official LibreLane (Docker/Nix, used by the TT action) is not affected.
3. The run was resumed from the DiodesOnPorts state (`-F OpenROAD.RepairAntennas -i …`)
   after item 1, so the run directory is split into `run/` (up to global routing) and
   `run2/`.

## 2. Area (SKY130 `sky130_fd_sc_hd`, TT 8x2 = 1378.16 × 225.76 µm)

| | v2.0 adaptive (post-route) | **v2.1** |
|---|---|---|
| synthesis cell area (Yosys 0.72, `AREA 0`) | 200 670 µm² | **202 961 µm²** (+1.1 %) |
| flip-flops (synthesis) | 1 667 (all async-reset) + 4 ICG | **1 840 = 1 207 reset + 633 reset-less** + 7 ICG |
| std-cell area after CTS + timing repair (incl. taps, buffers) | – | 247 934 µm² (+30 k µm² timing-repair buffers, mostly for the ss corner) |
| std-cell area incl. 815 antenna diodes (post-GRT) | 236 644 µm² (post-route) | ≈ 250 k µm² |
| core area | 278 892 µm² (generic floorplan) | **302 420 µm²** (TT DEF template and margins) |
| utilization | 84.9 % | **82.0 %** (post-resizer) |

What the area goes into:
* The bit-plane mode itself is wires plus a 2:1 mux.
* The +173 flip-flops are the `PIPE_RECOMB` registers (+131), the BP state and levels,
  the ELVL synchronisers, and the requant product register. The 5 × 32-bit core
  counters were removed against that.
* The 633 reset-less flops are the area saving of `DP_RESET=0`.

## 3. Timing

**Status.** All v2.1 timing comes from the **post-global-routing database** (after the
post-CTS resizer and GRT antenna repair). It uses OpenSTA over the tt / ss / ff libraries
with **placement-estimated wire RC** (`scripts/sta_corners.tcl`). It is not post-route
SPEF; the run was stopped before RCX. Routed wires usually cost a few percent, which in
v2.0 was about 1 ns at tt.

The SDC is `tt_submission/src/nrv_tt.sdc`:
* clock uncertainty 0.25 ns, 5 % derate, propagated clock;
* output delay 20 % of the period;
* `rst_n`, `ui_in`, `uio_in` and `ena` are false paths.

Fmax is estimated as `1 / (T − WS)`.

| corner | v2.0 post-route WS @20 ns → Fmax | **v2.1 WS @20 ns** (post-GRT, est. RC) → Fmax | v2.1 WS @25 ns (40 MHz) |
|---|---|---|---|
| tt 25 °C 1.80 V | +3.45 ns → ≈ 60 MHz | **+6.76 ns → ≈ 75 MHz** | +11.76 ns |
| ss 100 °C 1.60 V | −11.96 ns → ≈ 31 MHz | **−5.14 ns → ≈ 40 MHz** | **−0.14 ns** (fails by 0.14 ns) |
| ff −40 °C 1.95 V | +9.45 ns → ≈ 95 MHz | +11.93 ns → ≈ 124 MHz | met |
| hold, all corners | met (r2r) | met: tt +0.29, ss +0.82, ff +0.10 ns | met |
| `rst_n` removal at ss | 2 false violations | gone (false path) | – |

* The 40 MHz fallback was evaluated by **re-timing the same 50 MHz layout at 25 ns**
  (`scripts/sta_corners.tcl`, `PERIOD=25`), not by a second hardening. The slow corner
  misses by 0.14 ns with estimated RC. A 40 MHz *build* would let the resizer target the
  ss path, and the register in the next paragraph closes it with margin.
* The LibreLane mid-PnR tt STA after the post-CTS resizer agrees: +6.74 ns.
* LibreLane's sign-off gate (`TIMING_VIOLATION_CORNERS = *tt*`) only fails on tt
  violations, so the ss miss does not stop the TT flow.

**v2.1b timing closure (20 Dec 2026).** Three RTL changes, each re-hardened to global routing
with the same flow and SDC (`scripts/run_tt.py <tag> --to OpenROAD.GlobalRouting`, then
`scripts/sta_corners.tcl` on the GRT database, placement-estimated RC, 20 ns):

| build | change | ss WS @20 ns | tt WS @20 ns | ss-corner Fmax | worst ss path |
|---|---|---:|---:|---:|---|
| v2.1 | (as below) | −5.13 ns | +6.76 ns | ≈ 40 MHz | `rq_q` → confidence → `budget` |
| + register | `cf_*_r` between requantiser and confidence (wrapper) | −3.90 ns | +7.26 ns | ≈ 42 MHz | 64-bit Horner add in `nrv_requant_mc` |
| + split adds | 64-bit adds as two 32-bit halves (+5 cycles) | −3.00 ns | +7.88 ns | ≈ 43 MHz | in_data → top-2 → margin → budget |
| **+ DEC_PIPE, byte reg** | `nrv_confidence #(.DEC_PIPE(1))`; M0 byte select registered | **−0.52 ns** | **+8.90 ns** | **≈ 49 MHz** | the 32x9 multiplier alone |

Checks after every step: Verilator `-Wall` lint clean; `test/tb_requant_mc.v` 1,000,000 vectors
bit-exact against `nrv_requant`; `DEC_PIPE=1` vs `DEC_PIPE=0` on 40,000 random vectors (same
decisions, margins and budgets, one cycle later); the cocotb test with 200 + 200 jobs per seed;
`rtl/npu_v2` keeps `DEC_PIPE=0`, and its 38-test suite and the RTL regression still pass. The gate-level cocotb test (`make GATES=yes`) passes on the post-CTS netlist of the last build.
Utilisation 83.8 %, 28,356 instances, global-route congestion 6/3 overflow (as before).
The ss corner now misses 50 MHz by 0.5 ns; any clock up to about 48 MHz (the RP2040 sets it)
meets all three corners. Final numbers come from the GDS action's routed sign-off.

**Critical path moved.** The v2.0 critical paths were the core's bit-split recombination
and the `nrv_requant_mc` multiply step. In v2.1 both are pipelined. The worst path is now
`rq_q` (requantizer output register) → `nrv_confidence`, which runs top-1/top-2 compare
→ 33-bit margin subtract → `margin ≥ THRESH` → `BUDGET ≥ MIN_LEVEL` → budget decrement →
`budget` register. That is about 45 cells, 14.1 ns at tt and 26.8 ns at ss.

The fix for the slow corner is **one register between `nrv_requant_mc` and
`nrv_confidence`** in the wrapper. It costs one cycle per value of post-processing, about
41 flops, and no RTL change in `rtl/npu_v2`. With it, ss would be limited by the next
path. **Update (RTL):** the 1-cycle pipeline register (`cf_valid_r` / `cf_data_r` /
`cf_last_r` / `cf_esc_r` in `asic/src/tt_um_neuralrv_vmm.v` and
`asic/tt_submission/src/tt_um_neuralrv_vmm.v`, along with declaration-order cleanups for
strict Verilog compilers) has now been added and syntax/elaboration-checked with Questa
`vlog` (`0` errors, `0` warnings); re-hardening with LibreLane in Docker / TT GDS action
is still needed to measure post-fix ss slack and complete final DRC/LVS.

## 4. Sign-off checks

| check | v2.0 (final) | v2.1 (furthest stage reached) |
|---|---|---|
| detailed-route DRC (OpenROAD) | 0 | **0 after pass 1**; pass 2 (antenna re-route) stopped |
| Magic DRC / Netgen LVS | 0 / 0 | **not run** (flow stopped before stream-out) |
| antenna | 1 residual net (ratio 1.05) | GRT: 316 → 2 nets; post-route: 127 nets before the DRT repair passes, which did not complete. **Open item.** |
| max slew / max cap, tt (post-GRT, est. RC) | 431 / 48 at nom-tt (post-route) | **0 / 0** |
| max fanout (tt) | 22 | 54 (the TT template uses the PDK default `MAX_FANOUT_CONSTRAINT`=10 instead of 16; a warning, not a sign-off gate) |
| hold | met (r2r) + 2 false `rst_n` removal flags at ss | met at all corners, `rst_n` flag gone |

The antenna count after the first detailed route (127) is much higher than in v2.0. The
v2.1 route is longer (1.06 m vs 0.84 m), and the TT DEF template and PDN pitch leave less
met4. The repair is built into the flow: v2.0 needed three DRT antenna passes to reach 1
net. With the 15 % margin and port diodes the expectation is 0 to a few nets, but **this
is unverified**. Run the full flow, or the TT GDS action, and check the
`antenna__violating__nets__count` metric before submitting.

## 5. Power and energy per MAC

**Method.** Same as v2.0 (`scripts/power.py`):
1. A unit-delay gate-level simulation of `test/tb_power.v` produces a VCD. The window is
   2 000 back-to-back BENCH chunks from the on-chip PRNG, with weights stationary.
2. OpenSTA `report_power` runs at tt_025C_1v80, 50 MHz.
3. 81 208 pins are annotated from the VCD. The 800 unannotated pins are diode pins, which
   have no switching.

New BP workloads in this run:
* **BP cheap**: BPCFG(BP_FULL) + BP_START, hi-plane weights, BENCH in the hi pass (×16).
* **BP escalation**: the same hi BENCH and POST run *outside* the window. Then the
  lo-plane weights are loaded, the PRNG is re-seeded with the same seed, and the window
  is the lo BENCH that accumulates on the kept sums.
* **E(escalated layer)** = E(cheap window) + E(escalation window), for the same MACs.

One MAC is one INT8-weight × INT8-activation product of the layer. In W4A8 and BP, one
4-bit-plane MAC counts as one MAC of its weight, so W4A8 / BP do 32 MACs per cycle
against 16 for W8A8.

**Status: the v2.1 numbers are from the post-CTS / resized / global-routed netlist with placement-estimated wire RC** (`--state`), because the run had not finished detailed routing when the power analysis ran. Raw data: `results/tt_v21_50/power_vcd_postgrt_est.json`, `energy_postgrt_est.json`.

| workload @50 MHz, tt, 1.8 V (v2.1: placement-estimated RC; v2.0: post-route SPEF) | v2.1 P [mW] | v2.1 pJ/MAC chip / above idle | v2.0 P [mW] | v2.0 pJ/MAC chip / above idle |
|---|---|---|---|---|
| idle (clock running) | 2.03 | – / – | 4.07 | – / – |
| W8A8 + zero-skip, 0% | 11.42 | 14.32 / 11.78 | 13.44 | 16.85 / 11.75 |
| W8A8 + zero-skip, 50% | 10.00 | 12.54 / 9.99 | 11.86 | 14.86 / 9.77 |
| W8A8 + zero-skip, 80% | 8.23 | 10.32 / 7.77 | 9.79 | 12.27 / 7.18 |
| W8A8 dense, zero-skip off | 11.49 | 14.41 / 11.86 | 13.57 | 17.01 / 11.92 |
| W4A8 + zero-skip, 0% | 12.10 | 7.59 / 6.31 | 14.29 | 8.96 / 6.41 |
| W4A8 + zero-skip, 50% | 10.53 | 6.60 / 5.33 | 12.56 | 7.87 / 5.33 |
| W4A8 + zero-skip, 80% | 8.47 | 5.31 / 4.04 | 10.10 | 6.33 / 3.78 |
| W8A8 half width, 0% | 7.10 | 17.80 / 12.70 | 9.40 | 23.56 / 13.37 |
| byte-serial job K=64 + POST | 2.38 | 389.96 / 57.42 | 4.36 | 710.74 / 48.05 |
| BP cheap pass (hi plane), 0% | 11.80 | 7.40 / 6.13 | – | – / – |
| BP escalation lo pass only, 0% | 11.95 | 7.50 / 6.22 | – | – / – |
| BP escalated layer (hi + lo), 0% | – | 14.89 / 12.35 | – | – / – |
| BP cheap pass (hi plane), 50% | 10.24 | 6.42 / 5.15 | – | – / – |
| BP escalation lo pass only, 50% | 10.45 | 6.55 / 5.28 | – | – / – |
| BP escalated layer (hi + lo), 50% | – | 12.97 / 10.43 | – | – / – |

**Post-layout break-even escalation rate for partial-sum reuse.**
* Reuse: cascade energy `E(p) = E_cheap + p · E_lo`, so `p* = (E_ref − E_cheap) / E_lo`.
* Full recompute, for comparison: `E_W4A8 + p · E_W8A8`.

| sparsity | reference | basis | E_ref | cheap | escalation adds | p* partial-sum reuse | p* full recompute (W4A8 then W8A8) |
|---|---|---|---|---|---|---|---|
| 0% | v2.1 chip, W8A8 (same chip) | chip | 14.32 | 7.40 | 7.50 | **0.92** | 0.47 |
| 0% | v2.1 chip, W8A8 (same chip) | above idle | 11.78 | 6.13 | 6.22 | **0.91** | 0.46 |
| 0% | v2.0 INT8-only baseline chip, W8A8 | chip | 13.54 | 7.40 | 7.50 | **0.82** | 0.42 |
| 0% | v2.0 INT8-only baseline chip, W8A8 | above idle | 7.92 | 6.13 | 6.22 | **0.29** | 0.14 |
| 50% | v2.1 chip, W8A8 (same chip) | chip | 12.54 | 6.42 | 6.55 | **0.93** | 0.47 |
| 50% | v2.1 chip, W8A8 (same chip) | above idle | 9.99 | 5.15 | 5.28 | **0.92** | 0.47 |
| 50% | v2.0 INT8-only baseline chip, W8A8 | chip | 11.80 | 6.42 | 6.55 | **0.82** | 0.42 |
| 50% | v2.0 INT8-only baseline chip, W8A8 | above idle | 6.18 | 5.15 | 5.28 | **0.20** | 0.09 |

**Honest reading.**
1. **Partial-sum reuse.**
   * Against **the same chip running W8A8**, the break-even escalation rate is
     **p\* ≈ 0.92**. A full recompute (W4A8, then W8A8) would give 0.47.
   * The escalation pass costs about the same as the cheap pass (7.50 vs 7.40 pJ/MAC).
     A fully escalated layer is 1.04× a W8A8 pass on the same chip (14.89 vs
     14.32 pJ/MAC). That matches the RTL-model prediction of 1.09–1.11× in
     `sim/npu_v2/RESULTS_v2_1.md`, which also includes SRAM traffic.
2. **Against the v2.0 INT8-only baseline chip (13.54 pJ/MAC, post-route SPEF).**
   * Whole chip: p\* ≈ 0.82, up from 0.51 for the v2.0 adaptive chip.
   * Above idle: only 0.20–0.29. The v2.1 dynamic W8A8 energy is unchanged from v2.0
     (11.78 vs 11.75 pJ/MAC above idle). The gain is in the fixed cost: **idle power
     2.03 mW vs 4.07 mW**, −50 %, from the ICGs on requant / confidence / control and
     the reset-less flops. The structural W8A8 overhead (operand-isolation registers,
     second accumulator bank, plus the `PIPE_RECOMB` flops) is still there.
3. **Caveat.** These v2.1 numbers use placement-estimated wire RC. The v2.0 numbers use
   post-route SPEF. Routed wires add capacitance, so v2.1 will rise by some percent once
   it is re-run on the final layout. The *ratios inside v2.1* (cheap / escalation / W8A8)
   are much less sensitive than the absolute pJ/MAC.
4. **Zero-skip and BENCH sparsity** behave as in v2.0: about 12–13 % lower power at 50 %
   activation sparsity. Unit-delay simulation cannot see glitch savings.

## 6. Tiny Tapeout submission (`tt_submission/`)

**Layout.** It matches `TinyTapeout/ttsky-verilog-template` (main @ `9b7c4c54`, checked
2026-12-20). Its `gds.yaml` already pins `tt-gds-action@ttsky27a` with LibreLane 3.0.17:

```
tt_submission/
  info.yaml                 top_module, tiles "8x2", clock_hz 50 MHz, 7 source files, full pinout
  src/*.v                   RTL (identical to asic/src)
  src/config.json           TT template config, unmodified except the marked "NeuralRV project settings" block
  src/nrv_tt.sdc            project SDC (base SDC + false paths rst_n / ui_in / uio_in / ena)
  test/Makefile, tb.v       template layout (PROJECT_SOURCES, GATES=yes GL flow, FST dump; NO_DUMP=1 option)
  test/test.py, nrv_golden.py, requirements.txt (cocotb==2.1.0)
  docs/info.md              how it works, how to test (protocol, BP example, MicroPython sketch,
                            BENCH energy procedure), external hardware, pin table
  .github/workflows/        gds.yaml, test.yaml, docs.yaml from the template
```

**Pinout.**

| pin | dir | function |
|---|---|---|
| `ui[7:0]` | in | command / payload byte |
| `uo[7:0]` | out | read byte at RA |
| `uio[0]` / `uio[1]` | in | WR / RD strobe |
| `uio[2]` / `uio[3]` | in | ELVL0 / ELVL1 energy-level comparator inputs |
| `uio[4]` / `uio[5]` | out | BUSY / DONE |
| `uio[6]` / `uio[7]` | out | EXIT / ESCALATE |

`uio_oe = 0xF0`.

**Checklist for TTSKY27a.** The shuttle is expected around May 2027 (per
tinytapeout.com/runs, checked 2026-12-19). **Re-check the date and the GDS-action tag
before submitting.**

| # | item | status |
|---|---|---|
| 1 | repo from `ttsky-verilog-template`; copy `tt_submission/*` (incl. `.github/`) to the repo root | ready (package complete) |
| 2 | rename the top to a unique `tt_um_Karmanyavadhikaraste17_neuralrv` in `info.yaml`, `src/tt_um_neuralrv_vmm.v`, `test/tb.v` | **TODO** (needs the GitHub user name) |
| 3 | fill `author` (and `discord`) in `info.yaml` | **TODO** |
| 4 | `info.yaml` tiles / top / sources / pinout / clock | done |
| 5 | `docs/info.md`: how it works, how to test, pin table | done |
| 6 | RTL test (`make` in `test/`) and `check_results` | PASS locally (cocotb 2.1.0, Icarus 12) |
| 7 | gate-level test (`make GATES=yes`) | PASS locally on the post-CTS/resized/placed netlist (`pnl.v`); **re-run on the final netlist** (the GL action does this) |
| 8 | project SDC with `rst_n` / `ui_in` / `uio_in` false paths | done (`src/nrv_tt.sdc`, `PNR_SDC_FILE` and `SIGNOFF_SDC_FILE`) |
| 9 | antenna | port diodes + 15 % repair margin; **final count not reached here: open item** |
| 10 | max slew / cap | reviewed: 0 / 0 at tt post-GRT with 30 % / 20 % repair margins (v2.0: 431 / 48); re-check on the final run |
| 11 | GDS action (TT's pinned LibreLane 3.0.17 + PDK), precheck, GL-test and viewer actions green | **TODO on GitHub**. Expect a long detailed route at ~82 % utilization: about 1.5–2.5 h on 2 cores here |
| 12 | timing: tt corner meets 50 MHz with margin; ss corner does not (§3) | **v2.1b: ss −0.52 ns at 50 MHz post-GRT** (was −5.13 ns); use ≤ 48 MHz for ss margin; confirm on the routed sign-off |
| 13 | buy 16 tiles (8x2) on the shuttle; check the per-tile price | **TODO** |
| 14 | optional: verify the TT mux clock limit (~66 MHz) and the demo-board MicroPython SDK API used in `docs/info.md` | TODO |

**If the GDS action fails or times out.** Ordered by impact:
1. `PL_TARGET_DENSITY_PCT` 60 → 70 (the template comment says up to 80 works);
2. drop the BENCH PRNG and the ID/INFO/CFG readback (about 5 k µm²);
3. drop the wrapper counters (`COUNTERS=0`; the baseline define shows how);
4. `MAXOUT`-style trims are not applicable: the slice is single-tile BP only (C ≤ 2N = 8).

## 7. GF180 note

The v2.0 GF180MCU attempt is in §H6:
* gf180mcuC, mid-PnR;
* about 3.5× the area of SKY130, Fmax about 37 MHz at 5 V.

v2.1 was not run on GF180. Expected effect: area about +1 % as on SKY130, and the core
critical path is shorter, so Fmax should go up. The confidence-unit path (§3) would
become the limit there too.

Tiny Tapeout GF runs (TTGF, wafer.space) use **gf180mcuD** and their own tile geometry
and voltage. `tt-support-tools` lists `gf180mcuD` as a PDK of the same GDS action, so
`tt_submission` can be pointed at it with `pdk: gf180mcuD` in `gds.yaml`.
`nrv_icg` needs `NRV_ICG_GF180`, and the cell name must be re-checked for the D
variant. The 8x2 slice would not fit a comparable TTGF tile count; plan N=2 or a reduced
wrapper. The TTGF27a deadline is about April 2027 (re-check).

## 8. Exact commands (v2.1)

Tool setup is as in §9 (the v2.0 environment is reused unchanged). `$T` is the tool directory
(`ASIC_TOOLS`), with `venv/`, `eda/`, `shim/`, `pdk/` and `tt/tt_block_8x2_pg.def` from
`tt-support-tools/tech/sky130A/def/`.

```bash
export ASIC_TOOLS=$T PDK_ROOT=$T/pdk; cd <repo>/asic && . scripts/env.sh
# lint
(cd src && verilator --lint-only -Wall -DNRV_ASIC -Wno-DECLFILENAME --top-module tt_um_neuralrv_vmm \
   tt_um_neuralrv_vmm.v nrv_vmm_core.v nrv_vmm_row.v nrv_icg.v nrv_requant.v nrv_requant_mc.v nrv_confidence.v)
# requant_mc equivalence
iverilog -g2012 -o /tmp/trq test/tb_requant_mc.v src/nrv_requant.v src/nrv_requant_mc.v && vvp /tmp/trq +n=100000
# RTL tests (submission layout); bigger: NRV_SEED=1..3 NRV_JOBS=200 NRV_BP_JOBS=400 make NO_DUMP=1
make -C tt_submission/test && python -m cocotb_tools.check_results tt_submission/test/results.xml
make -C test NRV_BASELINE=1 ; make -C test NRV_REQUANT_FULL=1
# harden like the TT GDS action (TT user config merged over tt_submission/src/config.json)
python scripts/run_tt.py tt_v21_50                       # 50 MHz;  --period 25 for a 40 MHz build
#   (this sandbox: resumed after the heuristic-diode failure with
#    librelane ... --run-tag run2 -F OpenROAD.RepairAntennas -i <run>/41-odb-diodesonports/state_out.json <cfg>)
# gate-level test (what the TT GL action does)
cp $T/runs/tt_v21_50/runs/<run>/final/pnl/tt_um_neuralrv_vmm.pnl.v tt_submission/test/gate_level_netlist.v
make -C tt_submission/test GATES=yes
# multi-corner STA at any period (SPEF unset -> placement-estimated RC)
ODB=<odb> SDC=<sdc> [SPEF=<nom spef>] [PERIOD=25] openroad -exit scripts/sta_corners.tcl
# power: final layout, or an intermediate state with placement-estimated RC
python scripts/power.py <run dir> adaptive results/tt_v21_50/power_vcd.json
python scripts/power.py <run dir> adaptive out.json --state <step>/state_out.json
python scripts/energy_table.py results/tt_v21_50/power_vcd*.json \
       results/sky130_adaptive_50/power_vcd.json results/sky130_baseline_50/power_vcd.json
python scripts/collect.py <final run dir> tt_v21_50        # metrics, STA, DRC/LVS summaries
```

On a normal machine, use the official flow. Push `tt_submission` as a repository and let
the TT GDS action harden it, or run `tt-support-tools` locally:
`./tt/tt_tool.py --create-user-config && ./tt/tt_tool.py --harden`.

## 9. Tool versions (v2.0 and v2.1 runs)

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
* **v2.1 only.** The tool venv's `librelane/steps/odb.py` (`ApplyDEFTemplate.run`) was
  patched to read the die bbox metric with `.get(…)`. The original is kept as
  `odb.py.orig`. The cause is the same missing embedded Python (§1, incident 2).
* **Network.** In this v2.1 session GitHub was reachable. The TT template, the TT tools'
  `librelane_user_config`, `tile_sizes.yaml` and `tt_block_8x2_pg.def` were taken from
  GitHub (`ttsky-verilog-template` @ `9b7c4c54`, `tt-support-tools` @ `a329b99e`,
  `tt-gds-action` tag `ttsky27a` @ `c3bc88b5`).


## H. v2.0 results (history, 19 Dec 2026)

The sections below are the v2.0 report, unchanged except for the heading levels. They
describe the generic-die run of the v2.0 RTL, with configs in `src/config.json` +
`flow/*.json` and runner `scripts/run_flow.py`. The v2.0 RTL is at commit `7dc53a9e`. Its
`asic/src` files are in git history, not in the working tree.

### H2. Area (SKY130 `sky130_fd_sc_hd`, Tiny Tapeout 8x2 die)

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

### H3. Timing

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

### H4. 100 MHz attempt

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


### H5. Power and energy per MAC (post-layout, VCD-based)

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

#### What these numbers say (honest reading)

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

### H6. GF180MCU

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

### H7. Tiny Tapeout fit and what remains before submission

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

### H8. India Chips-to-Startup (C2S) / SCL 180 nm route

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

