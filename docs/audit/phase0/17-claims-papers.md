# Phase 0, no. 17: public claims and the three papers

Tree read: `audit/full-review` at `b94bd60`. The assigned documents were read in full, except: `ARCHITECTURE_DIAGRAM.md` (keyword
search only), `research-gaps-first-survey.md` (skimmed) and the second half of `flagship_study/RESULTS.md` (its JSON was used instead). Only light checks were run (JSON/CSV arithmetic). No suite, simulation or training was run, and no web search was made. **Nothing has been measured on a board or on silicon.**

## 1. What exists

| Item | Where | State |
|---|---|---|
| Claims (grouped) | section 6 below | 138 ids: 42 S, 70 W, 5 N, 21 C (a mixed status counts by its first letter); 24 of the W only need a logged rerun |
| Paper P1 (gaps 3+5) | `papers/P1*/main.tex` | 4-page PDF, 5 TODO marks, 5 `VERIFY` notes in `refs.bib` |
| Paper P2 (gap 1, flagship) | `papers/P2*/main.tex` | 5-page PDF (its README says 4), 5 TODO marks, 7 `VERIFY` notes |
| Paper P3 (gaps 4+8) | `papers/P3*/main.tex` | 4-page PDF, 8 TODO marks, 5 `VERIFY` notes |
| Thesis outline | `papers/THESIS_OUTLINE.md` | 13 chapters + appendix, two counts stale (C010, C011) |
| Raw data stored in the repository | `asic/results/` (v2.0 post-route, v2.1 post-global-route), `litex/sim/*.csv`, `models/flagship_study/results_*.json`, `models/kws_dscnn/pretrained/*_results.json`, `papers/P1*/scripts/layer_sparsity_results.json` | FACT: opened, the document tables I compared agree with them |
| Raw data **not** stored | all seven Quartus runs (`.gitignore` excludes the reports; no `.fit`/`.sta`/`.pow` file in the tree), v2.1b timing, libnrv cycle counts, all suite logs (`build/`) | FACT: only Markdown tables exist |

Evidence levels: PROOF, SIM (RTL simulation), PL (SKY130 post-route, unit-delay VCD), GR (post-global-route, estimated wire RC),
MD (RTL activity x 45 nm literature table), QF (Quartus fitter/STA), QV (PowerPlay vectorless), YE (Yosys estimate),
ML (integer golden model on a dataset), DER (arithmetic on other numbers), DOC (text only).

## 2. Interfaces and contracts to other domains

| Number or definition | Owner file | Copied to (each copy can go stale) |
|---|---|---|
| pJ/MAC table | `asic/README.md` §5, §H5; JSON in `asic/results/` | P1 Table II, P2 Table II, `run_kws_pc.py:41`, `study.py`, `layer_sparsity.py`, `power_asic_sky130.yaml` |
| Quartus table | `docs/QUARTUS_RESULTS.md` | README, FEATURE_STATUS, TIMING_REPORT, AREA_REPORT, BOARD_STEPS, V1_VS_V2, P1 Table V, P3 §V, `litex/RESULTS_v2.md` §5 |
| Coupling cycles | `litex/sim/*.csv` | `coupling_tables.md`, `RESULTS_v2.md`, P3, README, PROJECT_STATUS |
| CWRU iso-accuracy | `results_*.json` -> `MULTISEED_SUMMARY.md` | P2 Table III, README, PROJECT_STATUS |
| KWS accuracy and energy | `pretrained/*_results.json` | `RESULTS.md`, `RESULTS_real.md`, README, PROJECT_STATUS, P2 §V-C |
| Paper numbering | `papers/` (P2 = flagship, P3 = platform) | `research-gaps-verified.md:268-273` uses P2 = platform, P3 = flagship: conflict |
| P3 venue | README:221 and PROJECT_STATUS:73 say VLSID 2028 | P3 `main.tex:1-2` and its README say tinyML Symposium or CARRV first, VLSID as alternative: conflict |

No script checks that a number in a document equals its source file. CONTRIBUTING asks for traceable numbers (README:228-229); nothing enforces it.

## 3. Build and test commands of this domain

| Command | Checks | Needs | In run_all_tests.sh | In CI |
|---|---|---|---|---|
| `pdflatex main && bibtex main && pdflatex main && pdflatex main` in each paper folder | papers build | TeX Live | no | no |
| `python3 papers/P1*/scripts/layer_sparsity.py` | P1 sparsity and re-weighted uJ | numpy, onnx, torch, CWRU data | no | no |
| `cd litex/sim && python3 run_coupling.py && python3 make_coupling_report.py coupling_results.csv && python3 run_cwru.py && python3 make_results_v2.py` | P3 tables | LiteX, Verilator, 40 to 70 min | no (only `run_tests.sh`) | no |
| `python study.py`, `python aggregate_seeds.py` in `models/flagship_study` | P2 Table III | torch, CWRU data, about 1.5 h | no | no |
| `python models/kws_dscnn/run_kws_pc.py` | KWS table | 2.3 GB dataset, student PC | no | no |
| `bash sdk/sim/run_cookbook.sh` | libnrv 13-job table | RISC-V GCC, Verilator | part of `sdk` | yes |
| `sim/npu_v2/run_all.sh` (full, 25 min) | the 258 k checks quoted in P2 | Icarus, Verilator | only `--quick` | only `--quick` |
| `python3 sim/npu_v2/bp_proof.py --cases 10000` | bit-plane exactness | numpy | inside `run_all.sh` | yes (quick) |

## 4. What does not exist

* Board or silicon data of any kind; a filled level 2 or level 3 row in the results template (`docs/ENERGY_METHOD.md:107-108` are empty).
* A claim register, and an automatic check of document numbers against data files (this file is the first register).
* Quartus reports in the repository. Outsiders cannot verify any LE, Fmax, slack or PowerPlay number.
* Any CPU compliance run: riscv-tests, riscv-arch-test, riscv-formal appear only as a wish (`docs/TIMING_REPORT.md:130`).
* An INT8-only baseline of v2.1 (P1 and P2 both need it), and routed v2.1 power.
* For KWS: a static mixed-precision baseline, INT8 accuracy on the same 3,000 clips as the cascade, more than one training seed. A script for
  the baseline exists on branch `exp/kws-static-vs-cascade` (`e9a431b`), not in this tree, and its commit text says it has no dataset result yet.
* A cross-check of the "TFLite-exact" arithmetic against TFLite itself. Tests compare C, RTL and the project's own NumPy model.
* A reference to a systematic literature search: `research-gaps-verified.md:303-324` lists 20 unread or unverified items.

## 5. Leads for Phase 1 (most serious first)

1. **The headline energy ratios use the adaptive chip's own, more expensive INT8 as the reference.** P1 uses the INT8-only core as "1.00x" for the
   same model and data (P1:252-255); README:99-100, README:125-127, PROJECT_STATUS:51-57 and P2:266-269, 336-339 do not, and README does not say so. Derived from the
   repository's own numbers: CWRU small, 0.868 x 16.85 / 13.54 = **1.08x** of the INT8-only core, so the cascade costs more. KWS with matching
   post-route numbers (`uJ_v2.0_postroute` in the two JSON files, 13.54 pJ/MAC x MACs): DS-CNN-64 32.79/35.97 = **0.91x**, DS-CNN-32 11.06/11.05 = **1.00x**.
   VERIFIED (arithmetic). To settle: harden a v2.1 INT8-only baseline and restate every ratio against it.
2. **The plain two-model cascade beats the project's method in its own data, and only a table row shows it.** Full recompute with separate INT4 and
   INT8 models reaches INT8 accuracy on hard CWRU in 3/3 seeds at 0.629x (small) and 0.696x (base); bit-plane reuse needs 0.868x and never reaches it on base
   (`MULTISEED_SUMMARY.md:12,14,49,51`). P2 defines this baseline (P2:239) and tabulates it (P2:267), and `RESULTS_TEXT.md:59-61` admits the loss, but README:125-127, the P2 abstract and the P2 results text do not say that it wins. In seed 2 of `small` even the static mix wins
   (0.882x against 0.894x, `results_small_s2.json`). VERIFIED. This threatens the core claim of P2; its remaining advantage is 1.0x against 1.5x weight storage.
3. **The network-level decision is software, not hardware.** Generated models compute the margin and choose EXIT/ESCALATE/ACCEPT/SKIP in C
   (`compiler/nrvc/codegen.py:149-172`); `sdk/examples/always_on_vibration/backend_vmm.c:14-19` says so itself. README:45, P2:343-348 and P2:359-360 read as if the
   hardware gate did it, and P2 README:51-52 calls two software-gated builds "software-gated vs hardware-gated". VERIFIED by reading. To settle: run the exit
   layer as one AUTO_ESC job. The hardware unit itself is exercised only by block tests and `vmm_adaptive_demo`.
4. **P3 compares 4 MACs per instruction with 16 MACs per cycle.** The CFU port has 4 lanes (`rtl/npu_v2/nrv_vmm_cfu.v:89`), the bus port has N=4 rows x 4 lanes
   (`RESULTS_v2.md:23-24`, P3:73-76). `litex/nrv_soc.py:40` even comments "identical datapath width". So "only the coupling differs"
   (`RESULTS_v2.md:14-15`) and "one bit-identical INT8 datapath" (P3:248) do not hold for throughput. VERIFIED widths; the effect on the crossover is not measured.
   To settle: give the bus port one active row, or the CFU a 16-MAC buffered instruction, and rerun.
5. **P3's rule was fitted on the layers it is judged on, and its numbers are old.** `litex/sw/backend_hybrid.c:5,22-26` says "calibrated on the measured crossover".
   `RESULTS_v2.md:4-9` says the v0.5 kernels change results, link order alone moves runs by 9 %, and differences below about 15 % must not be interpreted; P3 still prints
   v0.4 numbers with a 6 % winner gap (1.61 M against 1.71 M) and README:124 prints 2.28x where the note gives 2.17x. VERIFIED.
6. **README's core sentence is wrong in three ways** (README:44-49). "Every layer first runs a cheap 4-bit pass": first convolution and depthwise layers stay 8-bit
   (`run_kws_pc.py:280-281`). "Costs only the extra low-nibble MACs": 1.09 to 1.11x for one layer (`RESULTS_v2_1.md:184-187`), and later layers need a full recompute
   (`RESULTS_v2_1.md:282-286`), so an always-escalated DS-CNN-64 costs 54.56 uJ against 38.04 uJ. "Identical to a standard INT8 layer": only for weights limited to [-119, 119]. VERIFIED.
7. **P1's f\* = 12 % mixes stages and chips.** It compares v2.1 (GR, cleaned up) with an *uncleaned* v2.0 baseline (PL). The footnote (P1:192) admits the RC mix, the abstract (P1:47-49)
   does not. The +24 % W8A8 penalty is also confounded: the adaptive build has five 32-bit counters, the baseline has none (`asic/README.md:416`). VERIFIED.
8. **P1:294-295 attributes +4,846 LEs and -19 % Fmax to "adding precision scaling".** The two builds hold different accelerators: 4 MAC/cycle without requantiser against
   16 lanes with requantiser, confidence unit and AXI wrapper; `sim/npu_v2/RESULTS.md:122-123` calls this "not an apples-to-apples comparison". To settle: Quartus with `ADAPTIVE=0`.
9. **The distribution-shift result picks its threshold after seeing the shifted test set.** P2:293-296 says "without threshold tuning" but uses 16 for small and 24 for base. At the
   compiled default of 8 the cascade loses 1.15 pp and 1.73 pp (`MULTISEED_SUMMARY.md:31,68`), worse than the static mixes. KWS threshold 24 is also read off a test-clip sweep.
   P2:291 "picks 3-5 INT4 layers" is false for one seed (`[]`, line 66). VERIFIED.
10. **"5,688 official test clips" is not the official test set**, and the cascade columns used 3,000 of them. `run_kws_pc.py:164-182` keeps a random 15 % of unknown words and adds
    about 10 % silence clips cut from the same background-noise files used in training. VERIFIED in code. To settle: evaluate on the published 12-class test archive.
11. **libnrv gains are against naive loops.** Whole-model KWS shows better C alone gives 25.4 -> 14.6 M cycles, and the array adds only 1.8x (14.6 -> 8.1 M), against 8.0x in the
    README table for one CNN layer. The "up to 8.4x on the array" range includes a float job that runs in integer C (`sw/nrv/README.md:84`). Partly verified; needs a hand-written-kernel baseline.
12. **Interrupt claims were wrong while all suites passed.** FEATURE_STATUS:20 and MEMORY_MAP:207-208 say "precise"; RTL_FIXES:121 shows every interrupt destroyed `t0` until `a090c93`.
    TESTING:3-15 ("all suites pass", v0.5.0) predates the fix and all Quartus bitstreams contain the bug. VERIFIED in documents; TESTING.md needs a new run.

## 6. The claim table

Status: **S** supported by the named raw file or code (I opened it); **W** weakly supported (text only, or no stored log, or an important condition is missing);
**N** not supported; **C** contradicted. "rerun" = becomes S if the named command reproduces it.
Files: R README.md, PS PROJECT_STATUS, PM PROJECT_MODULES, FS FEATURE_STATUS, QR QUARTUS_RESULTS, TE TESTING, RF RTL_FIXES, TR TIMING_REPORT, AR AREA_REPORT, EM ENERGY_METHOD,
MM MEMORY_MAP, CO CONTRACTS, BS BOARD_STEPS_QUARTUS, V12 V1_VS_V2..., AX ARCHITECTURE_REFERENCE, AD ARCHITECTURE_DIAGRAM (all `docs/`); GV and GF research-gaps-verified and -first-survey, RL libnrv-related-work;
SN `sw/nrv/README`; LR, L1, L2, LT `litex/` README, RESULTS, RESULTS_v2, coupling_tables; N0, N1 `sim/npu_v2/` RESULTS, RESULTS_v2_1; AS `asic/README`;
KW, KR `models/kws_dscnn/` RESULTS, pretrained/RESULTS_real; VR, VS `models/vibration/` RESULTS, RESULTS_synthetic; FR, FT, MS `models/flagship_study/` RESULTS, RESULTS_TEXT, MULTISEED_SUMMARY;
CI CITATION.cff; P1, P2, P3 `main.tex`; TH THESIS_OUTLINE. Types: func, perf, energy, area, acc, novel, compl.

### 6.1 Function and completeness

| id | quote (short) | locations | type | evidence cited / level | status |
|---|---|---|---|---|---|
| C001 | "confidence- and energy-adaptive neural accelerator" | R:6, CI:3 (title), R:59 | func | block tests, `vmm_adaptive_demo` / SIM | W: the unit exists; whole models decide in C (lead 3) |
| C002 | "goes from Verilog to a Tiny Tapeout ASIC slice"; badge "ASIC SKY130 success" | R:6, R:12, R:74, PM:29 | compl | `asic/results/sky130_adaptive_50` / PL | C: the finished GDS is v2.0 without the bit-plane mode, on a generic die; v2.1 stopped before DRC/LVS (AS:61, AS:167); not submitted |
| C003 | "complete hardware/software stack for always-on machine learning" | R:23 | compl | none / DOC | W: no board run; SDRAM, SPI, Ethernet, L2 are stubs (FS:30-32) |
| C004 | "the same program drives GPIO, UART, sensors and a neural accelerator on the FPGA, in simulation or on LiteX" | R:24-25, LR:142, P3:230-231, PM:31-32 | func | 5 examples x 3 boards built, 2 run in litex_sim (L2:340) / SIM | W: FPGA not run; 5 of 21 examples covered |
| C005 | "Every layer first runs a cheap 4-bit pass" | R:44-45 | func | none | C: see lead 6 |
| C006 | "bit-identical to a standard INT8 (W8A8) layer" (exact escalation) | R:49, PS:30, P2:41-42, P2:117-125, P2:373, CO:47, N1:56-66, TH:19 | func | `sim/npu_v2/bp_proof.py`, proof / PROOF + SIM | S for equal weights in [-119,119]; "standard INT8" is wrong ([-127,127], CO:16, N1:287) |
| C007 | "costs only the extra low-nibble MACs" | R:48, CO:48, P2:40-41 | energy | N1:171-187 / MD | C: 1.09-1.11x per layer; network needs recompute of later layers |
| C008 | "Own 5-stage RV32IM_Zicsr pipeline (two harts)" | R:10, R:69, PS:9, FS:17, PM:22, TH:15, AX:146 | func | `soc_smoke`, `hw_selftest` / SIM | W: directed tests only, no compliance suite; sub-encodings not validated (RF:91), no misaligned trap (RF:101) |
| C009 | "Precise interrupts" | FS:20, MM:207-208, RF:90, V12:28, TH:15 | func | `timer_interrupt` / SIM | C by RF:121 until `a090c93`; now covered by `irq_stress` (rerun) |
| C010 | "AXI4 crossbar, 15 slaves" | R:54, PS:9, PM:23; "14": FS:29, FS:57, AR:92, TH:15, V12:45; "13": AX:92 | func | `scripts/gen_axi4_interconnect.py` SLAVES / code | S for 15; C for the 14 and 13 copies. 5 of the 15 are stubs, 2 more unusable (MM:17-30) |
| C011 | "C SDK with 19 examples" | R:72, R:164, PS:16, PS:29, FS:21, FS:64; "16": TH:17; "11": V12:47 | compl | `ls sdk/examples` | C: 21 in this branch (19 at v0.5.0); 16 and 11 are stale |
| C012 | "All 19 SDK programs run correctly" | PS:29, TE:9 | func | `sdk/sim/run_all.sh` / SIM | W rerun: no log stored; MRET bug was present in that run |
| C013 | "all test suites pass" | R:205, PS:27, TE:3-15, TE:24 | func | `run_all_tests.sh` / SIM | W rerun: no log stored; CI runs `--quick` and no LiteX simulation or Arduino |
| C014 | rtl 17/17, sdk 27/27, npu_v2 38/38, litex 23/23, arduino 3/3, libnrv 6 groups | TE:8-15, TE:31-37, N1:70, TH:19 | func | suites / SIM | W rerun |
| C015 | "about 8 minutes" for all suites | R:136 | perf | TE:8-15 | C: the listed times add up to 656 s (11 min) |
| C016 | "bit-exact NumPy golden model", 200,000 cases + 5 + 6 models | R:72, R:173-174, PS:15, PS:31, FS:62, P3:231-233, V12:43, V12:80 | func | `compiler/tests` / host C = NumPy | W rerun: suites exist, no log stored |
| C017 | "TFLite-exact requantiser" | R:70, R:173, P3:72, P3:79, V12:48 | func | `qmath.py`, `tb_requant` / SIM | W: checked only against the project's own model, never TFLite |
| C018 | "about 258 k RTL checks per simulator" as proof of escalation | PS:30, P2:130-131, N1:87, TH:19 | func | N1:73-85 / SIM | W: the total is right, but it includes 50,000 requantiser and 36,142 CFU checks and legacy jobs; escalated-output checks are about 17,000 (N1:75-79) |
| C019 | "every escalated output compared with an independent INT8 reference"; 6 injected bugs caught | P2:131-133, N1:89-100, N0:65-74 | func | testbenches / SIM | W rerun: mutation runs are not scripted |
| C020 | "1 200 BP jobs ... 1 632 escalated outputs"; gate-level passes | P2:134-135, AS:52, AS:56, AS:301 | func | cocotb / SIM + gate level | W rerun: gate-level run used a non-final netlist (AS:301) |
| C021 | v2.1b: 1,000,000 requantiser and 40,000 confidence vectors equal | PS:34, TE:38, AS:138-141 | func | `tb_requant_mc.v` / SIM | W rerun |
| C022 | "Nothing to know about the hardware"; planner stays in C when faster | R:27-29, PS:13-14, SN:3-6, RL:27 | func | `nrv_core.c`, cookbook / SIM | S with a limit: prediction, not a guarantee; one job ends 6 % slower than C (SN:83) |
| C023 | "same source on 4x4, 8x8, 16x16 arrays, on LiteX and on a PC" | R:71, SN:126, RL:28, TE:17-18 | func | hand runs / SIM | W: 8x8 and 16x16 are not in any suite; "checked by hand" |
| C024 | "about 65,000 calls ... nine modelled chips"; 21 refused loops | SN:146-147 | func | `run_tests.py` | W rerun |
| C025 | "All results are the exact integers of the obvious loops" | SN:56-57 | func | `test_easy.c`, `fuzz_core.c` | W rerun |
| C026 | library takes 17-19 KB of 32 KB program memory | SN:130 | area | none | W: no size log stored |
| C027 | "DMA ... Works in simulation" | FS:28, TR:179 | func | `soc_smoke` T5/T9 / SIM | W rerun: LENGTH 1..255, no error flags, full words only (RF:82-84) |
| C028 | "WFI + PMU low power works", mepc = wfi+4, ICG suppressed 44,790 edges | FS:36, TE:61-65, RF:108-109, MM:171-206 | func | `pmu_wfi_selftest` / SIM | W rerun: on the FPGA no clock is gated (MM:172) |
| C029 | "Always-on vibration (flagship app) works"; decisions equal golden | FS:37, TE:69-77, P2:344-346 | func | `tools/energy/examples/*.log` / SIM | S for cycles in the logs; decisions made in software, windows shortened to 64 samples |
| C030 | "NPU v2 ... automatic W8A8 escalation under an energy budget" | FS:24, TE:102-103 | func | `vmm_adaptive_demo` / SIM | W rerun: 8 inputs, one exit layer |
| C031 | "Six/seven modules run unchanged on LiteX, which shows that the interfaces hold" | PM:31-32 | func | L2:340 | W: separate SDK target exists; see C004 |
| C032 | "USB 2.0 host", "256MB SDRAM", SD, Ethernet, camera as slaves; "Every module. Every wire. Every address" | AX:129-135, AX:4, AX:535, AD:5, AD:140, AD:352 | compl | none | C by MM:17-30, FS:30-32 (the header note at AX:1 only partly covers it) |
| C033 | "DMEM (512B)" in the linker map | AX:530-533, AD:473 | func | none | C by MM:16 (32 KB) |
| C034 | NPU has "Sigmoid" and "Sparsity Skip" | AD:295 | func | none | C by `rtl/npu_systolic_array.v:14-16` |
| C035 | "MUL is 1-cycle. DIV is 32 cycles" | AX:287 | perf | none | W: not checked here (CPU lead) |
| C036 | "Full Arduino/ESP32-grade SDK", "end-to-end 1000x elevate" | V12:5, V12:47 | compl | none | N; also a Hindi document in an English-only set |
| C037 | "24 real bugs" found and fixed | V12:20, RF:10-37 | func | RF table | S (24 rows); fixes themselves not re-verified |
| C038 | "RTL lint clean" with waivers | RF:54, AS:49, N1:44, V12:69-70 | func | lint scripts | W rerun: `UNUSEDSIGNAL`, `UNUSEDPARAM`, `PINCONNECTEMPTY` waived globally |
| C039 | "verified against RTL ... single source of truth" (memory map) | MM:1-5, FS:59 | compl | `soc_smoke` T8 / SIM | W rerun |
| C040 | "Zephyr support", "It works like an Arduino" | LR:6, LR:98, LR:210-214, L2:346 | func | build script | W: hello_world built once, "not re-verified" |
| C041 | "All 21 whole-model and 115 layer results bit-exact" | PS:35, L2:32, L2:343, P3:35, P3:161-162 | func | `coupling_results.csv` (115 PASS), `cwru_results.csv` (21 PASS) / SIM | S (v0.4 kernels, 3 windows) |
| C042 | dot4 study: 76/76 bit-exact | L1:9-11, GV:36, V12:50 | func | `litex/sim/results.csv` / SIM | S |
| C043 | "Board measurement kit ready" (INA226) | FS:35, R:209, EM:3-6 | func | `tools/energy`, simulated sensor / SIM | W: "ready" is untested hardware; I2C pins from memory (TE:141) |
| C044 | LiteX SoC generated for DE2-115 and Arty | L2:344-345, R:73, P3:225 | func | project generation | W: never compiled by a vendor tool; R:73 lists them as platforms without saying so |
| C045 | "The platform is open and reproducible with one command per table" | P3:41-43, P3:228-230, P3:250 | compl | scripts in `litex/sim` | C: with the v0.5 kernels in the tree the commands no longer give the printed numbers (L2:4-9) |
| C046 | "Every number carries its evidence level" | P1:49-50, P2:4, TH:6 | compl | tags | W: P1 abstract calls GR data post-layout (lead 7); P2 abstract "Post-layout (SKY130, estimated RC)" is GR |
| C047 | "Real 1-D bearing-fault CNN", "real datasets" | PS:17-18, R:207, P1:28, P2:45 | acc | CWRU, Speech Commands | S, with the note that noisy and hard splits are synthetic noise added to CWRU (VR:5) |
| C048 | "24 pins", 8x2 tiles, submission package ready | PM:29, AS:19, AS:276-298 | compl | `asic/tt_submission` | W: top not renamed, author empty, GDS action never run (AS:296-307) |

### 6.2 Performance

| id | quote (short) | locations | evidence / level | status |
|---|---|---|---|---|
| C049 | FIR 64 taps: 365,773 -> 44,232, "8.3x" | R:87, SN:74 | `run_cookbook.sh` / SIM | W rerun: no log stored; naive -O2 loop |
| C050 | CNN layer: 960,478 -> 120,321, "8.0x" | R:88, SN:77 | same | W rerun: see lead 11 |
| C051 | covariance 4.2x, matrix product 3.2x, neural layer 1.3x | R:89-91, SN:72-80 | same | W rerun |
| C052 | "13 everyday C jobs run 1.2x to 8.4x faster ... on the 4x4 array" | PS:28, FS:22 | SN:72-84 / SIM | C: the array range is 1.2-8.3x on 11 jobs; one job is 0.9x, the 8.4x one runs in integer C (PS:28 mentions the two exceptions, FS:22 does not) |
| C053 | LiteX: FIR 10.8x, CNN layer 10.1x, matrix product 5.3x | SN:86-87 | hand run / SIM | W: no log, no script that prints them |
| C054 | 8 KB caches raise gains (FIR 10.0x, CNN 10.1x) | SN:89-98, PS:67 | parameter run / SIM | W: no log; that build has no Quartus fit (SN:100-101) |
| C055 | "speed hardly changes" with 8x8 or 16x16 arrays | SN:103-105 | hand run / SIM | W: no log |
| C056 | `#pragma nrv`: 636,933 -> 84,263 cycles etc. | SN:107-108 | `nrv_pragma`, -Os baseline / SIM | W rerun |
| C057 | KWS on the SoC: 14.6 M (C), 8.1 M (array), 0.33 s, "every logit bit-exact" | R:103-104, SN:110-111, KW:40-41 | `kws_speech` / SIM, 4 clips | W rerun; omits that this is the static W4A8 model (89.45 %), not the cascade (`kws_speech/app.mk:5`) |
| C058 | KWS v0.4 kernels: 26.85 M; elsewhere 25.4 M | TE:32, KW:39; SN:110 | SIM | C: two values for the same configuration (one may be a different clip) |
| C059 | legacy NPU 3x slower on KWS (81.07 M) | PS:60, KW:42 | SIM | W: against v0.4 kernels; against v0.5 C it is 5.6x (DER) |
| C060 | legacy NPU "0.73x" of the CPU, 112 of 4,368 cycles are MACs | FS:27, TR:172-174, V12:15, P1:237, P3:220, KW:45, TH:18, GV:34 | `soc_smoke` / SIM | W rerun: newer RTL gives 4,425 and 3,212 cycles (RF:95, RF:114); same ratio |
| C061 | DHT MLP 10.4 k CPU, 30.9 k NPU; early-exit CNN 5.62 M / 15.32 M | FS:23, TE:95-101 | SIM | W rerun |
| C062 | CWRU cascade with NPU v2.1: 3.98 / 8.73 M against 5.37 / 10.64 M cycles | TE:76-77, P2:346-348, P1:235-237 | `tools/energy/examples` logs / SIM | S; v0.4 kernels |
| C063 | "0.20 GOPS @ 25 MHz" peak; older "0.4 GOPS" | FS:26, TR:181, GV:30; GF:14, GF:23 | 4 MAC/cycle / DER | S; GF is wrong (16 MAC/cycle) and marked superseded |
| C064 | `CACHE_SETS=256` makes the vibration CNN 25 % faster | QR:25, TE:112-115, TR:114-116, RF:96 | experiment / SIM | W: "modified copy of the RTL", no log |
| C065 | matvec example: predicted 16,540 / 24,640, "Measured about 18,000 cycles" | PM:38-43 | SN:72 / SIM | W: "Measured" means simulation; "0.7 ms at 25 MHz" never seen on a board |
| C066 | CFU "wins single-use layers by 1.5-4x" | R:122-123, P3:36-37, P3:113, L2:251-253 | `coupling_results.csv` / SIM | C by MV16x64: 1,024 weights, single use, loose wins (2,636 against 2,689, L2:63); true for the FC layers of the three models |
| C067 | DMA bus port "wins re-used convolutions by 1.8-2.2x" | R:123, P3:37-38, P3:115, L2:254-255 | same | W: holds for the 5 wide layers; the 16x15 one goes to the CFU; compute width differs 4 to 1 (lead 4) |
| C068 | "best whole-model speed-up on CWRU is 2.28x" | R:123-124, P3:39-40, L2:157, L2:216 | `cwru_results.csv` / SIM | C for the current tree: 2.17x with v0.5 kernels (L2:5-6) |
| C069 | "caps any accelerator at about 3.3x" | PS:59-60, P3:40-41, P3:192, L2:217 | 3.69/1.10 M / DER | S for v0.4 kernels; v0.5 requantisation is faster, so the cap must be recomputed |
| C070 | "deciding variable is weight re-use, not layer size" | P3:35-36, P3:112, P3:248, L2:251, PS:59 | 13 layers / SIM | W: the 256x256 single-use case flips on size (L2:262), and the rule has two size terms |
| C071 | "within 3 % of a per-layer oracle"; 1.59x, 2.16x over all-tight | P3:38-39, P3:128-130, L2:274-276 | LT Table 3 / SIM | W: rule calibrated on these layers (lead 5); fails on INT4 (1.55x against 2.13x, L2:166-167) |
| C072 | "loose coupling never wins without weight residency or DMA" | P3:38, P3:117, L2:258 | Table 1 / SIM | S for the 13 workloads |
| C073 | loose path retires 2.2-2.9x (elsewhere 2.2-4x) fewer instructions | P3:116, P3:236, L2:256, L2:290 | Table 5 / SIM | S (two ranges for different backends) |
| C074 | hybrid dispatch costs 250-310 cycles per call, "suspect I-cache" | P3:203-206, L2:234-242 | SIM | S for the number; cause marked unverified |
| C075 | INT4: loose wins every re-used matrix by 1.4-2.2x | P3:197-199, L2:231 | L2:193-196 / SIM | S |
| C076 | dot4: tight adds 1.11-1.39x over MMIO; "7.11x" | L1:42-56, L1:79-84, V12:50, GV:36 | `results.csv` / SIM | S; best case, 1-cycle bus |
| C077 | registered CFU response beats combinational by 8 % | L1:64-69, GV:36 | `results.csv` / SIM | S for cycles; "better for Fmax" is N (no fit) |
| C078 | the 4x4 AXI NPU is slower than unrolled C (0.99x) | L1:94-95 | `results.csv` / SIM | S |
| C079 | "in this setup tight coupling is cheaper and faster" | L1:102-106 | YE + SIM | W: contradicted for re-used layers by L2 |

### 6.3 Area, timing, implementation

| id | quote (short) | locations | evidence / level | status |
|---|---|---|---|---|
| C080 | legacy SoC 16,089 LEs, 57.0 MHz, 50 MHz with +2.46 ns | R:110, QR:18, QR:24, BS:158, P1:316 | table only / QF | W: no Quartus report in the repository; built before the MRET fix |
| C081 | NPU v2.1 build 23,402 LEs, 42.0 MHz, 25 MHz | R:111, QR:19, BS:159, P1:296, P1:317, P2 README:54 | table only / QF | W, as above |
| C082 | runs 1-4 (15,186 LEs, 52.37 MHz, ...) | QR:13-16, FS:33-34, TR:17-19, AR:17-19, BS:153-156, V12:74-77, P1:313-315, P3:218-219, L2:356-357 | table only / QF | W, as above |
| C083 | "FPGA fit and timing: Measured in Quartus" | R:206, FS:33-34, QR:1, TR:5, AR:5, BS:142 | QF | W: "measured" is a tool result; no bitstream has run |
| C084 | "v2.1 with PIPE_RECOMB has not been compiled in Quartus yet" | TR:12-13, TR:24, AR:12-13, BS:164-165, FS:34, TE:137-138, N1:295 | - | C by QR:19 (run 7) |
| C085 | "50 MHz is an officially supported clock" | QR:24, BS:161, TR:21, FS:34 | STA slack / QF | W: no board run; +1.7 to +2.5 ns margin |
| C086 | original V1: 84,620 LEs, -19.5 ns at 50 MHz | QR:21, BS:56, GV:30, GF:19, V12:16 | none stored / QF | W: no report in the tree |
| C087 | first compile 527,079 LEs, no fit; fixed by RAM inference | RF:113, TR:7-9, AR:7-9, FS:33, V12:72 | none stored / QF | W |
| C088 | WFI + PMU adds "only +855 LEs" | QR:26 | runs 1, 5 / QF, DER | S (16,041 - 15,186), as good as C080 |
| C089 | caches to block RAM: 24,827 -> 5,393 flip-flops, 138,579 -> 57,433 cells | FS:19, TE:124-125, TR:106-107, AR:69-70, RF:95, V12:26, GV:30 | `docs/reports/yosys_*` / YE | S |
| C090 | NPU 64,524 -> 12,734 cells; SoC -40 % cells | AR:56, AR:111-113, V12:21 | `docs/reports` / YE | S |
| C091 | v2.0 slice "full RTL-to-GDS with 0 DRC and 0 LVS errors" | R:117, PS:34, V12:51, GV:40, AS:167, AS:171 | `sky130_adaptive_50/metrics.json` / PL | S for DRC and LVS |
| C092 | "v2.0 full sign-off" | PS:34 | same | C: slow corner -11.96 ns with 266 failing endpoints at nom-ss, 1 antenna net, 2,632 slew violations at nom-ss (metrics.json) |
| C093 | "about 60 MHz typical" | R:117, V12:51, AS:113, AS:458, AS:472, GV:40 | +3.45 ns at tt / PL | S; README omits about 31 MHz at the slow corner |
| C094 | v2.1b slack "-5.13 ns to -0.52 ns", tt +8.90 ns, about 90 MHz | R:119-120, PS:34, AS:131-136, AS:306 | text only / GR | N: `asic/results/tt_v21_50` holds only the older v2.1 (-5.14 ns); no v2.1b report stored |
| C095 | v2.1: 75 / 40 / 124 MHz (tt/ss/ff) | P2:180, AS:113-115 | `sta_postgrt_est_20ns.rpt` / GR | S; P2 is one RTL version behind v2.1b |
| C096 | detailed routing "0 DRC violations in its first pass" | P2:167, AS:59, AS:166 | `drt_pass1_violations.txt` | S; antenna repair with 127 nets left was stopped (AS:60) |
| C097 | adaptive area +20.9 % (236,644 against 195,809 um2) | P1:160, AS:420, GV:40 | `summary.json` / PL | S; includes counters the baseline lacks |
| C098 | "417 extra flip-flops", +65 % clock power | P1:158-159, AS:419, AS:571, GV:40 | `synth_stat.rpt`, `power_vcd.json` / PL | S as numbers; attributed to precision scaling although five 32-bit counters are included |
| C099 | adaptive core +32.8 % GE (N=4), +21.4 % (N=8) | N0:89-92, N0:110-116, GV:38 | `run_synth.sh` / YE | W rerun: flow uncertainty of 10 points stated |
| C100 | "the BP mode costs no measurable area" | P2:145-147, N1:130, AS:90 | core GE 24,798 against 25,267 / YE | C at accelerator level: wrapper +10.4 % to +25.4 % (N1:152-153), +3.4 k LEs (QR:24) |
| C101 | logic depth 64 -> 34; "raises core Fmax from 36 to 75 MHz" | N1:118, N1:133-135, P1 README:29; P1:297 | `ltp` / YE; none for 36 | N for "36": no source in the tree, AS:113 gives 60 -> 75; the depth numbers are W rerun |
| C102 | "Adding precision scaling adds 4,846 LEs ... lowers Fmax by 19 %" | P1:294-295, TR:25 | runs 1, 3 / QF | C as attribution (lead 8) |
| C103 | idle power 4.07 -> 2.03 mW, "halves idle power" | P1:47, P1:172, P1:333, P2:181, P2:206, AS:248 | two JSON files / PL against GR | W: different stage, and v2.1 also drops the counters (AS:33-34) |
| C104 | spatial utilisation 94-100 % of the 4x4 array | P1:231-234 | layer shapes / DER | S (formula rechecked) |
| C105 | nrv_soc 14,180 LUT6, 52 DSP, 24.5 BRAM36; "18-26 k LEs" | P3:222, L2:359, L2:380-384 | Yosys / YE, projection | W, correctly labelled as estimates |

### 6.4 Energy and power

| id | quote (short) | locations | evidence / level | status |
|---|---|---|---|---|
| C106 | "W4A8 costs 0.66x the energy per MAC of W8A8" | R:118, P1:41, P1:157, AS:564, GV:40, V12:51 | `power_vcd.json` (8.96, 13.54) / PL | S against the INT8-only chip (README omits that); 0.53x on the same chip |
| C107 | same core in W8A8 costs +24 % | P1:42, P1:158, AS:568, N1:269, GV:40 | same / PL | S as a number; cause confounded (C098) |
| C108 | precision scaling pays above f\* = 42 % (72 % above idle) | PS:58, P1:42-43, P1:170-175, P1:347-348 | DER of PL | S (arithmetic rechecked) |
| C109 | "lowers the precision break-even to about 12 %" | P1:48, P1:173, P1:189, P1:348 | GR against PL / DER | N: no v2.1 baseline (lead 7) |
| C110 | zero-skip saves "only 1-6 %" | PS:58, P1:46, P1:205-206, P1:350, AS:575, GV:40 | `power_vcd.json` / PL | S; glitch power not modelled, so a lower bound (P1:210) |
| C111 | gate-level toggles 0.84x at 80 % sparsity; tile skip 0.59x | P1:215-222, N0:192, N0:260 | gate level / MD | W rerun |
| C112 | W4A8 0.52-0.57x per inference, 0.35x at 80 % | N0:274-275, GV:38 | MD | W: stated as an estimate |
| C113 | break-even p\* 0.45-0.47 -> 0.80-0.83 | PS:41, P2:197, N1:199-209 | MD | W rerun |
| C114 | post-layout p\* 0.47 -> 0.92 | PS:41, P2:43-45, P2:202-203, P2:355-356, P2:374, AS:227 | `energy_postgrt_est.json` / GR | S as numbers; "post-layout" is wrong (GR). Against the INT8-only chip 0.82, above idle 0.20-0.29 (abstract omits) |
| C115 | KWS cascade 0.73x and 0.80x of INT8 MAC energy | R:99-100, PS:51, P2:335-339, KW:11-12, KR:25, KR:42 | JSON / GR x MACs | W: own-chip reference (lead 1), buffer traffic excluded; R:79-80 says post-layout, the numbers are GR |
| C116 | CWRU small: INT8 accuracy at 0.87 +- 0.06x against 0.92x | R:125-127, PS:53-55, P2:281-284, MS:48, MS:51 | `results_small*.json` / PL x MACs | W: leads 1 and 2; best threshold per seed read on the test split; within noise |
| C117 | "saves energy against tuned static mixed precision (8 % ...)" | P2:47-49, FT:59-61 | one seed | C by its own 3-seed table (0.868 against 0.921 = 6 %) |
| C118 | "the larger model shows no such gain" | R:127, PS:55 | MS:14 | S |
| C119 | reuse saves 2-10 % over recompute, 1-3 % more with per-layer reuse | P2:298-301, FT:64-68 | FR sweeps / PL x MACs | S |
| C120 | shift: cascade "keeps INT8 accuracy (+0.01 pp at 0.89x)" while the static mix loses 0.41-0.60 pp | PS:55-57, P2:288-296 | MS:66-69 | C as "without tuning" (lead 9) |
| C121 | CWRU INT4 0.66x, mix 0.93x, INT8 1.25x of the INT8-only core | P1:44, P1:252-255, P1:264-267 | FR static table / PL x MACs | S |
| C122 | measured sparsity 36.2 % / 34.0 %; re-weighted 5.99 / 7.52 / 5.63 / 3.98 uJ | P1:272-280 | `layer_sparsity_results.json` / ML, DER | S |
| C123 | PowerPlay totals 253.5 to 328.7 mW | FS:35, QR:13-19, P1:313-317 and copies | table only / QV | W: vectorless, no report; labelled correctly |
| C124 | observer effect: 123 against 579 uJ | EM:89-93 | `sim_power_monitor.log` / SIM of a sensor model | W: a model of a model, not a measurement |
| C125 | "on an ASIC ... is where the WFI/PMU and the cascade pay off" | EM:110-112 | none | N |

### 6.5 Accuracy

| id | quote (short) | locations | evidence / level | status |
|---|---|---|---|---|
| C126 | DS-CNN-64 94.06 % and DS-CNN-32 92.53 % INT8, W4A8 93.16 / 89.45 % | R:99-100, PS:32, KW:7-8, KR:9-10, P2:332-333 | JSON / ML | S; one training seed (not stated in README) |
| C127 | "5,688 official test clips" | R:95, PS:32, KW:3, KR:5, P2:331 | `run_kws_pc.py:164-182` | C (lead 10) |
| C128 | cascade 94.03 % and 92.40 % at 11.7 / 13.7 % escalation | R:99-100, R:102, PS:50-51, KW:11-12, P2:335-338 | JSON / ML | S on a random 3,000-clip subset; README heads the column with 5,688; INT8 on the same subset is not reported |
| C129 | "KWS therefore exhibits an actual accuracy-energy gain" | P2:339-340, PS:50 | same | W: no static mixed baseline and no paired test (P2:341 says so) |
| C130 | CWRU: INT4 matches INT8 on clean and noisy; hard 86.82 / 84.09 % INT8 | PS:53, P1:264-270, P2:246-248, P2:280-282, VR:13-18, MS:5-6, MS:42-43 | JSON, 3 seeds / ML | S; same bearings in train and test (VR:5), no cross-bearing test |
| C131 | escalation rises from 1-4 % to 37 % with noise | P2:303-304, FT:74-75 | FR | S, one seed |
| C132 | "recovers INT8 accuracy, which a static INT4 deployment cannot do" | P2:357-358 | MS | W: base never reaches it (0/3) |
| C133 | synthetic data: 72.9 % and early-exit sweep | VS:14-46, GV:42 | training script / ML | S, superseded by CWRU |

### 6.6 Novelty and research statements

| id | quote (short) | locations | status |
|---|---|---|---|
| C134 | contribution "lies in the early-exit and escalation scheme, in the C layer, and in ... one repository" | PM:54-57, R:44 | W: needs the new literature check |
| C135 | "No paper found combines a hardware margin gate, an energy-state input, nested weights with partial-sum reuse, 1D time series and measured energy" | GV:3, GV:54, GV:65, P2 README:13-17 | W: search of 18-19 Dec 2026 with 20 open items; "measured energy" does not exist yet here either |
| C136 | "MLPerf Tiny has no open RISC-V hardware entry"; benchmarks "exist only for closed commercial parts"; no same-datapath coupling study | P3:51-59, GV:198-212, GV:123-141 | W: two key papers unread (GV:306-307) |
| C137 | "Ibrahim et al. explicitly leave real workloads to future work"; tiny-array break-even is open | P1:60-67, GV:105-117, GV:145-159 | W: MaskPE read as abstract only; must read before P1 |
| C138 | libnrv: one planner for products, filters, layers on a microcontroller-class array; declines when C is faster | RL:25-28 | W: "short search, not a systematic review" (RL:3) |

Withdrawn claims (25.6 GOPS, 94.2 %, 657.9x, <420 mW) appear only as withdrawn (FS:39, V12:14, TH:7-9, GV:30, GF:19). FACT.
Not graded: statements about other groups' work in GV and GF, and dated plans. GV and GF also contain statements about this project that are now stale (no Quartus compile, CWRU blocked, RTL 15/15, SDK 12/12: GV:30, GV:42).

## 7. The three papers

| | P1 | P2 (flagship) | P3 |
|---|---|---|---|
| Core claim as written | On a 4x4 INT8 array precision scaling pays only if at least 42 % of the MACs run at 4 bits; zero gating returns 1-6 % (P1:40-49) | Escalation adds only the low nibble, exact at 1.0x storage; break-even 0.47 -> 0.92; a robustness feature, not a general energy saving (P2:38-50, 352-363) | For one NPU design with two ports, weight re-use decides the coupling; CPU work caps the gain at 3.3x (P3:35-43) |
| Venue and date as written | AICAS 2027, 13 Apr 2027 ("verified"); fallback APCCAS 2027, 27 Apr 2027 | ISCAS 2028, about mid Oct 2027 (unverified); alternative DATE 2028 | tinyML Symposium or CARRV (unverified); VLSID 2028, about Aug 2027 (unverified). README names only VLSID |
| Exists and supported | Tables II, IV, V (V without reports), sparsity study, 3 seeds | proof, RTL checks, Table II (GR), Table III (3 seeds), KWS sweep | Tables I to III from CSV (v0.4 kernels) |
| Sections with TODO marks | §IV (glitch power, :211), §VI/Table V (board energy, :300), §VII (glitch :342, N=8 :343, v2.1 sign-off :344). Table II and III v2.1 columns are GR values to be replaced | §VI only: board energy per decision :366, MIMII or ToyADMOS :367, software-gated baseline :368, v2.1 sign-off and INT8-only baseline :369, silicon :370. Table I and II must be replaced after sign-off | §IV I-cache counter :207; §V LiteX fit :225; §VII board run :240, energy :241, SDRAM :242, MLPerf Tiny models :243, native BP job :244, optional X-HEEP :245 |
| Open, no board needed | v2.1 INT8-only baseline hardening, routed v2.1, glitch-aware power, N=8, Quartus with `ADAPTIVE=0` | static mixed baseline + paired test for KWS (script on another branch), hardware-gated run, thresholds chosen on validation data, comparison with the two-model cascade in the text, second dataset, ratios against an INT8-only core | equal compute width, rerun on v0.5 kernels averaged over link orders, INT4 policy fix, held-out layers for the rule, Quartus and Vivado fit |
| Needs the board | energy W8A8 / W4A8 / zero-skip above idle | energy per decision; software against hardware gate | coupling_bench with SDRAM, energy with WFI, Fmax in use |
| Needs silicon | - | BENCH hi / lo / W8A8 on the TT chip | - |

Phase 1 literature checks (web needed), by priority: (1) P2: hardware confidence gate + energy input + partial-sum reuse, and the full text and authors of the Springer 2026 cascade paper;
(2) P1: MaskPE full text (activation gating? array size?) and precision-scalable arrays on real tiny layers (ZigZag/Stream); (3) P3: Dolmeta CF'25 full paper, ACM 10.1145/3815187, open RISC-V entries in
MLPerf Tiny; (4) libnrv: systematic search before any "first"; (5) call-for-papers dates of all three venues.
