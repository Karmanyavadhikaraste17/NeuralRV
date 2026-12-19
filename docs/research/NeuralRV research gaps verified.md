# Measure first: NeuralRV's eight gaps, verified

**Bottom line (status 19 December 2026).** None of NeuralRV's eight candidate research gaps is wide open any more, and only three still support a paper: **Gap 1** (confidence- and energy-gated precision escalation), **Gap 5** (whether precision scaling pays off on a tiny array with real workloads) and **Gap 8** (an open, measured FPGA RISC-V + NPU baseline). Each survives only as a **narrowly worded, measured** claim. A careful two-round literature check found that 2026 papers took a slice of almost every idea. MaskPE (Nov 2026) took weight-zero clock gating in systolic arrays. POLARON, SLICE-CiM, "Precision on Demand" and the DATE 2026 bit-shareable paper each took one piece of runtime precision switching. A 2026 Springer journal article found that a confidence-gated cascade **does not beat the best static mixed-precision configuration**. Multi-exit networks on GAP9 already have measured energy, and TinyVers, Chameleon and Vega cover most of the "one accelerator for always-on and full inference" story. The recommended flagship thesis is therefore one tiny 4x4/8x8 INT8 array that combines **Gap 1 + Gap 3 + Gap 5**. It has three features no paper found combines: **nibble-plane (MSB-shared) weights**, so escalating from INT4 to INT8 adds only the low-nibble partial sums instead of recomputing; an **energy-state input**; and a hardware exit (Gap 2). It must be measured on real 1D sensor data against a **tuned static mixed-precision baseline**. Gap 4 + Gap 8 form a second paper on the open platform, and Gaps 6 and 7 are stretch goals. NeuralRV already has unusually strong *simulated and post-layout* evidence: bit-exact RTL, a VexRiscv/LiteX coupling benchmark, and a SKY130 RTL-to-GDS run of the adaptive slice that is clean of DRC and LVS errors. **Nothing has yet been measured on a board or on silicon**, and the early-exit accuracy numbers come from **synthetic** vibration data. Closing those two holes in Q1 2027 comes before any novelty claim.

> **How to read this report.** It is self-contained, so you can carry it to another PC or paste it into another AI assistant. Each verdict carries a date: "as of Dec 2026" means as of the literature checks of 18–19 Dec 2026. **Read level** says how much of a prior work was actually read: *full* (full text), *abstract* (abs page or abstract only), or *title* (title or snippet only). Tags on project numbers: **[Sim]** = cycle-accurate RTL simulation; **[Post-layout est.]** = open-source SKY130 post-route analysis; **[Model est.]** = activity counts × a literature energy table; **[Synthetic data]** = trained and tested on generated, not real, sensor data. **[Inference]** marks this report's own reasoning. **[Unverified]** marks a date or fact taken from a prior-year pattern or an unread page. Repo evidence is cited as "NeuralRV repo, <file>".

---

## 1. Eight gaps, one table: three survive as papers, two are folded in, three are stretch or closed

Key terms used throughout. A **VMM** (vector-matrix multiply unit) is the small NPU array that computes y = W·x. **W8A8** means 8-bit weights and 8-bit activations, and **W4A8** means 4-bit weights and 8-bit activations. **Zero-gating** stops the multiplier or clock when an operand is zero. **Operand isolation** freezes the multiplier inputs so they do not toggle. **Coupling** describes how the accelerator talks to the CPU: **tight** means a custom instruction, as in a CFU (Custom Function Unit) or the CV-X-IF eXtension Interface; **loose** means memory-mapped registers (**MMIO**) and **DMA**. **MLPerf Tiny** is the standard tinyML benchmark suite.

| # | Gap (one line) | Verdict, 19 Dec 2026 | Why it moved | Role in thesis |
|---|---|---|---|---|
| 1 | Runtime INT4→INT8 precision escalation of a tiny VMM, gated in hardware by output confidence *and* an energy-state input, on 1D time series, measured | **PARTIALLY OPEN, bar raised** | Springer 2026 negative result; POLARON is per-layer offline; Precision on Demand is software/LLM only | **Flagship core** |
| 2 | Hardware early exit (exit comparator halts DMA and gates the NPU clock) | **MOSTLY CLOSED** as a standalone idea | Crupi et al. measured GAP9 multi-exit energy; time-series early exit exists | Folded into Gap 1 as the "exit" action |
| 3 | Measured zero-gating break-even at 4x4/8x8 scale under real activation sparsity | **PARTIALLY OPEN, narrowed** | MaskPE takes weight-zero gating in systolic arrays; MDPI/IJCRT 2026 have FPGA estimates | Flagship efficiency study |
| 4 | Loose vs tight coupling of the *same* INT8 datapath on the *same* core, with energy, on tinyML | **PARTIALLY OPEN** | Dolmeta 2025 did it for crypto, without energy; TRETS 2026 is instruction-only | Platform paper (with Gap 8) |
| 5 | Precision-scalable (INT8/4/2) vs fixed INT8 energy per inference on real, under-utilized tinyML layers at tiny array size | **PARTIALLY OPEN** (unchanged) | Benchmarks assume ideal workloads; TinyVers scales precision only on a synthetic layer | Flagship efficiency study |
| 6 | On-device per-machine personalization reusing a tiny NPU, integer-only, measured energy per update | **PARTIALLY OPEN** (narrow angle only) | Chameleon (JSSC) and ROHM ML63Q2500 close the generic claim | Stretch |
| 7 | One shared NPU for the always-on wake-up model *and* the full model, confidence-gated cascade | **PARTIALLY OPEN, leaning CLOSED** | TinyVers, Chameleon, ATM-Net, Vocell; patent US 11664012 | Stretch / demo only |
| 8 | Open, reproducible FPGA RISC-V + NPU baseline with MLPerf-Tiny-style measured energy | **PARTIALLY OPEN, leaning OPEN** | The memory-wall benchmark covers only 10 commercial devices; no open FPGA entry in MLPerf Tiny v1.3/v1.4 | Platform paper (with Gap 4) |

Sources for every verdict are in the gap sections below. Taken together, the table says that **no single mechanism is new**. What remains publishable is a *combination* (hardware + energy-aware + time-series + reuse + measured) and *measurement quality* (board and post-layout numbers on real layers). The project's strategy should be built around those two strengths, not around a claim to have invented a mechanism.

---

## 2. NeuralRV already has bit-exact RTL and post-layout data, but no board or silicon measurement

The December 2026 audit reset the project to evidence it can defend. Earlier claims of 25.6 GOPS, 94.2% MAC utilization and <420 mW were **withdrawn** because they described a 16x16 design that was never built. The real NPU is a **4x4 INT8 weight-stationary array, 4 MAC/cycle**, giving 0.20 GOPS peak at 25 MHz (NeuralRV repo, README.md). The current DE2-115 top level **has not been compiled in Quartus**. The last fit, of an older top level, used 84,620 LEs and missed timing at 50 MHz by 19.5 ns, and **power has never been measured** (NeuralRV repo, README.md; docs/TIMING_REPORT.md). Area figures are Yosys generic cells, not Cyclone IV LEs. After moving the caches to block RAM, the SoC shrank from 138,579 to 57,433 generic cells and from 24,827 to 5,393 flip-flops (NeuralRV repo, docs/AREA_REPORT.md; TESTING.md). All test suites pass in simulation: RTL 15/15, SDK 12/12 C programs on the full SoC, NPU v2 25/25 under both Icarus and Verilator, plus bit-exact compiler checks (NeuralRV repo, TESTING.md).

The evidence that matters for the gaps falls into five groups.

**The legacy NPU loses to the CPU because data movement dominates [Sim].** A 16x16 INT8 GEMV takes 3,174 cycles in RV32IM software and 4,368 cycles through the NPU over MMIO (0.73x). Only **112 of the 4,368 cycles** are MAC cycles (NeuralRV repo, docs/TIMING_REPORT.md). The bearing-fault CNN runs 2.7x slower with the legacy NPU than on the CPU alone (NeuralRV repo, TESTING.md). This failure is useful: it is first-hand evidence of the memory wall that the 2026 benchmark literature now emphasizes.

**First Gap 4 data, loose vs tight coupling of one identical dot-product datapath on VexRiscv/LiteX [Sim].** All three variants use the same `nrv_dot4_core` RTL, and 76/76 results are bit-exact. The loose MMIO version already reaches **4.5–5.1x over software**. The tight CFU adds only **1.11–1.39x** on top, about 7x in total. The tight advantage shrinks as the working set outgrows the 4 KiB D-cache: 1.39x at 16x64, 1.21x at 256x256. Software scheduling (hoisting loads before the custom instruction) is worth 1.76x by itself, and a registered CFU response beats a combinational one by about 8%. The CFU hook costs +61 LUT4 and +9 FF. The MMIO wrapper costs +78 LUT4 and +32 FF more than the CFU wrapper. **No energy was measured**, the run used on-chip RAM rather than SDRAM, and the MMIO slave is a best case with a 1-cycle ack (NeuralRV repo, litex/RESULTS.md).

**The adaptive VMM (NPU v2) model energy [Model est.].** Synthesizing the N=4 adaptive core costs **+32.8% gate equivalents** (+21.4% at N=8) over an INT8-only baseline. Activity read back from the RTL counters, priced with a Horowitz 45 nm table, puts W4A8 at **0.52–0.57x** of dense W8A8 energy per exit-layer inference at 0–50% sparsity, and 0.35x at 80%. Most of that saving is weight-SRAM traffic, not cheaper multipliers. Half-width operation is *worse* (1.06–1.15x), because it needs more passes. The confidence cascade as built today **re-runs a full W8A8 pass** when it escalates and stores a separate W4 copy. That gives a break-even escalation rate of **p\* ≈ 0.43** and a 1.5x weight footprint (NeuralRV repo, sim/npu_v2/RESULTS.md). This one design choice is exactly what the 2026 negative result punishes; Section 3.1 turns it into the core novelty.

**SKY130 RTL-to-GDS of the adaptive slice [Post-layout est.].** The slice holds the N=4 core, a multi-cycle requantizer, the confidence unit and an on-chip BENCH generator. It routes with **0 Magic DRC and 0 Netgen LVS errors** in a Tiny Tapeout **8x2 (16-tile)** footprint at 84.9% utilization. Its post-layout std-cell area is **236,644 µm² vs 195,809 µm²** for the INT8-only baseline, a 20.9% overhead. It runs at **≈60 MHz** at the typical corner and ≈31 MHz at the slow corner. VCD-annotated OpenROAD power at 50 MHz and 1.8 V gives **13.54 pJ/MAC** for the baseline W8A8 at 0% sparsity. For the adaptive design it gives **16.85 pJ/MAC in W8A8 (+24%)** and **8.96 pJ/MAC in W4A8 (0.66x of baseline)**. Zero-skip with operand isolation gains only 1–6% over the same core with zero-skip off. The power came from unit-delay simulation, so glitch power is not captured. Vectorless power ranked the two designs in the **wrong order**, so it must not be used. When an MCU drives the slice byte by byte, the array is busy less than 2% of cycles and chip-level energy is about 700 pJ/MAC (NeuralRV repo, asic/README.md). A GF180 run reached only the global-route stage: about 3.5x the area and ≈37 MHz (NeuralRV repo, asic/README.md).

**Early-exit sweep [Synthetic data].** The bearing-fault 1D-CNN has 7,380 parameters and 487,552 MACs. It reaches **72.9% INT8 accuracy on synthetic data** (the CWRU download was blocked). Its INT4 exit head after block 1 costs 12.6% of the MACs. At an INT8 margin threshold of 8, 50% of windows exit with 67.95% overall accuracy and a 43.7% MAC saving. At threshold 24, 8.9% exit with 72.45% accuracy (NeuralRV repo, models/vibration/RESULTS.md). The repo itself warns that exit fractions will differ on real CWRU or field data. The exit-enabled CNN runs bit-exact on the full SoC: 5.62 M cycles when the exit is taken and 15.32 M for the full network on the CPU [Sim] (NeuralRV repo, TESTING.md).

The pattern is clear. The project has done the hard engineering that most student papers skip: bit-exact golden models, post-layout power from real activity, and an honest list of what is wrong. The missing step is the one reviewers check first: **real data and real power**.

---

## 3. Gap-by-gap verdicts, prior work to beat and step-by-step roadmaps

### 3.1 Gap 1: confidence- and energy-gated precision escalation is open only with partial-sum reuse

**Definition.** A hardware controller that runs a cheap INT4 (or half-array) pass and reads the output's top-1 minus top-2 margin together with an energy-state register (battery or supercapacitor level). It then decides **exit / escalate to INT8 / skip**, on 1D time-series inference on a tiny VMM, with measured energy.

**Verdict: PARTIALLY OPEN, bar raised (as of 19 Dec 2026).** No paper found combines a hardware margin gate, an energy-state input, nested INT4/INT8 weights with partial-sum reuse, 1D time series and measured energy; the table below shows which piece each closest work lacks. Every individual piece is published.

| Closest prior work | What they did | What they did NOT do | Read level |
|---|---|---|---|
| Khan, Logesh L, Misri, "Precision on Demand: Escalating Weight Bits at Uncertain Decoding Steps in a Small Local Model", arXiv 2611.14418, Nov 2026 ([arXiv](https://arxiv.org/abs/2611.14418)) | Decode 8-bit weights at top 4 bits; escalate to 8 bits on entropy or top-2 margin. Margin gate catches 94% of argmax flips at 15% escalation | Software only, LLM (Qwen3-0.6B, GSM8K), cost = weight bytes, **no energy or latency**; live accuracy gain not statistically significant | Full (round 1), abstract re-checked; affiliation not reconfirmed |
| Bezaitis, Umuroglu, Liu, Själander (NTNU), "Towards Bit-Shareable Inference on Microcontrollers", DATE 2026 ([PDF](https://past.date-conference.com/proceedings-archive/2026/DATA/201.pdf)) | Switchable-precision nets whose narrow weights are the MSBs of the stored weight (BitSIM, PolyQAT), on an XpulpNN RISC-V MCU | **No switching policy or trigger**, no energy measurement (cycles only), images only (ResNet-8/CIFAR), no partial-sum reuse | Full |
| Lokhande, Vishvakarma, "POLARON", arXiv 2506.08785, Jun 2025 ([arXiv](https://arxiv.org/html/2506.08785v1)) | Runtime-configurable precision accelerator; precision chosen **per layer from offline QAT sensitivity** | No per-input, confidence or energy signal; early exit only mentioned as future work; FPGA/28 nm synthesis estimates | Full |
| Sharma, Khan, Vishvakarma (IIT Indore), "SLICE-CiM", arXiv 2610.37601, Oct 2026 ([arXiv](https://arxiv.org/abs/2610.37601)) | 65 nm digital SRAM CIM; MSB-first bit-serial early termination when the accumulator magnitude exceeds a threshold; 31.35→454.91 TOPS/W | Decision from **accumulator magnitude, not output confidence**; no energy-state input; images only | Full (round 1), abstract re-checked |
| Springer journal article, 2026, DOI 10.1007/s44443-026-01526-4 (title, authors and journal **not visible** on fetched page) ([Springer](https://link.springer.com/article/10.1007/s44443-026-01526-4)) | Input-adaptive cascade: cheap approximate configuration first, escalate low-confidence inputs. **Finds the cascade does not beat the best static mixed-precision configuration** | Software simulation (NumPy/JAX) with an analytical 45 nm per-MAC model; images; escalation charged as full recompute | Abstract and partial body; metadata missing |
| Zygarde (IMWUT 2020), FreeML (EWSN 2024), HANNA and related intermittent-power works ([ACM](https://dl.acm.org/doi/10.1145/3411808); [EWSN](https://ewsn.org/file-repository/ewsn2024/ewsn24-final16.pdf)) | Energy-adaptive inference on batteryless MCUs | Software runtimes adapting depth or execution, not hardware precision escalation | Abstract/title |

**Precise remaining novelty claim (word it this narrowly).** *"A hardware escalation controller for a tiny INT8 VMM that combines an output-confidence margin with an energy-state input and uses nibble-plane (MSB-shared) weights, so escalation from INT4 to INT8 adds only the low-nibble partial sums to the cheap pass's accumulators. On real 1D sensor tasks, with board-measured and post-layout energy, it beats always-INT8, always-INT4, a software-gated policy and a tuned static per-layer mixed-precision baseline on the accuracy–energy Pareto front."* Do not claim "first confidence-gated precision escalation" or "first runtime precision switching".

**Why partial-sum reuse is the heart of the paper [Inference].** The repo's current cascade costs E = E_W4A8 + p·E_W8A8. With p\* ≈ 0.43 it loses whenever more than 43% of inputs escalate (NeuralRV repo, sim/npu_v2/RESULTS.md), which is the same "recompute" accounting that makes the Springer cascade lose. NeuralRV's bit-split multiplier already computes (ΣP_hi << 4) + ΣP_lo (NeuralRV repo, asic/README.md). Suppose the weights are stored as a high-nibble plane and a low-nibble plane. The cheap pass then reads only the high plane, and escalation reads the low plane and *adds* its products to the accumulators that are already holding the high-plane result. An escalated input then costs roughly one W8A8 pass plus a small overhead, not 1.5 passes. The cascade is cheaper than always-INT8 at almost any escalation rate, and the weight footprint drops from 1.5x to 1.0x. Two catches must be tested. The MSB nibble of an INT8 weight is not the best INT4 quantization, so training must follow the bit-shareable (PolyQAT/BitSIM-style) method from DATE 2026. And the low-nibble partial sums of the requantized outputs are not available after requantization, so reuse is per layer: keep the INT32 accumulators of the escalated layer.

**What the repo already provides.** The confidence unit (`nrv_confidence`: top-1/top-2/margin, exit, escalate, budget) is verified with 5,000 decisions per simulator. Automatic hardware escalation is demonstrated in the full SoC ("3 of 8 inputs escalated, then the budget ran out"). The INT4 exit head and its threshold sweep exist [Synthetic data]. W4A8 costs 0.66x pJ/MAC post-layout (NeuralRV repo, sim/npu_v2/RESULTS.md; TESTING.md; asic/README.md). The `BUDGET` register is written by software and decremented per escalation. It is a budget, not yet an ADC-fed energy state (NeuralRV repo, rtl/npu_v2/README.md).

**Roadmap.**

| Step | What to do | Done when |
|---|---|---|
| 1 | Replace synthetic vibration data with **CWRU** (and MIMII or a self-recorded motor) and **Google Speech Commands** (KWS) | Exit/escalation-rate histograms on real data |
| 2 | Train **bit-shareable INT4⊂INT8** models (MSB-nibble shared) following DATE 2026; also train separate best-INT4 and best-INT8 models | Accuracy table: INT8, INT4-from-MSB, best INT4 |
| 3 | Build the **static mixed-precision baseline**: per-layer INT4/INT8 choice by sensitivity (HAWQ-style or POLARON-style), tuned to the same accuracy | This is the published counter-argument; it must appear in every plot |
| 4 | RTL: nibble-plane weight layout plus an "add-LSB-plane" escalation mode reusing the INT32 accumulators; remove the duplicate W4 copy | Bit-exact vs golden; cycle counts for cheap, escalated and exit cases |
| 5 | Energy-state input: a CSR fed by an ADC reading (or emulated supercapacitor voltage) that shifts the margin threshold and the allowed escalation level | Pareto curve that moves with energy state |
| 6 | Baselines: always-INT8, always-INT4, static mixed precision, software-gated policy on the CPU, hardware gate without reuse (the current design), hardware gate with reuse | Ablation table (reuse on/off, energy input on/off, exit on/off) |
| 7 | Measure: FPGA board energy above idle (INA226 on a rail), SKY130 post-layout VCD power, and silicon if the Tiny Tapeout chip returns | µJ per decision at iso-accuracy, with method stated for every number |

**Difficulty:** medium-high. **Time:** 6–8 months part-time. **Venues:** ISCAS 2028 (deadline expected ~mid-Oct 2027 [Unverified]); DATE 2028 (~Sep 2027 [Unverified]); a journal extension with silicon (IEEE TCAS-II brief or IEEE Embedded Systems Letters, rolling). AICAS 2027 (paper deadline **13 Apr 2027**, verified ([IEEE CASS CFP](https://ieee-cas.org/files/ieeecass/2026-11/aicas_apccas_cfp-final.pdf))) is too early for this paper. **Novelty risks:** the IIT Indore (Vishvakarma) group published POLARON and SLICE-CiM in 16 months and is the most likely to publish a confidence-gated follow-up. Three related papers appeared in 2026 alone. If reuse plus energy state still fails to beat static mixed precision on real data, publish that honestly: a measured hardware confirmation of the Springer result is itself a contribution.

### 3.2 Gap 2: hardware early exit is mostly closed, so it becomes the exit action of Gap 1

**Definition.** An exit comparator in hardware that halts DMA and clock-gates the NPU within a few cycles, on an MCU-class RISC-V SoC, measured on 1D data.

**Verdict: MOSTLY CLOSED as a standalone idea (19 Dec 2026).**

| Closest prior work | What they did | What they did NOT do | Read level |
|---|---|---|---|
| Crupi, Lamberti, Giusti, Palossi, "Adaptive AI: Energy Efficient Multi-exit TinyML on Intelligent Vision Systems at the Edge", arXiv 2609.11939, 2026 ([arXiv](https://arxiv.org/abs/2609.11939); [HTML](https://arxiv.org/html/2609.11939v1)) | Multi-exit MobileNetV2 on GAP9; **measured with a Nordic PPK2**: 2.1→1.6 mJ/frame, 313→185 MMAC, 49→35 ms, ~1% accuracy loss | Images only; exit check location (core or NE16) not stated; no hardware exit unit. Metadata anomaly: abs page says submitted 7 Jul 2026 for a 2609 ID; "©2026 IEEE" with no venue | Full |
| Zniber, Symons, Karrakchou, Verhelst, Ghogho, arXiv 2512.04705 ([arXiv](https://arxiv.org/html/2512.04705v2)) | Joint search of exit placement, INT8/INT4 and mapping on a modeled multi-core accelerator (Stream); >50% EDP reduction | Software softmax threshold; modeled, not measured | Full |
| Hussein, Nelson, Bhat, "Sensor-Aware Classifiers…", arXiv 2407.08715 ([arXiv](https://arxiv.org/abs/2407.08715)) | Confidence early exit on **partial time-series windows**; 50–60% energy savings | Software; no accelerator | Abstract |
| Liang, Chao, Chung, *Sensors* 25(15):4867, 2025 ([DOI](https://doi.org/10.3390/s25154867)) | 16 nm early-exit branch CNN ASIC, post-layout 37.56 mW | No dedicated confidence circuit; images; not taped out | Page read |
| "Early Exit as an Energy Strategy for Motor Decoding on Edge Hardware" (authors/venue unknown) ([search hit](https://mail.scholarbro.com/p/500936-early-exit-as-an-energy-strategy-for-motor-decoding-on-edge-hardware)) | Time-series early exit on edge hardware (title) | Unknown | **Unread, must check** |

**Remaining claim.** None standalone. Inside Gap 1, claim only that a **hardware** exit/escalate decision removes the CPU wake-up, interrupt and software-decision overhead, and measure how large that overhead is for a microsecond-scale exit layer. The repo shows one reason this can matter: the NPU v2 exit layer takes 32 accelerator cycles but ~550 CPU cycles once the driver and MMIO are included [Sim] (NeuralRV repo, TESTING.md).

**Repo provides:** the exit flag and margin in hardware, the exit-head CNN [Synthetic data], and the threshold sweep. **Roadmap:** (1) a "halt DMA + gate clock" output from `nrv_confidence`; (2) measure the cycles and energy of the software-decided vs hardware-decided exit; (3) report it as one row of the Gap 1 ablation. **Difficulty:** low. **Time:** ~1 month inside Gap 1. **Risk:** high if pitched alone; an ISSCC/JSSC always-on chip with a hardware cascade may already exist (Xplore unchecked).

### 3.3 Gap 3: zero-gating is old, so only a measured break-even map at tiny scale remains

**Definition.** Measured (board plus post-layout, glitch-aware) savings of operand isolation and clock gating for zero activations and weights on 4x4/8x8 arrays, including detection overhead, plotted as break-even sparsity against array size and gating granularity under real tinyML layer sparsity.

**Verdict: PARTIALLY OPEN, narrowed (19 Dec 2026).**

| Closest prior work | What they did | What they did NOT do | Read level |
|---|---|---|---|
| Chen, Krishna, Emer, Sze, "Eyeriss", JSSC 2017 ([PDF](https://people.csail.mit.edu/emer/media/papers/2017.01.jssc.eyeriss_design.pdf)) | Zero-ifmap data gating in a 168-PE array; 45% PE power saving | Large array; unclear whether 45% is silicon-measured or post-P&R | Full |
| Shih, Mummidi, Elhaissouni, Kundu, "MaskPE: One Mask, Two Roles…", arXiv 2611.26432, Nov 2026 ([arXiv](https://arxiv.org/abs/2611.26432)) | Positional masks place nonzero weights and **clock-gate zero-weight PEs** in a weight-stationary systolic array; 12.5–14.4% execution-energy reduction at 50% sparsity (gate-level sim, LLM projections) | Activation-zero gating (unknown), board measurement, tiny arrays, tinyML layers; array size not stated in abstract | **Abstract only** |
| Gohel, Gundrapally, Choi, *Electronics* 15(11):2492, Jun 2026 ([DOI](https://doi.org/10.3390/electronics15112492)) | Sparsity-aware MAC suppression on ZCU102: 33–42% savings at 10–50% sparsity; +131% LUTs | **Vivado vectorless estimate**, no board power, no break-even | Full |
| Badar, Wankhede, Khanchandani, IJCRT 14(12), 14 Dec 2026 ([IJCRT](https://ijcrt.org/viewpaperforall.php?paper=IJCRT2612366)) | SAIF-annotated single 2-lane INT8 MAC on Artix-7; break-even vs compaction at ~25–35% sparsity | Not an array; zero-delay SAIF (no glitches); no board measurement | Full |
| Open repos (tileflow, sparse-systolic-array, sparse-sa-sky130) ([e.g.](https://github.com/HiteshKumar2805/sparse-sa-sky130)) | Hobby zero-gating systolic arrays, including SKY130 | Not peer-reviewed | Title |

**Remaining claim.** *"Measured break-even maps (zero-gating savings minus detection overhead) for 4x4 and 8x8 INT8 arrays across gating granularities (operand isolation, per-PE clock enable, per-row ICG, whole-tile skip), driven by real per-layer activation sparsity of tinyML models. Board-measured FPGA energy and glitch-aware SKY130 post-layout power are reported on the same RTL, quantifying how far FPGA results mis-state the ASIC benefit."*

**Repo provides a ready, honest negative result.** Post-layout, zero-skip with operand isolation gains only **1–6%**, and the adaptive core in dense W8A8 costs +24% pJ/MAC. At gate level, zero-skip reaches 0.84x toggles per MAC at 80% sparsity. In the counter model, **whole-tile skipping** (no weight reads) gives 0.59x energy at 80%. The repo also documents a design finding: isolating only the activation operand did not stop the multipliers toggling, so a per-lane weight write-enable was added (NeuralRV repo, sim/npu_v2/RESULTS.md; asic/README.md). Together with MaskPE's modest 12–14% and the memory-wall result below, this supports framing Gap 3 as *"where gating stops paying"*, not *"gating saves X%"* [Inference].

**Roadmap.** (1) Add an RTL generic for four gating modes × N ∈ {4, 8}. (2) Extract per-layer activation sparsity traces from the KWS DS-CNN, vibration CNN and AD autoencoder, and add synthetic sweeps from 0 to 90%. (3) Get glitch-aware power: SDF-annotated simulation, or the OpenROAD peak/glitch flow ([Antmicro 2026](https://antmicro.com/blog/2026/08/peak-glitch-scoped-power-estimation-with-openroad)), since the repo's unit-delay VCD misses glitches. (4) Measure board energy above idle on the FPGA. (5) Plot break-even sparsity against N and granularity, including detection area and power. (6) If the TT chip returns, run BENCH at swept sparsity for silicon points. **Difficulty:** medium-low. **Time:** 2–3 months. **Venues:** AICAS 2027 (**13 Apr 2027**, verified) combined with Gap 5; otherwise ISCAS 2028 or IEEE ESL. **Risks:** medium-high crowding; reading MaskPE's full text could reveal that it gates activations or uses tiny arrays.

### 3.4 Gap 4: coupling comparisons exist for crypto, not for an INT8 ML datapath with energy

**Definition.** Loose (MMIO, MMIO+DMA) vs tight (CFU / CV-X-IF custom instruction) integration of the **same** INT8 MAC datapath on the **same** core and clock, on end-to-end tinyML models, with measured energy and a per-layer crossover map.

**Verdict: PARTIALLY OPEN (19 Dec 2026).**

| Closest prior work | What they did | What they did NOT do | Read level |
|---|---|---|---|
| Dolmeta, Piscopo, Martina, Masera (PoliTo), "A Deep Dive into Integration Methodologies in RISC-V", RISC-V Summit Europe 2025 / ACM CF'25 Companion, DOI 10.1145/3706594.3726969 ([abstract PDF](https://riscv-europe.org/summit/2025/media/proceedings/2025-05-13-RISC-V-Summit-Europe-P3.2.03-DOLMETA-abstract.pdf)) | Same Keccak engine in X-HEEP/CV32E40PX three ways: MMIO 13.56x, CV-X-IF coprocessor 7.48x, CV-X-IF instructions 1.79x but best per area | **Crypto, not ML; no energy**; variants not datapath-identical | Summit abstract; **CF'25 full text unread** |
| TU Dresden, "A Configurable RISC-V Co-Processor with Instruction-Controlled Stream-Based Accelerators", ACM TRETS, e-pub 27 May 2026 (DOI believed 10.1145/3816253) ([TU Dresden FIS](https://fis.tu-dresden.de/portal/en/publications/a-configurable-riscv-coprocessor-with-instructioncontrolled-streambased-accelerators(5cdd69b7-53aa-4379-8990-bd0e8b0d5054).html)) | Up to 8 stream IPs via CV-X-IF on RFSoC; ShuffleNet-V2 with up to 51% fewer resources | Instruction-coupled only; no MMIO comparison; no energy | Abstract |
| Yildirim, Ozturk, "RISC-V Based TinyML Accelerator for Depthwise Separable Convolutions in Edge AI", arXiv 2511.21232, Nov 2025 ([arXiv](https://arxiv.org/abs/2511.21232)) | Fused DS-conv as a CFU; 59.3x over software on Artix-7; ASIC power projections | No CFU-vs-bus comparison; no measured energy per inference | Full (round 1); platform (VexRiscv/LiteX/CFU Playground) not reconfirmed in round 2 |
| Cota, Mantovani, Di Guglielmo, Carloni, "An Analysis of Accelerator Coupling in Heterogeneous Architectures", DAC 2015 ([PDF](https://users.cs.duke.edu/~lkw34/papers/accelerator-coupling-dac2015.pdf)) | Taxonomy: invocation overhead amortizes for large tasks; scratchpads dominate | High-performance cache SoCs, not MCU-class tinyML | Full |
| Antonio et al. (KU Leuven), SNAX, arXiv 2508.14582 ([ar5iv](https://ar5iv.labs.arxiv.org/html/2508.14582)) | Argues loose control + tight data; synthesized energy on MLPerf-Tiny models | No same-accelerator CV-X-IF vs MMIO vs DMA comparison | Full |
| Prakash et al., CFU Playground, ISPASS 2023 ([arXiv](https://arxiv.org/pdf/2201.01863)) | VexRiscv+LiteX tight-coupling framework; KWS 75x overall, only 3x from the CFU | Tight path only; no energy | Full |
| "Reconfigurable Processor-Centric Accelerators with Hardware Extensions for Safety-Critical Applications", ACM, DOI 10.1145/3815187 ([ACM](https://dl.acm.org/doi/full/10.1145/3815187)) | Unknown (title suggests safety-critical) | Unknown | **Unread** |

**Remaining claim.** *"For one bit-identical INT8 datapath on VexRiscv/LiteX, we report cycles, area and board-measured energy per inference for CFU, MMIO and MMIO+DMA coupling on MLPerf-Tiny-class models, together with a per-layer crossover map showing which layer shapes favour which coupling."*

**Repo provides about half of it.** The identical-datapath CFU/MMIO comparison with 76 bit-exact rows already exists, plus the student's own AXI NPU as a coarse loose variant. Headline findings: tight is +1.11–1.39x over MMIO, the advantage shrinks with working-set size, kernel scheduling matters as much as coupling, and Amdahl effects appear on the MLP (NeuralRV repo, litex/RESULTS.md). Missing: a DMA variant, energy, SDRAM/board runs, and real end-to-end models.

**Roadmap.** (1) Add a **MMIO + DMA + scratchpad** variant of the same datapath, with weights resident and double buffering. (2) Port the KWS DS-CNN and vibration CNN through `nrv_nn` kernels for all variants. (3) Build on the DE2-115 (or an Arty A7), check timing, and run `litex/sw/nrv_bench` on the board. (4) Measure energy above idle with an INA226. (5) Produce the per-layer crossover plot of cycles and energy against layer MACs and reuse. (6) Optionally add a CV-X-IF variant on X-HEEP to cross-check against Dolmeta's methodology. **Difficulty:** low-medium. **Time:** 2–3 months. **Venues:** VLSID 2028 (deadline ~Aug 2027 [Unverified], inferred from VLSID 2027's 7 Aug 2026 deadline ([VLSID CFP](https://vlsid.org/call-for-papers/))); CARRV 2027 or the RISC-V Summit Europe poster track (dates [Unverified]). **Risks:** PoliTo (X-HEEP + CV-X-IF) could publish an ML version at any time; Dolmeta's full CF'25 paper might already add energy.

### 3.5 Gap 5: precision-scalable arrays have only been benchmarked on ideal workloads

**Definition.** Energy per inference of precision-scalable (INT8/4/2) vs fixed-INT8 arrays at 4x4/8x8 scale on real, under-utilized tinyML layers (depthwise, 1D, small FC), including reconfiguration overhead and utilization loss.

**Verdict: PARTIALLY OPEN (unchanged, 19 Dec 2026).**

| Closest prior work | What they did | What they did NOT do | Read level |
|---|---|---|---|
| Ibrahim, Mei, Verhelst, "Survey and Benchmarking of Precision-Scalable MAC Arrays", arXiv 2108.04773, 2021 ([ar5iv](https://ar5iv.labs.arxiv.org/html/2108.04773)) | 72 designs in 28 nm under an **ideal workload guaranteeing full utilization** | Real workloads **left to future work by the authors**; no fixed-precision baseline | Full (to ~100k chars) |
| Camus, Mei, Enz, Verhelst, JETCAS 2019 ([IEEE](https://ieeexplore.ieee.org/document/8887521/)) | Precision-scalable MAC *unit* benchmark | Units, not arrays on real networks | Abstract |
| Jain et al., TinyVers, JSSC 2023 (DOI 10.1109/JSSC.2023.3236566) ([arXiv](https://arxiv.org/html/2301.03537v1)) | 22FDX silicon; 2.47/5.94/11.9 TOPS/W at 8/4/2 bits | Precision scaling **only on a synthetic layer**; real workloads only at 8-bit; no energy per inference | Full |
| Bonazzi et al. (ETH, Magno), "TinyML Hits the Memory Wall: A Benchmark of Ten Sub-Watt Edge Devices", arXiv 2611.03392, Nov 2026 ([arXiv](https://arxiv.org/abs/2611.03392)) | Measured energy above idle on 10 commercial devices; latency tracks memory traffic, so "MAC count is a misleading cost proxy" | No precision-scalable comparison; commercial devices only | Abstract |
| MX-format precision-scalable datapaths (KU Leuven arXiv 2511.06313; ACM 10.1145/3773041) ([arXiv](https://arxiv.org/pdf/2511.06313)) | Microscaling datapaths for larger NPUs | Not tiny-array tinyML utilization | Title |

**Remaining claim.** *"On a 4x4/8x8 INT8 array, we report end-to-end energy per inference of fixed-INT8 vs INT8/INT4 sub-word-parallel PEs on real tinyML models, including utilization loss and the energy split across array, SRAM, requantization, CPU and DMA, and give an array-size vs layer-shape rule for when precision scaling pays."*

**Repo provides.** Post-layout INT8-only vs adaptive comparison on one RTL: W4A8 is 0.66x pJ/MAC of the INT8 baseline, W8A8 on the adaptive core is +24%, half-width is worse per MAC, the area overhead is +20.9%, and the timing penalty is about 2.3 ns from bit-split recombination [Post-layout est.]. The model estimate shows weight-SRAM traffic is about 56% of exit-layer energy [Model est.] (NeuralRV repo, asic/README.md; sim/npu_v2/RESULTS.md). These numbers come from a full-throughput BENCH stream, not real layers, which is exactly the regime the literature also covers. The missing piece is real-layer utilization.

**Roadmap.** (1) Map each layer of the KWS DS-CNN, vibration CNN and AD autoencoder onto N=4 and N=8, and log utilization per layer. (2) Run VCD power per layer type in both baseline and adaptive cores. (3) Get INT4/INT8 accuracy from QAT for each model. (4) Build the energy split per layer. (5) Derive the rule of thumb. (6) Add INT2 only if time allows. **Difficulty:** medium. **Time:** 3–4 months. **Venues:** AICAS 2027 (**13 Apr 2027**, verified) as the Gap 3 + 5 paper; APCCAS 2027 (**27 Apr 2027**, verified) as a fallback ([IEEE CASS CFP](https://ieee-cas.org/files/ieeecass/2026-11/aicas_apccas_cfp-final.pdf)). **Risks:** medium. KU Leuven's ZigZag/Stream tools could produce such numbers analytically, and a ZigZag mixed-precision study was not checked.

### 3.6 Gap 6: on-device personalization survives only as an open, measured NPU-reuse study

**Definition.** Per-machine adaptation (prototype, last-layer or threshold update) that reuses the existing INT8 MAC array, integer-only, with measured energy per adaptation step, compared with CPU-only adaptation on the same SoC.

**Verdict: PARTIALLY OPEN; the generic claim is CLOSED (19 Dec 2026).**

| Closest prior work | What they did | What they did NOT do | Read level |
|---|---|---|---|
| den Blanken, Frenkel, "Chameleon", JSSC, DOI 10.1109/JSSC.2025.3645640 (arXiv 2505.24852) ([arXiv](https://arxiv.org/abs/2505.24852)) | 40 nm; prototypical networks reformulated as an FC layer so inference hardware learns; ~0.5% area; shift-only learning | Not RISC-V-open SoC; not per-machine anomaly detection | Full (v2); JSSC venue inferred from DOI |
| ROHM ML63Q2500 (announced 19 Mar 2025) ([ROHM](https://www.rohm.com/media/250319); [Mouser](https://www.mouser.in/en/new/rohm-semiconductor/rohm-ml63q2500-mcus/)) | Cortex-M0+ with AxlCORE-ODL running a 3-layer NN that learns on device, ~40 mW, motor anomaly detection | Closed and proprietary; internals and energy per update not public | Product pages |
| Sunaga, Kondo, Matsutani (Keio), OS-ELM ODL anomaly detection, arXiv 2203.01077 ([arXiv](https://arxiv.org/html/2203.01077v4)) | Online sequential learning on a Pi Pico with fan vibration | float32; MCU, no NPU | Full |
| Tin-Tin (arXiv 2504.09405); fully quantized ODT on Cortex-M (arXiv 2407.10734) ([Tin-Tin](https://arxiv.org/html/2504.09405v1); [FQT](https://arxiv.org/html/2407.10734v1)) | Integer training on MCUs | No custom NPU reuse | Abstract/partial |
| Xu et al., FSL-HDnn, arXiv 2512.11826 ([arXiv](https://arxiv.org/pdf/2512.11826)) | 40 nm on-chip few-shot learning, 6 mJ/image training | Large chip, images | Full |

**Remaining claim.** *"An open RISC-V + INT8 NPU performs integer prototype/threshold adaptation per machine on the existing MAC array, with measured µJ and cycles per adaptation versus the RISC-V core alone, and AUC before and after adaptation on a new motor."* **Repo provides:** the DHT11 anomaly MLP and the vibration CNN as embedders; no adaptation code yet. **Roadmap:** freeze the embedder; store per-machine INT8 prototypes and a running threshold; adapt with 10–100 normal windows; measure NPU vs CPU cost; evaluate drift on MIMII-style data plus a self-recorded motor. **Difficulty:** medium. **Time:** 2–3 months. **Venues:** IEEE ESL, IEEE Sensors Letters, tinyML Research Symposium, VLSID (all dates [Unverified]). **Risks:** medium-high if pitched as a "first"; cite ROHM and Chameleon prominently.

### 3.7 Gap 7: one shared wake-up/full NPU is nearly closed, so keep it as a demo

**Definition.** A confidence-gated two-model cascade (a tiny low-bit wake-up model, then the full INT8 model) time-sharing one open NPU, with the CPU asleep until stage 2, measured against a two-accelerator baseline.

**Verdict: PARTIALLY OPEN, leaning CLOSED (19 Dec 2026).**

| Closest prior work | What they did | What they did NOT do | Read level |
|---|---|---|---|
| Jain et al., TinyVers (JSSC 2023) ([arXiv](https://arxiv.org/abs/2301.03537)) | One reconfigurable accelerator from 1.7 µW sleep to 20 mW; <10 µW machine monitoring by duty-cycling | No two-model confidence cascade on the array | Abstract/full |
| Rossi et al., Vega (DOI 10.1109/JSSC.2021.3114881) ([arXiv](https://arxiv.org/abs/2110.09101)) | Two ML accelerators for cognitive-sleep and active states | Uses two accelerators (the baseline to beat) | Abstract |
| Giraldo, Lauwereins, Badami, Verhelst, Vocell (65 nm) ([KU Leuven](https://lirias.kuleuven.be/retrieve/567109)) | Three-stage cascade (sound detect → KWS → speaker ID), 10.6 µW average | Different accelerator per stage | Full |
| Chameleon (JSSC) ([arXiv](https://arxiv.org/html/2505.24852v2)) | One dual-mode PE array; 3.1 µW KWS | Not a confidence cascade on an open SoC | Full |
| Solanki et al., ATM-Net, arXiv 2502.09822 ([arXiv](https://arxiv.org/html/2502.09822v1)) | Artix-7 DSP fabric switching FP32/Q8/Q4 with energy-driven early exits | Escalation driven by harvested energy, not wake confidence | Full |
| US Patent 11664012, two-stage wakeup with on-device self-training ([USPTO](https://image-ppubs.uspto.gov/dirsearch-public/print/downloadPdf/11664012)) | Combines Gap 6 and Gap 7 | – | Title only |

**Remaining claim (thin):** an open, measured FPGA/ASIC study of energy per hour vs event rate for the single-NPU cascade versus a duplicated wake-up block. **Repo provides:** the W4A8 cheap pass and escalation on one array, which is the same mechanism as Gap 1 at system level. **Roadmap:** only as a system demo chapter: duty-cycled accelerometer front end, W4 wake model, IRQ to wake the core, event-rate sweep from 0.1% to 10%. **Difficulty:** medium. **Time:** 2 months. **Risk:** high as a paper; an ISSCC 2025/2026 always-on chip may already do it (IEEE Xplore not searched directly). FPGA static power makes µW claims impossible, so report dynamic energy and post-layout estimates.

### 3.8 Gap 8: no open FPGA RISC-V + NPU baseline appears in MLPerf Tiny or the 2026 benchmark

**Definition.** An open-source, RISC-V-programmable FPGA SoC + INT8 NPU reporting MLPerf-Tiny-style latency, accuracy, resources and **measured** energy per inference, fully reproducible.

**Verdict: PARTIALLY OPEN, leaning OPEN (19 Dec 2026).**

| Closest prior work | What they did | What they did NOT do | Read level |
|---|---|---|---|
| MLPerf Tiny v1.4 (7 Jul 2026) ([MLCommons](https://mlcommons.org/2026/07/mlperf-tiny-v1-4-results/)) | 9 submitters, 25 systems; RISC-V only as commercial Andes cores; one academic FPGA entry (Leeds, Xilinx DPU on Versal) | No open-source hardware entry | Results page |
| MLPerf Tiny v1.3 (17 Sep 2025) ([MLCommons](https://mlcommons.org/2025/09/mlperf-tiny-v1-3-results/)) | 4 submitters, 70 results (27 with power); added 1D DS-CNN streaming wake word | No FPGA or RISC-V entries | Results page |
| Bonazzi et al., "TinyML Hits the Memory Wall", arXiv 2611.03392 ([arXiv](https://arxiv.org/abs/2611.03392)) | Measured energy above idle on IMX500, STM32N6, Alif E7/E8, GAP9, STM32U5, Apollo510B, ESP32-S3, RA8M2, STM32V8; NPUs 6–34x less energy than STM32V8 | **No FPGA, no open design** | Abstract |
| Borras et al., "Open-source FPGA-ML codesign for the MLPerf Tiny Benchmark", arXiv 2206.11791 ([arXiv](https://arxiv.org/abs/2206.11791)) | hls4ml/FINN dataflow accelerators in MLPerf Tiny | Fixed-function dataflow, not a RISC-V-programmable NPU | Abstract |
| "Towards Representative TinyML Benchmarks Through a Systematic Mapping of the Literature", arXiv 2612.25585 | Unknown | Unknown | **Unread, do not cite** |

**Remaining claim.** *"An open, reproducible VexRiscv/LiteX + INT8 NPU reference that reports latency, accuracy, LUT/DSP/BRAM and board-measured energy above idle for CPU-only, CFU and NPU variants on MLPerf Tiny KWS, AD and IC models, following the memory-wall methodology (memory traffic reported next to MACs), with one-command reproduction."* Frame it as a reference point and an ASIC-projection baseline, not as competitive efficiency: FPGA static power will make µJ/inference look poor next to the commercial devices.

**Repo provides:** the LiteX benchmark harness, the C SDK, the `nrvc` ONNX→INT8 compiler with bit-exact golden models, a KWS DS-CNN model folder and an Arduino core (NeuralRV repo, README.md; TESTING.md). **Roadmap:** (1) run the MLPerf Tiny reference models in INT8 on all three variants; (2) add EnergyRunner-style energy-above-idle measurement on the board; (3) report memory traffic per inference; (4) publish a reproduce script; (5) optionally submit to the MLPerf Tiny Open Division, where an academic FPGA entry (Leeds) has been accepted. **Difficulty:** medium (measurement discipline). **Time:** 3–4 months, shared with Gap 4. **Venues:** tinyML Research Symposium, CARRV, VLSID 2028 (all [Unverified]). **Risk:** medium; the unread 2612.25585 mapping study could list an open FPGA baseline.

---

## 4. Platform roadmaps: keep the NPU as your IP, choose the host by the question

The status facts below were checked between 18 and 19 Dec 2026 unless marked otherwise.

| Item | Status (date) | Source |
|---|---|---|
| LiteX | Release **2026.08**, published 24 Sep 2026; supports VexRiscv, VexRiscv-SMP and **VexiiRiscv** (new Zicbom cache flush) | [LiteX 2026.08](https://github.com/enjoy-digital/litex/releases/tag/2026.08) |
| VexRiscv (classic) | Still in LiteX master; it is the CFU-Playground core. RV32IM with 4 KB caches: about **2,407 LUTs, 131 MHz on Cyclone IV** (top-level synthesis, fastest grade) | [LiteX wrapper](https://github.com/enjoy-digital/litex/blob/master/litex/soc/cores/cpu/vexriscv/core.py); [VexRiscv README](https://github.com/SpinalHDL/VexRiscv) |
| VexiiRiscv | Successor core where active development is going; Artix-7: rv32im 1,815 LUT, 190 MHz, 2.70 CoreMark/MHz; with branch prediction and 8k/8k caches: 2,721 LUT, 210 MHz | [VexiiRiscv docs](https://spinalhdl.github.io/VexiiRiscv-RTD/master/VexiiRiscv/Performance/index.html) |
| NaxRiscv | Out-of-order core for Linux-class use; not relevant to MCU-class energy work | [NaxRiscv docs](https://spinalhdl.github.io/NaxRiscv-Rtd/main/NaxRiscv/performance/index.html) |
| CFU Playground | Not archived; README says "not an officially supported Google project" and "an early prototype". Do not depend on Google support | [GitHub](https://github.com/google/CFU-Playground) |
| X-HEEP | Power manager with clock gating, power gating and retention; XAIF accelerator interface; CV-X-IF cores; FPGA on Pynq-Z2, ZCU104, Nexys A7; 0.15 mm² in 65 nm | [arXiv 2508.16959](https://arxiv.org/pdf/2508.16959) |
| CV-X-IF | core-v-xif **v1.0.0-rc.2** tag seen; final 1.0 not confirmed | [core-v-xif](https://github.com/openhwgroup/core-v-xif/blob/v1.0.0-rc.2/docs/source/intro.rst) |
| RISC-V P extension | **v0.6 Development Milestone, 28 Sep 2026, not ratified**; "changes still expected" | [riscv-p-spec v0.6](https://github.com/riscv/riscv-p-spec/releases/tag/v0.6) |
| Matrix extensions | IME draft, VME draft PR, AME v0.6 (14 Nov 2026); Zvdot4a8i on the fast track; none ratified | [FPRox, 14 Nov 2026](https://fprox.substack.com/p/risc-v-matrix-extensions) |
| LibreLane | **3.0** released 25 Mar 2026: Chip flow with pad ring and seal ring; IHP and GF180 top-level tapeouts. The repo used **3.0.19** | [FOSSi](https://fossi-foundation.org/librelane/blog/2026-03-25-website_release_3-0); NeuralRV repo, asic/README.md |
| Tiny Tapeout | TTIHP27a closes **8 Mar 2027**; TTGF27a ~Apr 2027 (ships ~Oct 2027); **TTSKY27a ~May 2027 (ships ~Nov 2027)**; TTGF27b ~Jul 2027 (ships ~Jan 2028); TTSKY27b ~Sep 2027 (ships ~Apr 2028). Future dates are estimates | [tinytapeout.com/chips](https://tinytapeout.com/chips/) |
| TT turnaround | TTSKY26a/b ~10 months; TTGF26a/b ~6 months | [tinytapeout.com/chips](https://tinytapeout.com/chips/) |
| TT IHP shipping | IHP chips are loaned and ship only to the EU/Switzerland, so they are unsuitable for India (checked in the earlier round; re-confirm for 2027) | [Hackster](https://www.hackster.io/news/tiny-tapeout-opens-an-ihp-shuttle-for-your-open-source-chip-designs-but-beware-the-new-terms-77e0b292cae4) |
| C2S / ChipIN | MPW-VI (SCL 180 nm): GDS was due 13 Feb 2026, chips back 31 Dec 2026; **only participating institutions**; 2×2–5×5 mm², ≤100 pins, 24 designs/shuttle. MPW-VII dates unknown | [c2s.gov.in](https://c2s.gov.in/MPW-VI_through_ChipIN.jsp) |
| C2S scale | 254 student chips taped out (175 at SCL 180 nm), 332 institutions with EDA access (21 Aug 2026) | [InElectronics](https://www.inelectronics.co.uk/indias-c2s-programme-reaches-254-chip-tape-outs/) |

### Own core on DE2-115: keep it as the documented baseline, not the research vehicle

**When to use it.** Use your own core for Q1 2027 credibility work and as a comparison row; do not use it as the platform for the flagship. **Steps.** (1) Compile the current `fpga_top_pipeline` (ALTPLL, 25 MHz) in Quartus Prime Lite. Read the Fitter RAM summary (the caches must map to M9K) and the slow-corner setup slack (NeuralRV repo, README.md; docs/TIMING_REPORT.md). (2) Run `hw_selftest` on the board and expect `NRV OK`. (3) Wire an INA219/INA226 so you can report "running minus configured-idle" energy. (4) Record LEs, M9K blocks, multipliers and Fmax per block. **Decision point (end of Jan 2027):** if the current top closes timing at 25 MHz and the board test passes, keep the core as a baseline row (CoreMark, Fmax and LEs next to VexRiscv's). If it does not close, freeze it and spend no more time on its timing. The research questions do not depend on it.

### VexRiscv + LiteX: the main vehicle for Gaps 4 and 8, and the FPGA host for the flagship

**When to use it.** From Feb 2027 onward, for every measured FPGA result. **Steps.** (1) Bring up the LiteX SoC used in the repo (LiteX commit `0795032`, VexRiscv `full+cfu`) on the board, rerun `litex/sw/nrv_bench` and compare with the simulation cycles (NeuralRV repo, litex/RESULTS.md). (2) Attach NPU v2 through both the CFU port (`nrv_vmm_cfu`) and the AXI-Lite/Wishbone port (`nrv_vmm_axil`) plus DMA. (3) Port the SDK and Zephyr/`printf` flow. (4) Run the Gap 4/8 measurement campaign. **Decision point (Jun 2027): VexRiscv vs VexiiRiscv.** Stay on classic VexRiscv for the papers, because the CFU path and the existing data are on it. Consider VexiiRiscv only if a reviewer asks for a current core or you need its higher IPC, and only after confirming that it exposes a CFU-like port in LiteX (unverified). **Board choice:** DE2-115 is what you own. An Arty A7 is what CFU Playground and most VexRiscv papers use, so a second board makes comparison easier ([CFU Playground](https://arxiv.org/pdf/2201.01863)). DE2-115 support in upstream litex-boards for 2026 is [Unverified].

### X-HEEP / CV-X-IF: the cross-check platform, not the first move

**When to use it.** Use X-HEEP only if Gap 4 needs a second core to answer reviewers ("is this just a VexRiscv quirk?"), or if the thesis needs real power domains. X-HEEP's XAIF and power manager let you compare with published X-HEEP accelerators (NM-Carus, Blade, OpenEdge CGRA) on its Nexys A7 port ([arXiv 2508.16959](https://arxiv.org/pdf/2508.16959)). **Steps.** (1) Run X-HEEP on a Nexys A7 or Pynq-Z2. (2) Wrap the same `nrv_dot4_core`/VMM as a CV-X-IF unit on CV32E40X/PX and as an XAIF slave. (3) Reproduce Dolmeta's three-variant structure with an INT8 datapath and energy. **Decision point (Aug 2027):** go ahead only if the Gap 4 paper is accepted or under review and a journal extension needs a second core. Note that X-HEEP already has domain-level power gating, so a "power-managed NPU" claim there must go beyond it, for example to sparsity-driven or confidence-driven gating.

### Tiny Tapeout: tape out the adaptive slice on TTSKY27a, with the nibble-plane escalation mode

**When to use it.** One tapeout, timed so that silicon returns before graduation. The repo's slice already fits **16 SKY130 tiles (8x2)**, with clean DRC and LVS and passing gate-level tests (NeuralRV repo, asic/README.md). **Steps.** (1) By 15 Apr 2027, add the nibble-plane "add-LSB-plane" escalation mode, a top-level ICG for requant/confidence/parameter registers, counter gating and non-reset datapath flops, all suggested by the repo's own power analysis (NeuralRV repo, asic/README.md). (2) Move the design into the official TT SKY130 template, run the TT GDS GitHub action, the precheck and the gate-level test. If routing times out, drop BENCH readback or set `COUNTERS=0`. (3) Check the 2027 per-tile price (only a 2025 IHP figure of €50/tile is known) and that TTSKY chips ship to India ([Unverified]). (4) Submit to **TTSKY27a (~May 2027)**. **Decision points.** On 15 Apr 2027, if the new mode is not bit-exact at gate level, tape out the current verified slice instead: silicon of the existing design still validates the post-layout pJ/MAC. TTIHP27a (8 Mar 2027) is out because of EU-only shipping and a different PDK. TTGF27a needs N=2 and about 3.5x area (NeuralRV repo, asic/README.md), so use it only for a cut-down MAC slice. TTGF27b (Jul 2027, ships ~Jan 2028) is the backup. TTSKY27b (ships ~Apr 2028) is too late for the thesis.

### India C2S / SCL 180 nm: a faculty-led second chip if your college is a participant

**When to use it.** Only if your institution is a C2S Participating Institution and a faculty member will lead the project. **Steps.** (1) In Jan 2027, ask the VLSI faculty whether the college is a PI and when MPW-VII submissions are due. (2) If yes, plan a 2×2 mm² die containing the VMM plus a small RV32 core. The SCL PDK is under NDA and sign-off uses commercial EDA tools, so the RTL, testbenches and VCD power methodology carry over but the clock-gating cell, SRAM compiler and sign-off must be redone (NeuralRV repo, asic/README.md). **Decision point (Mar 2027):** if no PI access or no slot before ~Q3 2027, drop this route. MPW-VI took about 10.5 months from GDS to packaged chips ([c2s.gov.in](https://c2s.gov.in/MPW-VI_through_ChipIN.jsp)), so a late-2027 submission will not return before April 2028.

---

## 5. Flagship: one tiny array, three gaps, measured on real data before April 2028

**Thesis statement.** *A 4x4/8x8 INT8 VMM in an open RISC-V SoC that runs a cheap high-nibble pass first, checks its own output confidence and the device's energy state in hardware, and then exits or escalates by adding only the low-nibble partial sums. Zero-gating and precision modes are applied only where a measured break-even map says they pay. On real vibration and keyword-spotting data, this reduces energy per decision against fixed-INT8 and tuned static mixed-precision baselines, measured on an FPGA board, in SKY130 post-layout analysis and, if the chip returns, on Tiny Tapeout silicon.* The energy reduction is a hypothesis; a null result against static mixed precision is still publishable if it is measured.

The thesis combines Gaps 1 + 2 + 3 + 5 on one array. Gaps 4 + 8 are the open-platform paper that supplies the measurement infrastructure. Gaps 6 and 7 are stretch chapters on the same hardware. The paper plan follows the only verified deadlines first.

| Paper | Gaps | Target venue and date | Evidence needed |
|---|---|---|---|
| P1: "Where precision scaling and zero gating stop paying on a 4x4 INT8 NPU" | 3 + 5 | **AICAS 2027, 13 Apr 2027 (verified)**; APCCAS 2027, 27 Apr 2027 fallback (verified) | Post-layout per-layer power on real layers + break-even maps; FPGA points if ready |
| P2: "Open, measured coupling study and reference baseline" | 4 + 8 | VLSID 2028 (~Aug 2027 [Unverified]); CARRV / tinyML Symposium [Unverified] | Board energy, DMA variant, MLPerf Tiny models |
| P3: flagship escalation controller | 1 + 2 (+3/5 settings) | ISCAS 2028 (~mid-Oct 2027 [Unverified]); DATE 2028 (~Sep 2027 [Unverified]) | Real-data Pareto vs static mixed precision; ablations |
| P4: silicon-validated journal version | 1–5 | IEEE TCAS-II brief or IEEE ESL (rolling), early 2028 | TTSKY27a measurements vs post-layout estimates |

### Month by month, January 2027 to April 2028

| Month | Hardware | Software / ML | Evidence produced | Deadline / decision |
|---|---|---|---|---|
| **Jan 2027** | Quartus compile of current top; board bring-up; INA226 wiring; LiteX SoC on board | Download CWRU, Speech Commands and MIMII; retrain on real data | First board numbers (LEs, Fmax, idle/active power); real-data exit sweep | Ask faculty about C2S PI status; **decide own-core role** |
| **Feb 2027** | Gating-mode generic (4 modes × N=4/8); SDF- or glitch-aware power flow | Per-layer sparsity traces for 3 models | Break-even maps v1 (post-layout) | Read MaskPE, 2612.25585 and the Springer paper fully (checklist) |
| **Mar 2027** | Per-layer VCD power, baseline vs adaptive; nibble-plane RTL started | INT4/INT8 QAT accuracy; bit-shareable training | Gap 5 energy split; utilization per layer | Write P1 |
| **Apr 2027** | Nibble-plane escalation mode bit-exact; TT clean-ups (ICG, counter gating) | Static mixed-precision baseline tuned | P1 complete | **13 Apr: submit P1 (AICAS 2027)**; **15 Apr: TT RTL freeze decision** |
| **May 2027** | TT template, GDS action, precheck; submit | MMIO+DMA coupling variant firmware | Final post-layout numbers of taped-out slice | **TTSKY27a submission (~May 2027)** |
| **Jun 2027** | Energy-state CSR fed by an ADC (or emulated supercapacitor) | MLPerf Tiny models on CPU/CFU/NPU | Gap 4 board energy; first Gap 1 Pareto | AICAS notification 13 Jun; VexRiscv vs VexiiRiscv decision |
| **Jul 2027** | Hardware exit: halt DMA + gate clock | Software-gated policy baseline; reproduce script | Gap 4/8 crossover maps; Gap 2 ablation row | AICAS final paper 23 Jul if accepted; TTGF27b backup decision |
| **Aug 2027** | Accelerometer front end on a real motor | Ablations (reuse, energy input, exit) | Full Gap 1 results on real data | **Submit P2 (VLSID 2028, ~Aug [Unverified])**; X-HEEP go/no-go |
| **Sep 2027** | Stretch: per-machine adaptation on NPU (Gap 6) | Drift experiment | Adaptation µJ per update | DATE 2028 (~Sep [Unverified]) optional |
| **Oct 2027** | Duty-cycled cascade demo (Gap 7) | Final P3 figures | Flagship results table | **Submit P3 (ISCAS 2028, ~mid-Oct [Unverified])** |
| **Nov 2027** | TTSKY27a chips expected (~Nov); bring-up on TT dev kit | BENCH measurement scripts | Silicon pJ/MAC at swept sparsity and W4/W8 | If chips are late, keep post-layout as the final evidence |
| **Dec 2027** | Silicon escalation measurements | Open-source release v1.0 | Silicon vs post-layout comparison | – |
| **Jan 2028** | TTGF27b chips if used (~Jan 2028) | Thesis chapters 1–3 | – | VLSID 2028 conference (if accepted) |
| **Feb–Mar 2028** | Final measurements | Thesis writing; journal P4 | P4 submitted | – |
| **Apr 2028** | – | Defence | Repo, papers, chip, demo video | Graduation |

The schedule is front-loaded on purpose. The only verified 2027 deadlines (AICAS 13 Apr, APCCAS 27 Apr) fall before any board energy data could mature, so P1 relies on the post-layout evidence the repo already has, plus real-layer traces. The tapeout freeze shares the same week, which forces the nibble-plane decision early. That is a risk, but it also protects the thesis: whichever slice is taped out, silicon returns about five months before graduation if TTSKY27a holds its estimated schedule.

---

## 6. Before you claim novelty: unread items, metadata fixes and quarterly searches

**Metadata corrections already applied in this report:** Yildirim & Ozturk are the only authors of arXiv 2511.21232 (drop "I. Dogramaci"). Chameleon is a JSSC paper, DOI 10.1109/JSSC.2025.3645640 (venue inferred from the DOI, not seen on an IEEE page). The "Precision on Demand" affiliation (Intel) was not reconfirmed on the abs page. The Crupi et al. abs page gives a submission date (7 Jul 2026) that does not fit its 2609 ID. **arXiv 2612.25585 must not be cited until read.**

| Item to verify | Why it matters | Status (19 Dec 2026) |
|---|---|---|
| arXiv 2612.25585, "Towards Representative TinyML Benchmarks…" | Could list an open FPGA baseline (Gap 8) | Rate-limited twice; existence and contents unverified |
| Dolmeta et al. CF'25 full paper, DOI 10.1145/3706594.3726969 | May add energy, narrowing Gap 4 | ACM DL client errors; only summit abstract read |
| ACM DOI 10.1145/3815187, "Reconfigurable Processor-Centric Accelerators…" | Possible coupling comparison | Unread |
| TRETS 2026 paper ↔ DOI 10.1145/3816253 match | Correct citation | Matched only via search results |
| "Early Exit as an Energy Strategy for Motor Decoding on Edge Hardware" | Time-series early exit on hardware (Gaps 1/2) | Aggregator page failed; authors/venue unknown |
| MaskPE full text (arXiv 2611.26432) | Array size, node, activation gating (Gap 3) | Abstract only |
| IEEE Xplore: ISSCC 2025/2026 always-on/KWS sessions; JSSC/VLSI 2024–2026 | Hardware cascades or exit units (Gaps 1, 2, 7) | Not searched directly |
| Springer DOI 10.1007/s44443-026-01526-4: title, authors, journal, last ~20k characters | The key negative result (Gap 1) | Metadata not visible |
| arXiv 2611.03392 full text | Related-work coverage of FPGA/open hardware (Gaps 5, 8) | Abstract only |
| KU Leuven "Efficient Keyword Spotting through Hardware-Aware Conditional Execution" | KWS cascade prior art | Robots error |
| ZigZag/Stream mixed-precision tinyML studies; Ibrahim et al. journal version; Camus DOI | Could close Gap 5 analytically | Not checked |
| Yildirim & Ozturk platform (VexRiscv/LiteX/CFU Playground) | Same-stack prior art | Round-1 only |
| Borras et al. board list and energy numbers | Gap 8 comparison | Abstract only |
| SLICE-CiM and Precision on Demand full re-read; POLARON venue | Gap 1 table accuracy | Round-1 details stand |
| ROHM AxlCORE-ODL internals; whether TI integer ODT runs on the NPU; US 11664012 claims | Gaps 6, 7 | Not public / not read |
| Vega/TinyVers venues; Siracusa; DVAFS/Envision; Lin et al. 256 KB training; PULP-TrainLib | Citation details | Not verified this round |
| Tiny Tapeout 2027 tile price; shipping to India; TTSKY27a exact deadline | Tapeout plan | Unverified |
| C2S MPW-VII dates; your college's PI status | Second-chip route | Unknown |
| LiteX default CPU; VexiiRiscv CFU port; DE2-115 in upstream litex-boards; CV-X-IF 1.0 final; Zvdot4a8i status | Platform decisions | Unverified |
| All venue dates except AICAS/APCCAS 2027 (VLSID 2028, ISCAS 2028, DATE 2028, CARRV, tinyML Symposium, RISC-V Summit posters) | Schedule | Prior-year patterns only |

**Quarterly re-search routine (run in the first week of Jan, Apr, Jul and Oct 2027, and again two weeks before each submission).** Run these queries on Google Scholar (sorted by date, with alerts), IEEE Xplore, the ACM DL, DBLP and the arXiv cs.AR listing:

- `"precision escalation" OR "precision on demand" accelerator confidence`
- `"bit-shareable" OR "switchable precision" "partial sum" reuse`
- `"early exit" hardware accelerator "time series" OR vibration OR "keyword spotting" energy measured`
- `"energy-aware" OR "energy harvesting" "dynamic precision" NPU`
- `"static mixed precision" cascade confidence energy`
- `"zero gating" OR "operand isolation" "systolic array" sparsity "break-even"`
- `"precision-scalable" MLPerf Tiny "energy per inference"`
- `"custom instruction" "memory-mapped" accelerator coupling RISC-V energy tinyML`
- `CV-X-IF OR "eXtension interface" accelerator comparison MMIO`
- `"open-source" FPGA RISC-V NPU "MLPerf Tiny" energy`
- `"on-device learning" NPU anomaly detection RISC-V integer`
- `"wake-up" cascade "single accelerator" always-on keyword spotting`

Also check, each quarter, the publication lists of the groups most likely to scoop you: S. K. Vishvakarma (IIT Indore), M. Verhelst (KU Leuven), M. Själander and Y. Umuroglu (NTNU), M. Magno (ETH Zurich), G. Masera and M. Martina (PoliTo), C. Frenkel (TU Delft), D. Palossi (IDSIA) and the X-HEEP team (EPFL). Check the ISSCC, VLSI Symposium, DATE, DAC and AICAS programs when they appear.

---

## Conclusion

The round-2 check reframes what "novel" means for NeuralRV. In December 2026 the mechanisms (gating, precision switching, early exit, cascades, coupling choices) are all published. The open questions are **whether they still pay once real data, real utilization and real measurement are included**. The most important single finding is that the repo's own escalation design, with its full W8A8 re-run and separate INT4 weight copy, repeats the accounting that makes the 2026 Springer cascade lose to static mixed precision. Its bit-split multiplier, however, is one layout change away from the fix: nibble-plane weights whose escalation adds only the low-nibble partial sums. That turns a gap a critic could close with one citation into a testable hardware claim.

The second insight is strategic. The repo already holds "negative" data: zero-skip gains 1–6% post-layout, the adaptive core costs +24% in dense INT8, and the legacy NPU is slower than the CPU. The 2026 literature (MaskPE's 12–14%, the memory-wall benchmark) is converging on the same message, so these results are assets, not embarrassments. A student who publishes measured break-even maps, beats or honestly fails to beat a static mixed-precision baseline, and checks post-layout estimates against Tiny Tapeout silicon will have a thesis that is narrower than "a novel adaptive NPU", but much harder to dismiss.

---

## References

**Project evidence (primary, repo-relative)**
- NeuralRV repo, README.md (status table, withdrawn claims)
- NeuralRV repo, TESTING.md (test status, end-to-end cycles)
- NeuralRV repo, litex/RESULTS.md (loose vs tight coupling, cycles) [Sim]
- NeuralRV repo, sim/npu_v2/RESULTS.md (adaptive VMM area, model energy, toggles) [Model est.]
- NeuralRV repo, asic/README.md (SKY130 RTL-to-GDS, post-layout power, TT fit) [Post-layout est.]
- NeuralRV repo, models/vibration/RESULTS.md (early-exit sweep) [Synthetic data]
- NeuralRV repo, docs/TIMING_REPORT.md; docs/AREA_REPORT.md; rtl/npu_v2/README.md

**Gap 1 and Gap 2**
- Khan, Logesh L, Misri, Precision on Demand, arXiv 2611.14418 — https://arxiv.org/abs/2611.14418 ; code https://github.com/JazzyJJ0601/precision-escalation
- Bezaitis, Umuroglu, Liu, Själander, Towards Bit-Shareable Inference on Microcontrollers, DATE 2026 — https://past.date-conference.com/proceedings-archive/2026/DATA/201.pdf
- Lokhande, Vishvakarma, POLARON, arXiv 2506.08785 — https://arxiv.org/html/2506.08785v1
- Sharma, Khan, Vishvakarma, SLICE-CiM, arXiv 2610.37601 — https://arxiv.org/abs/2610.37601
- Springer 2026 input-adaptive cascade (title/authors to confirm), DOI 10.1007/s44443-026-01526-4 — https://link.springer.com/article/10.1007/s44443-026-01526-4
- Zygarde, ACM IMWUT 2020 — https://dl.acm.org/doi/10.1145/3411808 ; FreeML, EWSN 2024 — https://ewsn.org/file-repository/ewsn2024/ewsn24-final16.pdf ; intermittent RL inference — https://dl.acm.org/doi/10.1145/3814956
- Crupi, Lamberti, Giusti, Palossi, Adaptive AI multi-exit TinyML, arXiv 2609.11939 — https://arxiv.org/abs/2609.11939 ; https://arxiv.org/html/2609.11939v1
- Zniber, Symons, Karrakchou, Verhelst, Ghogho, arXiv 2512.04705 — https://arxiv.org/html/2512.04705v2
- Hussein, Nelson, Bhat, Sensor-Aware Classifiers, arXiv 2407.08715 — https://arxiv.org/abs/2407.08715
- Liang, Chao, Chung, Sensors 25(15):4867 — https://doi.org/10.3390/s25154867
- Motor-decoding early exit (unread) — https://mail.scholarbro.com/p/500936-early-exit-as-an-energy-strategy-for-motor-decoding-on-edge-hardware
- SPARQ, arXiv 2603.14380 — https://arxiv.org/html/2603.14380 ; AEBNAS, arXiv 2512.10671 — https://arxiv.org/abs/2512.10671

**Gap 3 and Gap 5**
- Chen, Krishna, Emer, Sze, Eyeriss, JSSC 2017 — https://people.csail.mit.edu/emer/media/papers/2017.01.jssc.eyeriss_design.pdf
- Shih, Mummidi, Elhaissouni, Kundu, MaskPE, arXiv 2611.26432 — https://arxiv.org/abs/2611.26432
- Gohel, Gundrapally, Choi, Electronics 15(11):2492 — https://doi.org/10.3390/electronics15112492
- Badar, Wankhede, Khanchandani, IJCRT 14(12) — https://ijcrt.org/viewpaperforall.php?paper=IJCRT2612366
- sparse-sa-sky130 repo — https://github.com/HiteshKumar2805/sparse-sa-sky130
- Ibrahim, Mei, Verhelst, PSMA survey, arXiv 2108.04773 — https://ar5iv.labs.arxiv.org/html/2108.04773
- Camus, Mei, Enz, Verhelst, JETCAS 2019 — https://ieeexplore.ieee.org/document/8887521/
- Jain et al., TinyVers, arXiv 2301.03537 (JSSC DOI 10.1109/JSSC.2023.3236566) — https://arxiv.org/html/2301.03537v1
- Bonazzi et al., TinyML Hits the Memory Wall, arXiv 2611.03392 — https://arxiv.org/abs/2611.03392
- KU Leuven precision-scalable MX datapaths, arXiv 2511.06313 — https://arxiv.org/pdf/2511.06313
- Antmicro, peak/glitch power with OpenROAD (2026) — https://antmicro.com/blog/2026/08/peak-glitch-scoped-power-estimation-with-openroad

**Gap 4 and Gap 8**
- Dolmeta, Piscopo, Martina, Masera, RISC-V Summit Europe 2025 abstract — https://riscv-europe.org/summit/2025/media/proceedings/2025-05-13-RISC-V-Summit-Europe-P3.2.03-DOLMETA-abstract.pdf ; DOI https://doi.org/10.1145/3706594.3726969
- TU Dresden, Configurable RISC-V Co-Processor, ACM TRETS 2026 — https://fis.tu-dresden.de/portal/en/publications/a-configurable-riscv-coprocessor-with-instructioncontrolled-streambased-accelerators(5cdd69b7-53aa-4379-8990-bd0e8b0d5054).html
- ACM DOI 10.1145/3815187 (unread) — https://dl.acm.org/doi/full/10.1145/3815187
- Yildirim, Ozturk, arXiv 2511.21232 — https://arxiv.org/abs/2511.21232
- Cota, Mantovani, Di Guglielmo, Carloni, DAC 2015 — https://users.cs.duke.edu/~lkw34/papers/accelerator-coupling-dac2015.pdf
- Antonio et al., SNAX, arXiv 2508.14582 — https://ar5iv.labs.arxiv.org/html/2508.14582
- Prakash et al., CFU Playground — https://arxiv.org/pdf/2201.01863 ; repo https://github.com/google/CFU-Playground
- MLPerf Tiny v1.4 — https://mlcommons.org/2026/07/mlperf-tiny-v1-4-results/ ; v1.3 — https://mlcommons.org/2025/09/mlperf-tiny-v1-3-results/
- Borras et al., arXiv 2206.11791 — https://arxiv.org/abs/2206.11791
- Banbury et al., MLPerf Tiny Benchmark — https://datasets-benchmarks-proceedings.neurips.cc/paper_files/paper/2021/file/da4fb5c6e93e74d3df8527599fa62642-Paper-round1.pdf

**Gap 6 and Gap 7**
- den Blanken, Frenkel, Chameleon, arXiv 2505.24852 (JSSC DOI 10.1109/JSSC.2025.3645640) — https://arxiv.org/abs/2505.24852
- ROHM ML63Q2500 — https://www.rohm.com/media/250319 ; https://www.mouser.in/en/new/rohm-semiconductor/rohm-ml63q2500-mcus/
- Sunaga, Kondo, Matsutani, arXiv 2203.01077 — https://arxiv.org/html/2203.01077v4
- Tin-Tin, arXiv 2504.09405 — https://arxiv.org/html/2504.09405v1 ; FQT on Cortex-M, arXiv 2407.10734 — https://arxiv.org/html/2407.10734v1
- FSL-HDnn, arXiv 2512.11826 — https://arxiv.org/pdf/2512.11826
- Rossi et al., Vega, arXiv 2110.09101 — https://arxiv.org/abs/2110.09101
- Giraldo et al., Vocell — https://lirias.kuleuven.be/retrieve/567109
- Solanki et al., ATM-Net, arXiv 2502.09822 — https://arxiv.org/html/2502.09822v1
- Kraken, arXiv 2209.01065 — https://arxiv.org/pdf/2209.01065
- US Patent 11664012 — https://image-ppubs.uspto.gov/dirsearch-public/print/downloadPdf/11664012

**Platforms, ISA, tapeout and venues**
- LiteX 2026.08 — https://github.com/enjoy-digital/litex/releases/tag/2026.08 ; VexRiscv wrapper — https://github.com/enjoy-digital/litex/blob/master/litex/soc/cores/cpu/vexriscv/core.py
- VexRiscv — https://github.com/SpinalHDL/VexRiscv ; VexiiRiscv performance — https://spinalhdl.github.io/VexiiRiscv-RTD/master/VexiiRiscv/Performance/index.html ; NaxRiscv — https://spinalhdl.github.io/NaxRiscv-Rtd/main/NaxRiscv/performance/index.html
- X-HEEP TinyAI, arXiv 2508.16959 — https://arxiv.org/pdf/2508.16959 ; core-v-xif rc.2 — https://github.com/openhwgroup/core-v-xif/blob/v1.0.0-rc.2/docs/source/intro.rst ; CV32E40X X-interface — https://cv32e40x-user-manual.readthedocs.io/en/latest/x_ext.html
- RISC-V P extension v0.6 — https://github.com/riscv/riscv-p-spec/releases/tag/v0.6 ; matrix extensions status — https://fprox.substack.com/p/risc-v-matrix-extensions
- LibreLane 3.0 — https://fossi-foundation.org/librelane/blog/2026-03-25-website_release_3-0
- Tiny Tapeout shuttles — https://tinytapeout.com/chips/ ; news — https://tinytapeout.com/news/ ; IHP shipping terms — https://www.hackster.io/news/tiny-tapeout-opens-an-ihp-shuttle-for-your-open-source-chip-designs-but-beware-the-new-terms-77e0b292cae4
- C2S MPW-VI — https://c2s.gov.in/MPW-VI_through_ChipIN.jsp ; C2S progress — https://www.inelectronics.co.uk/indias-c2s-programme-reaches-254-chip-tape-outs/
- AICAS/APCCAS 2027 CFP — https://ieee-cas.org/files/ieeecass/2026-11/aicas_apccas_cfp-final.pdf
- VLSID CFP — https://vlsid.org/call-for-papers/ ; ISCAS 2027 CFP — https://2027.ieee-iscas.org/call-for-papers
- Horowitz, Computing's Energy Problem, ISSCC 2014 — https://pages.cs.wisc.edu/~markhill/restricted/isscc2014_horowitz_power_scaling.pdf
