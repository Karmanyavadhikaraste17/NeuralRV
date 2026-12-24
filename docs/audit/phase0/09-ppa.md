# Phase 0, agent 09: Physical design and PPA

Tree: `audit/full-review` @ `b94bd60`. FACT = seen in code, a report file or a log. CLAIM = only a document says so. INFERENCE = my conclusion.
Nothing below was measured on a board or on silicon. Quartus is not installed here, so no FPGA number was reproduced.

History caveat (FACT): this repository starts at the import `b08d96c` (24 Dec), and `git cat-file` does not find `7dc53a9e`, `0979aa92` or `aa2ea9b`,
which the documents cite as the measured RTL. For "what changed since" I used two older clones on this machine, read-only: `/home/claude/neuralrv` (19-20 Dec)
and `/home/claude/nrv4` (20 Dec). Line endings were normalised before the diffs.

## 1. What exists

```
synth/            Quartus project for fpga_top_pipeline (.qpf .qsf .sdc) + Arty XDC (header: "UNTESTED TEMPLATE")
docs/QUARTUS_RESULTS.md   hand-typed table of 7 Quartus runs; TIMING_REPORT.md / AREA_REPORT.md: runs 1-3 + Yosys tables
scripts/yosys_report.py   depth/area proxy, reads rtl/*.v only (line 70), so the NPU v2 is never covered
asic/src, asic/tt_submission   TT slice tt_um_neuralrv_vmm (RTL identical in both); asic/flow v2.0 configs; asic/scripts flow, STA, power
asic/results/     sky130_{adaptive,baseline}_50 (v2.0, routed), sky130_adaptive_100, gf180_adaptive_50, tt_v21_50 (v2.1, post-GRT)
litex/boards      DE2-115 and Arty targets (generated projects, never compiled); litex/synth Yosys estimates
```

### 1a. PPA table: FPGA (EP4CE115F29C7, Quartus Prime 24.1 Lite)
Level: QF = Quartus fitter/STA, PP = PowerPlay **vectorless**. Source for all rows: `docs/QUARTUS_RESULTS.md:14-20`.
**Raw report in the repository: none, for any run** (FACT: no .rpt/.summary is tracked, and `.gitignore:30-45,76` excludes them). All rows are therefore CLAIM.
No row records the RTL commit, the fitter seed or the recovery/removal slack.

| Run (date) | Config | LEs / regs / M9K / 9-bit mult (QF) | Setup slack, Fmax slow 85C (QF) | Power total (PP) | Matches today's RTL? |
|---|---|---|---|---|---|
| 1 (19 Dec) | legacy NPU, 25 MHz | 15,186 / 7,563 / 115 / 24 | +12.722 ns, 52.37 MHz | 253.52 mW | **No** (A) |
| 2 (19 Dec) | legacy, 50 MHz | 15,243 / 7,526 / 115 / 24 | +1.721 ns, 54.71 MHz | 327.58 mW | **No** (A) |
| 3 (19 Dec) | NPU v2.0, 25 MHz | 20,032 / 8,965 / 121 / 40 | +11.974 ns, 42.64 MHz | 265.61 mW | **No** (A), and v2.0 RTL is gone |
| 4 (19-20 Dec) | legacy, CACHE_SETS=256, 25 MHz | 23,537 / 11,227 / 139 / 24 | +12.386 ns, 47.11 MHz | 276.11 mW | **No** (A) |
| 5 (20 Dec) | legacy + PMU/WFI, 25 MHz (= shipped .qsf) | 16,041 / 8,151 / 115 / 24 | +12.583 ns, 50.85 MHz | 254.35 mW | **No, small delta** (B) |
| 6 (20 Dec) | legacy + PMU/WFI, 50 MHz | 16,089 / 8,145 / 115 / 24 | +2.455 ns, 57.00 MHz | 328.67 mW | **No, small delta** (B) |
| 7 (20 Dec) | NPU v2.1, 25 MHz | 23,402 / 11,185 / 122 / 40 | +11.972 ns, 42.01 MHz | 273.26 mW | **No, small delta** (B) |
| pre-fix | before the block-RAM fix | 527,079 / 286,003, no fit | - | - | history (`docs/RTL_FIXES.md:113`) |

(A) Changed since the pre-wave-3 RTL (`2e85c2a` against HEAD): `axi4_interconnect, cpu_core_pipeline, csr, data_mem, fpga_top_pipeline, l1_dcache, l1_icache, npu_local_ram,
soc_top_pipeline, npu_v2/{confidence, requant, vmm_axi4, vmm_axil, vmm_core, vmm_row}`; new: `axi4_pmu_slave, nrv_clk_gate`. `data_mem`/`npu_local_ram` may already have been in runs 1-4 (fix F6/F7).
(B) Changed since the student's main (`ffb2ae9`, whose docs already contain runs 5-7): only `cpu_core_pipeline.v` (MRET flush, `a090c93`) and `npu_v2/nrv_confidence.v` (`DEC_PIPE`, default 0 in the SoC).
That runs 5-7 used exactly this tree is INFERENCE.

**Plausibility check I computed (INFERENCE, supports the table):** memory bits rebuilt from the RTL parameters give exactly 830,464 (CACHE_SETS=16), 1,114,112 (256) and +512 for run 7 (16x32 ACCRAM).

### 1b. PPA table: ASIC (sky130_fd_sc_hd, TT 8x2 die 1378.16 x 225.76 um, 50 MHz target; LibreLane 3.0.19, OpenROAD e1af4a192d, Yosys 0.72; versions from `asic/README.md:370-382`)

| Design (date) | Value | Level | Raw report in repo? | Matches today's TT RTL? |
|---|---|---|---|---|
| v2.0 adaptive (19 Dec) | cells 200,670 um2 synth, 236,644 um2 routed, util. 84.9 % | post-route | yes, `asic/results/sky130_adaptive_50/` | **No**: v2.0 RTL is not in this repository |
| same | WS tt +3.45 / ss -11.96 / ff +9.45 ns (nominal RC); worst ss (max RC) -12.38 ns, 273 failing endpoints | post-route SPEF STA | yes, `summary.json`, `sta_postpnr_summary.rpt` | No |
| same | DRC 0 (Magic), LVS 0, **antenna 1 net failing**, max-slew violations 431 (tt) / 2,632 (ss), KLayout DRC not run | sign-off checks | yes, `manufacturability.rpt` | No |
| same | idle 4.07 mW; W8A8 13.44 mW = 16.85 pJ/MAC; W4A8 14.29 mW = 8.96 pJ/MAC (0 % sparsity) | VCD power, unit delay, SPEF, tt | parsed JSON only (`power_vcd.json`) | No |
| v2.0 INT8 baseline (19 Dec) | 165,020 / 195,809 um2; WS tt +3.72 / ss -10.79 ns; 10.80 mW = 13.54 pJ/MAC; idle 4.49 mW | post-route, VCD power | yes, `sky130_baseline_50/` | No; no v2.1 baseline exists |
| v2.0 at 100 MHz | tt WS -6.11 ns, about 62 MHz | post-GRT, tt only | yes, `sky130_adaptive_100/` | No |
| v2.0 on GF180 (5 V) | 463,071 um2 synth, tt WS -7.13 ns, about 37 MHz, 146 mW vectorless | mid-PnR | yes, `gf180_adaptive_50/` | No |
| v2.1 (20 Dec) | 202,961 um2 synth; 247,934 um2 and 82.0 % after resizer; 1,840 FF + 7 ICG | synth / post-CTS | yes, `tt_v21_50/` | **No** (C) |
| v2.1 | WS tt +6.76 / ss -5.14 / ff +11.93 ns; at 25 ns ss -0.14 ns | **post-GRT, placement-estimated RC** | yes, `sta_postgrt_est_{20,25}ns.rpt` | **No** (C) |
| v2.1 | idle 2.03 mW; W8A8 14.32, W4A8 7.59, BP cheap 7.40, BP lo 7.50 pJ/MAC; p* 0.92 | VCD power on post-GRT netlist, estimated RC | parsed JSON only | **No** (C) |
| v2.1b (20 Dec) = **today's TT RTL** | WS ss -0.52 / tt +8.90 ns; util. 83.8 %; 28,356 instances | post-GRT, placement-estimated RC | **no**: only in `asic/README.md:131-142`; I found the log in the session scratchpad and it agrees (-0.516 / +8.897) | yes (INFERENCE, by commit time) |
| v2.1b area in um2, power, pJ/MAC, routed timing, DRC, LVS, antenna | **does not exist in the repository** | - | - | - |

(C) Changed v2.1 to v2.1b: `nrv_confidence.v`, `nrv_requant_mc.v`, `tt_um_neuralrv_vmm.v`. Every v2.1 power, area and energy figure therefore describes RTL that is no longer in the tree.

### 1c. PPA table: Yosys estimates and derived numbers

| Number | Config / tool | Source (raw report) | Matches today's RTL? |
|---|---|---|---|
| SoC 57,433 generic cells, 5,393 FF, 33 RAMs; depth 22, 13,276 LUT4 | Yosys 0.33, `yosys_report.py`, 19 Dec | `docs/reports/yosys_{area_soc,depth}_bram_caches.md` (yes) | No: same list as (A); PMU missing |
| SoC 229,670 before, 138,579 after | same, before the cache rewrite | `docs/reports/yosys_*_{before,after}.md` (yes) | No, history |
| VexRiscv full 6,974 LUT4; own CPU 19,013 LUT4 / 12,012 FF, depth 50 | Yosys 0.33 `synth_intel` | `litex/synth/yosys_compare.md` (summary only) | Own-CPU rows: No (caches still flip-flops) |
| LiteX SoC 55,378 LUT4 / 28,964 FF (C4E); 14,180 LUT6 / 52 DSP (Artix-7) | Yosys 0.33, 20 Dec | `litex/synth/yosys_nrv_soc.md` (summary only) | functionally yes; only `nrv_confidence`/`nrv_vmm_cfu` text changed |
| NPU core v2.1 25,534 GE, depth 34 (N=4); v2.0 25,267 GE, depth 64 | Yosys generic gates, 19 Dec | `sim/npu_v2/RESULTS_v2_1.md:110-127` (summary only) | v2.1 yes (core and row SHA-1 unchanged) |
| Per-MAC 0.275 / 0.305 pJ and similar | 45 nm literature model | `sim/npu_v2/RESULTS.md:130-160` | model, not PPA |
| KWS 27.80 uJ, CWRU 8.22 uJ, FPGA window 64.8 mJ | per-MAC x MAC count, or PowerPlay x cycles | `models/*/RESULTS.md`, `docs/ENERGY_METHOD.md` §3 | inherits (C), v2.0 or run 1 |

### 1d. Critical paths known from reports
* **FPGA: no path report exists.** The documents name no register-to-register path from the Timing Analyzer.
  * INFERENCE from the numbers: at 50 MHz, slack = period - 1/Fmax (runs 2, 6). At 25 MHz it does not (run 1: 20.9 ns expected, 12.722 reported). A half-cycle path explains it, and the RTL has exactly
    one `negedge clk`: the register-file write (`rtl/reg_file.v:59`). So the quoted "+12.7 ns" is probably the write-back path, about 7.3 ns in half a period, and not the path that sets Fmax.
  * Candidate for Fmax: forwarding mux, then the one-cycle 33x33 multiply (`rtl/mul_div_unit.v:66,116`). Yosys depth counts a multiplier as one level, so it hides this path.
* **Yosys proxy:** `u_cpu1.memwb_valid` to `ex_alu_result` (22 levels, `docs/reports/yosys_depth_bram_caches.md`).
* **ASIC v2.0 (routed):** ss: core recombination and accumulate (-11.96); tt: `nrv_requant_mc` multiply (+3.45) (`block_slack.txt`).
* **ASIC v2.1:** `rq_q` to `nrv_confidence` to `budget` (26.8 ns arrival at ss). **v2.1b:** the 32x9 multiplier in `nrv_requant_mc` (CLAIM; the log shows a carry chain, cell names only).

### 1e. SDC check (`synth/NeuralRV_DE2_115.sdc`)
* Clocks: `CLOCK_50` 20 ns, PLL clock through `derive_pll_clocks`, uncertainty derived. No register-derived clock exists in the FPGA build (`nrv_clk_gate` is a wire there). FACT.
* No I/O delay is set anywhere. Every port except the clock is a false path (lines 22-26, 40-42). All three inputs do have synchronisers or an async-reset synchroniser. FACT.
* Line 33 cuts every path **to** all `sync_chain[*]` flops, so the stage-to-stage paths of the reset synchroniser are untimed too.
* `i2c_scl`/`i2c_sda` (`NRV_BOARD_I2C`) have **no constraint**, and the energy procedure (`docs/ENERGY_METHOD.md`) needs exactly that build with `NRV_NPU_V2`. That combination was never compiled.
* No `IO_STANDARD` is set for any pin in the `.qsf` (only commented I2C lines), so Quartus uses its device default.
* TT SDC (`nrv_tt.sdc`): `rst_n`, `ui_in`, `uio_in`, `ena` are false paths, outputs get 20 % of the period. No real TT mux or pad delay is modelled.

### 1f. Tiny Tapeout readiness (`asic/tt_submission/`)

| Item | State | Evidence |
|---|---|---|
| info.yaml | **not ready**: `author: "FILL IN"`, generic `top_module` | `info.yaml:4,14` |
| Tiles, clock | "8x2" (16 tiles), 50 MHz; 83.8 % full after the resizer (v2.1b) | `info.yaml:11`, `asic/README.md:142` |
| Pinout | complete, agrees with the RTL (`uio_oe = 0xF0`) | `info.yaml:32-59`, `tt_um_neuralrv_vmm.v:564` |
| docs/info.md | present, with protocol, energy procedure and pin table; MicroPython sketch not checked against the TT SDK | `asic/README.md:308` (TODO) |
| config.json | equals the template plus one marked block | my diff with a template copy |
| RTL test | PASS: I ran 5 + 5 jobs on a copy at HEAD (cocotb 2.1.0); lint `-Wall` clean; `tb_requant_mc` 50,000 vectors, 0 mismatches | this session |
| GL test | PASS claimed for v2.1b on the **post-CTS** netlist; never on a final netlist | `asic/README.md:141`; log not in repo |
| Hardening | **no complete run for v2.1 or v2.1b**. v2.1: routing pass 1 had 0 DRC, then 127 antenna nets, repair pass stopped. v2.1b: stopped at global routing | `asic/README.md:59-61,127-129` |
| GDS, Magic DRC, LVS, RCX | do not exist for v2.1/v2.1b. The v2.0 GDS used a generic floorplan, not the TT template, and is not in the repo | `asic/README.md:61,167` |
| Precheck, GDS action | never run | `asic/README.md:305` (TODO) |
| LICENSE, README in the package | do not exist | directory listing |
| Shuttle TTSKY27a, "~May 2027", chips Nov 2027 | matches tinytapeout.com/runs, which I read on 25 Dec 2026. The page says dates are estimates that may change. Tile price: unverified | web page |

## 2. Interfaces and contracts to other domains
* `CLK_HZ` in the `.qsf` must equal the SDK `CLK_HZ`; IMEM/DMEM init files `<FIRMWARE_HEX>.lane0..3` come from `scripts/elf2hex.py` / `flash_jtag.py`.
* The TT RTL is a copy of `rtl/npu_v2/{core,row,requant,confidence}`. They match today (SHA-1), but **no test enforces it**, and `asic/src/SNAPSHOT_SHA1SUMS.txt:4` lists an old hash for `nrv_confidence.v`.
* Per-MAC energy is copied by hand into `tools/energy/power_*.yaml`, `sim/npu_v2/energy.py`, `models/kws_dscnn/run_kws_pc.py:41`, `models/flagship_study/study.py:50` and papers P1/P2. FPGA power is copied into `power_fpga_de2115.yaml` (runs 1 and 3).
* FPGA results are repeated in seven places: QUARTUS_RESULTS, TIMING_REPORT, AREA_REPORT, BOARD_STEPS, FEATURE_STATUS, README, P1 (partly P3, litex/RESULTS_v2).

## 3. Build and test commands

| Command | Checks | Tools | run_all_tests.sh | CI |
|---|---|---|---|---|
| `scripts/run_regression.sh` | lint, Yosys `check -assert`, ALTPLL and block-RAM paths in simulation | iverilog, verilator, yosys | yes | yes |
| `scripts/yosys_report.py depth\|area` | area/depth proxy | yosys | no | no |
| Quartus compile of `synth/` | fit, STA | Quartus (Windows PC) | no | no |
| `make -C asic/tt_submission/test` | RTL cocotb | cocotb, iverilog | no | yes (`tiny-tapeout-rtl`) |
| same with `GATES=yes` | gate-level cocotb | + PDK, netlist | no | no |
| `asic/test/tb_requant_mc.v` | requantiser equivalence | iverilog | no | no |
| `asic/scripts/run_tt.py <tag>` | full hardening (hours) | LibreLane, PDK | no | no |
| `asic/scripts/{sta_corners.tcl,power.py,energy_table.py}` | corner STA, VCD power, p* | OpenROAD, iverilog | no | no |

## 4. What does not exist
Quartus reports, bitstream hash, commit or seed per run; seed sweep; Timing Analyzer path report; VCD/SAIF-driven PowerPlay; per-block FPGA area; Quartus or Vivado fit of the LiteX SoC; an Arty wrapper;
v2.1 INT8-only baseline; any routed v2.1/v2.1b result; SDF (glitch-aware) power; IR-drop or EM report; an ss/ff power number; a test that fails when a PPA document no longer matches the RTL.

## 5. Leads for Phase 1 (not findings)
1. **No FPGA number can be audited** (`docs/QUARTUS_RESULTS.md:14-20`, `.gitignore:30-45`). Verified: no raw report tracked. Prove: the student recompiles HEAD and commits the `.fit/.sta` summaries, commit hash and seed.
2. **50 MHz "officially supported" has no compile of today's RTL** (`docs/QUARTUS_RESULTS.md:24`). The margin was 1.721 and 2.455 ns, with no seed sweep recorded, and the MRET fix adds a term to the ID/EX flush (`rtl/cpu_core_pipeline.v:430`). Prove: recompile, 5 seeds.
3. **v2.1 power and pJ/MAC are attached to RTL that has since changed** (list C). p* 0.92 and the KWS uJ values depend on them. Prove: rerun `power.py` on v2.1b.
4. **"Post-layout" label on post-global-route, estimated-RC numbers**: `asic/README.md:221`, `docs/PROJECT_STATUS.md:41`, P2 `main.tex:210`. The P2 table rows carry the correct GR/PL tags, but its caption, the README heading and PROJECT_STATUS do not. The 0.82 value mixes post-GRT v2.1 with a post-route v2.0 baseline.
5. **"Meets all three corners up to about 48 MHz"** (`asic/README.md:143-144`) rests on estimated RC. The README itself puts the routing cost at about 1 ns at tt for v2.0. Prove: routed SPEF STA at ss.
6. **v2.1b has never been routed at 83.8 % utilisation**, and v2.1 still had 127 antenna nets when stopped. Prove: complete GDS action run in January, not May.
7. **P1 states "core Fmax from 36 to about 75 MHz tt"** (`papers/P1.../main.tex:297`). I found no source for 36: v2.0 is about 60 MHz at tt; the only similar figure is GF180, 36.9 MHz. Ask the author; otherwise delete.
8. **The FPGA critical-path explanation is contradicted by run 7.** `docs/TIMING_REPORT.md:23` blames the recombination path, but `PIPE_RECOMB=1` left Fmax at 42.01 (v2.0: 42.64). Prove: top 20 paths from the Timing Analyzer.
9. **v2.1 cost is misattributed** (`docs/QUARTUS_RESULTS.md:24`): the "+3.4k LEs, +2.2k regs" against run 3 includes the PMU/WFI logic, which the same file measures at +855 / +588.
10. **"v2.0 full sign-off"** (`docs/PROJECT_STATUS.md:34`) omits the failing antenna net, 266 failing setup endpoints at nominal ss and 2,632 slew violations at ss. Verified in `sky130_adaptive_50/`.
11. **I/O standard not set** (`synth/NeuralRV_DE2_115.qsf`) while `litex/README.md:80` lists 2.5 V and 3.3 V pins on this board. Could affect UART levels and the 66.6 mW I/O power. Not verified: needs the fitter's pin report and the board manual.
12. **Stale documents contradict each other:** TIMING_REPORT:12 and AREA_REPORT:12 say v2.1 was never compiled (run 7 exists); BOARD_STEPS:39 says 39 files (the .qsf has 50); `litex/synth/yosys_compare.md:45` says the multiplier limits the core to 12.5 MHz, TIMING_REPORT:158 says "not limiting".
