# Turn NeuralRV into a measured, adaptive edge-AI platform

**Bottom line.** NeuralRV is an unusually broad student SoC. It has dual RV32IM cores, caches, a 2D DMA, a 13-slave AXI4 crossbar, an NPU, a bootloader and a compiler. Today, though, it cannot be compared with anyone else's work, because **none of its headline numbers are measured and several are wrong**. The RTL contains a 4x4 INT8 array, not the 16x16 the documents describe. The design fails timing at 50 MHz by 19.5 ns, so it runs at 12.5 MHz, which gives **0.4 GOPS peak** against the documented 25.6 GOPS. Power has never been measured. The literature shows that big-node, high-TOPS/W silicon is already covered by the PULP group at ETH Zurich and Bologna and by commercial vendors. The openings a student can credibly fill lie elsewhere: **runtime adaptation of a small accelerator driven by confidence and energy state, measured end to end in µJ per inference on a real 1D sensor task**, plus honest system-level accounting and a fully open, reproducible RTL-to-C stack. The recommended flagship is a **confidence- and energy-adaptive vector-matrix unit (VMM) with hardware early exit, running duty-cycled always-on vibration anomaly detection, with keyword spotting as the MLPerf Tiny comparison**. Make the "Arduino-like" experience real by moving the host CPU and SoC plumbing to **VexRiscv + LiteX**. Keep the NPU as your own reusable IP with both a loose (bus) port and a tight (custom-instruction) port, and turn the comparison between the two into a research result. Then tape out a small NPU slice through Tiny Tapeout (GF180 or SKY130) or India's C2S/SCL 180 nm programme before graduating in April 2028.

> **How to read this report.** It is written to be self-contained, so you can carry it to another computer or paste it into another AI assistant. Jargon is defined the first time it appears. Statements tagged **[Unverified]** come from background knowledge or from pages that could not be fully read during the research; check them before you quote them in a paper. Statements tagged **[Inference]** are this report's own reasoning or arithmetic, not a published fact. Facts about your own design come from a direct audit of the NeuralRV source files and Quartus reports, cited as "NeuralRV source audit".

---

## 1. NeuralRV today runs at 0.4 GOPS, not the 25.6 GOPS its documents claim

### What the source code actually contains

A short glossary first. A **MAC** (multiply-accumulate) is one multiply plus one add, and is conventionally counted as 2 "operations". **GOPS** means billions of operations per second. **TOPS/W** means trillions of operations per joule, i.e. energy efficiency. An **LE** (logic element) is the basic logic cell of an Intel/Altera Cyclone IV FPGA. **Slack** is how much time a signal has to spare before the next clock edge; negative slack means the circuit is too slow for that clock.

The NeuralRV source audit found that `npu_systolic_array.v` defaults to **ARRAY_SIZE = 4**. Despite its name, it is a **weight-stationary matrix-vector unit**: weights stay in place, and one activation element is broadcast per step to four INT32 accumulators. A classic systolic array passes data in a wavefront from cell to cell, which this design does not do. It has bias, ReLU/LeakyReLU and a piecewise sigmoid. An `enable_sparsity` input exists, but there is **no operand isolation or clock gating**, so zero values still toggle the logic and burn power. The Quartus fit on the DE2-115 (Cyclone IV EP4CE115) uses **84,620 of 114,480 LEs (74%)**, 48,241 registers, 112 9-bit multiplier elements and 524,288 memory bits. **Setup slack at 50 MHz is −19.512 ns** (total negative slack −493,607 ns), and recovery slack is also negative. The top wrapper makes a 12.5 MHz clock by dividing 50 MHz with a 2-bit counter. That is a known anti-pattern; the fix is a PLL or a clock enable (Section 8). The firmware comments still assume 50 MHz.

There are system-level problems too. Peripherals S8–S12 (L2 MESI cache, SD/MMC, Ethernet, QSPI, MIPI CSI-2) are **AXI stubs that return 0xDEADBEEF**. The two cores have no cache coherency, and the firmware only uses CPU0. Addresses disagree between `soc_top_pipeline.v` comments, `soc.h` (DMA at 0x8000_6000) and the docs, and the `.qsf` project file points at archived files. On the software side, the compiler handles only Gemm/MatMul/Relu. It uses a single per-tensor symmetric scale (127/max|W|) and casts INT32 to INT8 with **no requantization**. It has no Conv2D, im2col, pooling or multi-tile scheduling. The demo is a 16→16→2 MLP for DHT11 temperature/humidity anomalies (NeuralRV source audit).

### The credibility problem to fix first

The README, `npu_driver.h` and your IEEE-style case study describe a **16x16 array, 25.6 GOPS at 50 MHz, 94.2% MAC utilization and "<420 mW"**. None of these is supported by the RTL or by any measurement, and the power figure is an estimate built from Horowitz's energy table (NeuralRV source audit). The arithmetic is simple. A 4x4 array is 16 MAC/cycle, so at 12.5 MHz you get 16 × 12.5 M × 2 = **0.4 GOPS peak**, and at 50 MHz 1.6 GOPS **[Inference]**. Any reviewer, interviewer or professor who opens the Verilog will see 4x4 within a minute. **Correct every document before you show the project to anyone.** State "4x4 INT8, 0.4 GOPS peak at 12.5 MHz, power not yet measured". An honest small number is worth far more than an impressive false one.

### Where that sits against the state of the art

The table compares like with like where possible and says how each number was obtained. Never put FPGA watts and ASIC TOPS/W side by side without labelling them.

| Design (class) | Precision | Array / compute | Clock | Peak GOPS | Efficiency | Area / resources | How obtained |
|---|---|---|---|---|---|---|---|
| **NeuralRV today** (FPGA, Cyclone IV) | INT8 | 4x4 = 16 MAC | 12.5 MHz (fails 50 MHz) | **0.4** | unknown | 84.6k LE, whole SoC; ≈0.005 GOPS/kLE | RTL + Quartus fit; power **not measured** |
| NeuralRV as documented | INT8 | "16x16" | "50 MHz" | "25.6" | "<420 mW" | — | **Not backed by RTL; estimate only** |
| Zynq-7020 RISC-V + GEMM ISA extension, 2025 ([arXiv 2511.06955](https://arxiv.org/pdf/2511.06955)) | INT16 | GEMM unit | 50 MHz (timing met) | 6.4 | ≈3 GOPS/W board **[Inference]** | accelerator 9,370 LUT + 96 DSP | Board power measured, 1.85–2.14 W |
| CFU Playground KWS on Fomu iCE40 ([arXiv 2201.01863](https://ar5iv.arxiv.org/html/2201.01863)) | INT8 | VexRiscv + custom-instruction unit | 12 MHz | — | not reported | 5,280-LC FPGA | 75x speedup, energy never measured |
| Gemmini 16x16 ([PDF](https://alonamid.github.io/papers/gemmini-arxiv-1911.09925.pdf)) | INT8→INT32 | 256 MAC systolic | 500 MHz | 256 **[Inference]** | ≈0.8 TOPS/W **[Inference]** | 1.34 mm², 321.7 mW, 16 nm | Post-place-and-route estimate |
| PULP Vega ([arXiv 2110.09101](https://arxiv.org/abs/2110.09101)) | INT8 | 10 RISC-V cores + HW conv engine | — | 32.2 | 1.3 TOPS/W (HW), 615 GOPS/W (SW) | 22 nm FDX, ~16 mm² | Silicon measurement |
| PULP Siracusa ([ESSERC'24 slides](https://pulp-platform.org/docs/esserc2024/BeniniESSERC09-24final.pdf)) | INT8 | cluster + N-EUREKA NPU | — | 698 | 2.68 TOPS/W | 16 nm, ~10 mm² | Silicon |
| STM32N6 ([ST blog](https://blog.st.com/?p=42931)) | INT8 | Neural-ART, ~300 MACs | M55 @ 800 MHz | 600 | 3 TOPS/W | 16 nm | Vendor claim |
| MAX78000 KWS20 ([ADI app note](https://www.analog.com/en/resources/app-notes/developing-power-optimized-apps-on-the-max78000.html)) | INT8 | CNN accelerator | CNN 50 MHz | — | **≈140 µJ, 2 ms per inference** | MCU | Board-level measurement |
| Syntiant NDP120 KWS ([EE Times Asia](https://www.eetasia.com/syntiant-leads-tinyml-benchmark-results/)) | — | dedicated NN core | 30–100 MHz | — | **35.29–49.59 µJ per inference** | — | MLPerf Tiny submission |
| TinyVers ([arXiv 2301.03537](https://arxiv.org/pdf/2301.03537)) | INT8/4/2 | 8x8 precision-scalable | — | — | 193 µW KWS always-on; 9.5 µW duty-cycled | 22 nm FDX | Silicon |

Three points stand out. First, NeuralRV is not even competing in the same league as ASICs, and should not try to. Its fair comparison class is FPGA RISC-V + accelerator work, which typically reports **about 1–10 GOPS at 50–150 MHz using roughly 10k LUTs for the accelerator and about 2 W of board power** ([arXiv 2511.06955](https://arxiv.org/pdf/2511.06955)). Second, even inside that class, NeuralRV's whole-SoC density (≈0.005 GOPS/kLE) is **one to two orders of magnitude below** the Zynq design's accelerator (≈0.68 GOPS/kLUT) **[Inference]**. The comparison is loose, because a Xilinx 6-input LUT is roughly 1.6–2 Cyclone IV LEs **[Unverified]**, and because NeuralRV's figure includes cores, crossbar, caches and DMA. The gap comes mostly from the clock and from logic spent outside the array, not from the MACs themselves. Third, the currency the tinyML world uses is **energy per inference on a named model**: MAX78000 spends ≈140 µJ on keyword spotting, Syntiant ≈35 µJ, and the 22 nm Kraken ternary engine about 6 µJ ([ESSERC'24 slides](https://pulp-platform.org/docs/esserc2024/BeniniESSERC09-24final.pdf)). NeuralRV has no such number yet. Producing one is your first real milestone.

One correction for your notes: **ESP32-S3 is an Xtensa LX7 chip, not RISC-V**. ESP32-P4 is the dual-core RISC-V part with AI/SIMD extensions **[Unverified, but widely documented]**.

---

## 2. The literature splits into six camps, and only some of them leave room for a student

### Academic RISC-V AI SoCs: the PULP family sets the bar

The Parallel Ultra-Low-Power (PULP) platform from ETH Zurich and the University of Bologna dominates academic RISC-V edge-AI silicon. Its measured chips run at **about 30–700 GOPS and 0.7–2.7 TOPS/W at 8-bit, in 16–22 nm, at 9–25 mm²** ([ESSERC'24 slides](https://pulp-platform.org/docs/esserc2024/BeniniESSERC09-24final.pdf)). Vega pairs 10 RISC-V cores with **a 1.7 µW fully retentive "cognitive sleep" mode** and two separate ML accelerators, one for sleep and one for active mode ([arXiv 2110.09101](https://arxiv.org/abs/2110.09101)). Marsellus adds a 2–8-bit reconfigurable engine reaching **637 GOPS and 12.4 TOPS/W at 2-bit**, plus adaptive body biasing for a 30% speed boost ([arXiv 2305.08415](https://arxiv.org/abs/2305.08415v3)). Kraken combines a cluster, a spiking engine and a ternary CNN engine (CUTIE: 6 µJ/inference, 110 mW) ([ESSERC'24 slides](https://pulp-platform.org/docs/esserc2024/BeniniESSERC09-24final.pdf)). Gemmini from Berkeley is the reference "systolic array + RISC-V host" generator. Its key lesson for you is that **whole-network speedup on MobileNet was only 6–18x even though single layers ran hundreds of times faster**, because depthwise layers starve a systolic array ([Gemmini](https://alonamid.github.io/papers/gemmini-arxiv-1911.09925.pdf)). **Treat end-to-end numbers as the real result and kernel speedup as a footnote.**

### Commercial MCU NPUs: ≈0.1–0.6 TOPS at ≈3 TOPS/W, judged by MLPerf Tiny

Commercial parts such as STM32N6 (600 GOPS, 3 TOPS/W, 16 nm) ([ST blog](https://blog.st.com/?p=42931)) and MAX78000 are judged on MLPerf Tiny. MLPerf Tiny is the industry benchmark suite for tiny ML. It has four tasks: keyword spotting (DS-CNN on Speech Commands, 90% top-1 target), visual wake words (MobileNetV1-0.25, 80%), image classification (ResNet on CIFAR-10, 85%) and anomaly detection (an autoencoder on ToyADMOS, AUC 0.85) ([MLPerf Tiny, arXiv 2106.07597](https://ar5iv.arxiv.org/html/2106.07597)). The April 2024 round had **91 performance and 18 energy results**, and its submitters were Bosch, Kai Jiang, Qualcomm, Renesas, ST, Skymizer and Syntiant ([MLCommons](https://mlcommons.org/2024/04/mlperf-tiny-v1-2-results/)). No RISC-V AI MCU vendor (Kendryte, Bouffalo, Sophgo, Espressif) appears among them, although an Andes RISC-V SoC was submitted in an earlier round ([EE Times Asia](https://www.eetasia.com/syntiant-leads-tinyml-benchmark-results/)). The only open FPGA submission found is the hls4ml codesign work ([UW PDF](https://people.ece.uw.edu/hauck/publications/TinyML.pdf)). Exact model sizes matter for your memory plan. The anomaly-detection autoencoder has **269,992 parameters but only 269,156 MACs**, which makes it purely memory-bound. DS-CNN has 24,908 parameters and **2.7 M MACs** ([EdgeMark, arXiv 2502.01700](https://arxiv.org/pdf/2502.01700)). The original MLPerf paper lists 38.6K parameters for DS-CNN, so check which variant you use.

### FPGA RISC-V + accelerator papers: crowded, but rarely rigorous

Your closest competitors by title are a 2026 Springer paper, "FPGA validated RISC-V system on chip with a custom systolic array accelerator for edge AI inference" ([Springer](https://link.springer.com/article/10.1007/s44163-026-02003-7)), a 2025 secure RISC-V SoC with a CNN accelerator ([ResearchGate](https://www.researchgate.net/publication/396973265_An_FPGA-Based_Secure_and_Privacy-Aware_RISC-V_SoC_with_a_CNN_Accelerator_for_Edge_AI)), and an ECG custom-instruction accelerator ([MDPI Sensors 2026](https://www.mdpi.com/1424-8220/26/23/7731)). **Their numbers could not be read during this research. Read them yourself first, because they define how "novel" a plain RISC-V + array SoC is.** A student GitHub project already pairs PicoRV32 with a Verilog accelerator for bearing-fault detection and claims a 147x speedup ([GitHub](https://github.com/Nitin-Shukla-eng/AI-Accelerator-on-FPGA)). So **"RISC-V + accelerator + CWRU vibration dataset" on its own is not novel**. The well-measured recent Zynq paper offers only a qualitative checklist against prior FPGA work, not a normalized table ([arXiv 2511.06955](https://arxiv.org/pdf/2511.06955)). That shows how weak comparative rigor is in this space, and rigor is an opening for you.

### Low-power micro-architecture: data movement dominates, not the multiplier

Energy at this scale is dominated by moving data, not by arithmetic. At 45 nm, a 16-bit multiply costs **0.62 pJ, a 4K-word SRAM read 8 pJ and a DRAM access 640 pJ**, so one DRAM read costs about 1000 multiplies ([Pedram et al., arXiv 1602.04183](https://ar5iv.labs.arxiv.org/html/1602.04183)). Horowitz's widely used table gives 0.2 pJ for an 8-bit multiply, 0.03 pJ for an 8-bit add, about 10 pJ for an 8 KB SRAM read and 1.3–2.6 nJ for DRAM ([Horowitz ISSCC 2014](https://pages.cs.wisc.edu/~markhill/restricted/isscc2014_horowitz_power_scaling.pdf); [values gist](https://gist.github.com/V0XNIHILI/2b6fa61edd4c06d9ffce5551065124c1)). In MIT's Eyeriss chip, buffers and the on-chip network used **up to 45% of power while the ALUs used under 10%**. Gating the datapath on zero activations ("data gating") saved **45% of PE power** ([Eyeriss JSSC 2017](https://people.csail.mit.edu/emer/media/papers/2017.01.jssc.eyeriss_design.pdf)). This applies directly to your `enable_sparsity` flag, which today skips cycles but gates nothing.

**Precision-scalable MAC arrays (PSMAs)**, where one 8-bit multiplier can act as two 4-bit or four 2-bit ones, have been benchmarked across 72 designs. A KU Leuven study found that **output-sharing is the key to efficiency, BitBlade-style designs win at 200 MHz and bit-serial designs win at 1 GHz** ([Ibrahim et al., arXiv 2108.04773](https://ar5iv.labs.arxiv.org/html/2108.04773)). That study assumed ideal full utilization and explicitly left small, poorly utilized workloads for future work. **N:M structured sparsity** (only N of every M weights are non-zero) on a RISC-V MCU gave 2.1–3.4x software speedup with a 5%-area ISA extension, but **no energy was measured** ([Danieli et al., arXiv 2503.06183](https://arxiv.org/html/2503.06183v2)). **Analog in-memory compute** advertises peaks near 1800 TOPS/W, but those macro numbers are "not representative", models miss by ~15%, ADCs measure up to 4x their modeled energy, and leakage is ignored ([Houshmand et al., arXiv 2305.18335](https://arxiv.org/pdf/2305.18335)). It is a poor first-ASIC choice for a student. **On-device learning** works on RISC-V clusters: a ResNet8 training step takes 17.1 ms in FP16 on GAP9 ([Nadalini et al., arXiv 2305.19167](https://arxiv.org/pdf/2305.19167)). It is limited to batch size 1, and its FC kernels are weak.

### Always-on, early-exit and adaptive inference: algorithms exist, hardware support is thin

TinyVers (22 nm) is the model for hierarchical power modes. It has a 1.7 µW deep sleep, wake-up in 650 ns to 788 µs, **193 µW always-on keyword spotting and 9.5 µW duty-cycled machine monitoring** ([arXiv 2301.03537](https://arxiv.org/pdf/2301.03537)). Early exit means stopping inference at an intermediate "exit head" once the network is confident. An ETH/IDSIA 2026 study on GAP9 cut MobileNetV2 compute by **41% and energy from 2.1 to 1.6 mJ per frame for ≈1% accuracy loss**. It used a static softmax threshold, a single platform, vision only, and software scheduling ([arXiv 2609.11939](https://arxiv.org/pdf/2609.11939)). FreeML picks the exit depth from harvested energy on an MSP430, again in software ([arXiv 2405.10426](https://arxiv.org/html/2405.10426v1)). POLARON switches between fixed-point, float and posit formats per layer, but **offline**, based on a precomputed sensitivity score ([arXiv 2506.08785](https://arxiv.org/html/2506.08785v1)). Per-layer DVFS (dynamic voltage and frequency scaling) on an STM32 saved up to 25.2% energy, but only for CPU-only inference ([arXiv 2407.03711](https://arxiv.org/html/2407.03711v1)).

### Platforms and tools: X-HEEP, LiteX and the death of microTVM

**X-HEEP** (EPFL) is the open RISC-V microcontroller generator built for low-power accelerator research. It has power domains, clock and power gating, memory retention, and a standard accelerator interface (XAIF, plus CV-X-IF). In 65 nm it measures 0.15 mm² and 29 µW of leakage, 84% of which comes from memory ([arXiv 2508.16959](https://arxiv.org/html/2508.16959v1)). **LiteX** builds complete FPGA SoCs around VexRiscv and supports the DE2-115 board ([LiteX](https://github.com/enjoy-digital/litex); [board list](https://github.com/tcal-x/litex-boards)), but it has no power management. On the compiler side, **Apache TVM removed Relay in v0.20, and microTVM and UMA went with it**. TVM is no longer a sensible student target ([TVM v0.20 notes](https://newreleases.io/project/github/apache/tvm/release/v0.20.0); [TVM forum](https://discuss.tvm.apache.org/t/questions-regarding-the-future-development-of-microtvm/17926)). The live options are TFLite Micro with custom kernels, and DORY/Deeploy-style compilers ([Deeploy](https://pulp-platform.github.io/Deeploy/tutorials/introduction.html)).

---

## 3. Eight gaps NeuralRV can fill, ranked, and the crowded ideas to avoid

The ranking weighs evidence that a gap exists, its fit with what NeuralRV already has, its feasibility in 15 months, and how much it would impress reviewers and employers. "Author-stated" means the cited paper's own authors list the gap as future work, which is the strongest evidence available. "Inferred" means this report deduces it from what the papers lack. Absence in the papers read here is not proof of absence, so run an IEEE Xplore / DATE / DAC search for each before you claim novelty.

| Rank | Gap | Evidence | Crowding | Feasibility for you |
|---|---|---|---|---|
| 1 | **Runtime precision/width escalation in a small VMM, triggered by a hardware confidence signal and an energy-state input, on 1D time series** | Inferred. POLARON is offline ([arXiv 2506.08785](https://arxiv.org/html/2506.08785v1)); GAP9 multi-exit uses a static threshold, vision only ([arXiv 2609.11939](https://arxiv.org/pdf/2609.11939)); TinyVers has scalable precision but no confidence policy ([arXiv 2301.03537](https://arxiv.org/pdf/2301.03537)) | Moderate. "Dynamic precision" exists for large NPUs | Medium: splittable multiplier, comparator, CSRs |
| 2 | **Hardware-supported early exit on a tiny NPU** (exit heads on the same array, a "stop" CSR that halts DMA and gates the NPU) | Author-stated limits in the GAP9 work: static τ, software, vision-only ([arXiv 2609.11939](https://arxiv.org/pdf/2609.11939)) | Algorithm: medium. Tiny-NPU hardware with measured energy: low | Low–medium |
| 3 | **Measured energy of zero-skipping vs real operand isolation/clock gating at 4x4 INT8 scale** (where INT32 accumulator registers may dominate) | Inferred from Eyeriss's 45% at large scale ([JSSC 2017](https://people.csail.mit.edu/emer/media/papers/2017.01.jssc.eyeriss_design.pdf)); N:M energy unmeasured, FPGA prototype is the authors' stated future work ([arXiv 2503.06183](https://arxiv.org/html/2503.06183v2)) | Low at this scale | High: cheap RTL change, needs a good power flow |
| 4 | **Loose (bus + DMA) vs tight (custom-instruction) coupling of the same INT8 array on the same core and FPGA** | No such paper found ([CFU Playground](https://ar5iv.arxiv.org/html/2201.01863); [X-HEEP](https://arxiv.org/html/2508.16959v1)) | Low | High once on VexRiscv |
| 5 | **PSMA behaviour under real, poorly utilized tiny-layer workloads** | Author-stated ([arXiv 2108.04773](https://ar5iv.labs.arxiv.org/html/2108.04773)) | Precision-scalable MACs in general: **crowded** | Medium |
| 6 | **On-device last-layer/threshold personalization for motor anomaly detection on a small custom NPU** | Author-stated limits: batch-1, weak FC kernels ([arXiv 2305.19167](https://arxiv.org/pdf/2305.19167)); drift adaptation listed as open ([arXiv 2612.07995](https://arxiv.org/pdf/2612.07995)) | Cortex-M versions exist ([arXiv 2407.10734](https://arxiv.org/html/2407.10734v1)) | Medium; strong demo |
| 7 | **One precision-scalable VMM serving both the always-on wake-up path (low bits) and the full inference path** (Vega needs two accelerators) | Inferred from Vega ([arXiv 2110.09101](https://arxiv.org/abs/2110.09101)) | Low | Medium; FPGA cannot show voltage effects |
| 8 | **Open, reproducible FPGA RISC-V + NPU baseline with MLPerf Tiny energy and normalized PPA tables** | Few FPGA/RISC-V MLPerf Tiny entries ([MLCommons](https://mlcommons.org/2024/04/mlperf-tiny-v1-2-results/); [hls4ml](https://people.ece.uw.edu/hauck/publications/TinyML.pdf)); energy methodology itself called immature ([arXiv 2611.07264](https://arxiv.org/pdf/2611.07264)) | Low | High; mostly measurement discipline |

**Avoid making these the main thrust.** Several areas are already crowded or need resources you do not have. A generic "new precision-scalable MAC" now competes with a long list of TVLSI, TCAS and JSSC papers ([POLARON related work](https://arxiv.org/html/2506.08785v1)). A plain "RISC-V + CNN accelerator for CWRU/KWS" demo is done by students already ([GitHub](https://github.com/Nitin-Shukla-eng/AI-Accelerator-on-FPGA)). Software-only early exit is covered by FreeML, Zygarde and HarvNet ([arXiv 2405.10426](https://arxiv.org/html/2405.10426v1)). Approximate multipliers and voltage overscaling cannot be validated without silicon, and this research found no sourced numbers for them. Analog compute-in-memory carries ADC and modelling risk ([arXiv 2305.18335](https://arxiv.org/pdf/2305.18335)). Transformers or attention on tiny SoCs are hardware-heavy and pursued by large groups ([ETH](https://www.researchgate.net/publication/382884486_Toward_Attention-based_TinyML_A_Heterogeneous_Accelerated_Architecture_and_Automated_Deployment_Flow)). Two further ideas are possible but unverified as gaps: an intermittent-power NPU with tile-level checkpoints (needs an energy-harvesting rig) and secure/attested tinyML. Gaps 1, 2, 3 and 4 fit together into one story, and that combination is your flagship.

---

## 4. The flagship thesis: a confidence- and energy-adaptive VMM for always-on sensing

### The one-sentence thesis

*A tiny INT8 vector-matrix unit that runs cheap first (INT4 or half-array), checks its own confidence in hardware, escalates to INT8/full-array or stops early only when needed, and sleeps between events can cut energy per decision on always-on time-series sensing several-fold against a fixed INT8 accelerator, at iso-accuracy, measured end to end on an open RISC-V SoC.* The "several-fold" is a hypothesis to test, not a result. Report whatever you measure, including a null result.

### Why this application: vibration first, keyword spotting second

The best fits for a 4x4 array with kilobyte-scale buffers are 1D time-series models with under about 40 KB of weights **[Inference]**. A CWRU bearing-fault 1D-CNN has **36,390 parameters and 1.24 M MACs, reaches 98.9% accuracy on 10 classes, and takes 19 ms on a 480 MHz Cortex-M7** ([arXiv 2304.09100](https://ar5iv.labs.arxiv.org/html/2304.09100)). On 16 MACs/cycle at 50 MHz that is about 1.5 ms ideal **[Inference]**. DS-CNN keyword spotting (2.7 M MACs) would be about 3.4 ms ideal or 10–17 ms at realistic 20–33% utilization **[Inference]**. It also gives an MLPerf Tiny comparison against MAX78000 (≈140 µJ) and Syntiant (≈35 µJ). Motor and pump vibration monitoring is also a useful Indian story (farm pumps, small factories). Upgrading the DHT11 demo to an **ADXL345 or MPU6050 accelerometer on a real motor** is the lowest-risk step toward a product-like demo. The MLPerf anomaly-detection autoencoder is a good stress test for your 2D DMA, because its 270 KB of weights are each used once **[Inference]**. Avoid visual wake words: depthwise layers starve a matrix-vector array ([Gemmini](https://alonamid.github.io/papers/gemmini-arxiv-1911.09925.pdf); [depthwise accelerator, arXiv 2511.21232](https://arxiv.org/html/2511.21232)).

### What "adaptable VMM" should mean in RTL

"Adaptable VMM" in this report means a vector-matrix unit whose precision, active width, dataflow and on/off state can change at run time under software or hardware control. For NeuralRV, that means seven concrete RTL features **[Inference, built from the cited techniques]**.

**Precision modes.** Each 8-bit multiplier splits into two 4-bit products (and optionally four 2-bit), BitBlade-style. At tens of MHz, the Ibrahim taxonomy favours this kind of design over BitFusion-style splitting ([arXiv 2108.04773](https://ar5iv.labs.arxiv.org/html/2108.04773)). Your SRAM port and DMA must deliver 2–4x more operands per cycle in low-bit mode, or the extra MACs sit idle.

**Width gating.** Enable 1, 2 or 4 rows via clock enables. On an ASIC, use integrated clock-gating cells.

**True zero gating.** Hold multiplier inputs (operand isolation) and gate accumulator registers when an activation is zero, instead of only skipping a cycle. This is the Eyeriss data-gating idea ([JSSC 2017](https://people.csail.mit.edu/emer/media/papers/2017.01.jssc.eyeriss_design.pdf)).

**Hardware confidence unit.** After the exit-head layer, a small comparator tree computes the top-1 minus top-2 accumulator margin (or a cheap entropy proxy) and compares it with a threshold register.

**Energy-state input.** Add a CSR that software (or an ADC reading battery or supercapacitor voltage) writes. It sets the threshold and the allowed escalation level.

**Stop/escalate control.** If confident, the unit raises an "exit" interrupt, stops the DMA and gates the NPU clock. If not, it re-runs the layer at INT8 or continues to deeper layers.

**Optional dataflow switch.** Weight-stationary vs output-stationary per layer keeps wide INT32 partial sums local when that saves accumulator traffic ([Eyeriss ISCA 2016](https://people.csail.mit.edu/emer/media/papers/2016.06.isca.eyeriss_architecture.pdf)). Treat this as a stretch goal.

Make the unit **descriptor-driven**: the CPU writes a list of layer descriptors, and the NPU plus DMA run them without per-MAC CPU involvement. A programmable instruction costs about 70 pJ while the arithmetic it controls costs a few pJ ([Horowitz](https://pages.cs.wisc.edu/~markhill/restricted/isscc2014_horowitz_power_scaling.pdf)). Copy X-HEEP's accelerator-interface conventions (clock-enable/idle signals, interrupt, DMA hooks) so that power control is part of the interface ([X-HEEP](https://arxiv.org/html/2508.16959v1)).

### The system around it: duty-cycled cascade

The system is a cascade. Stage 0 is a timer that wakes the core and samples the accelerometer. Stage 1 runs on the CPU or NPU at INT4 with a tiny network. Stage 2 runs only if Stage 1 is unsure or flags a possible anomaly, using the full INT8 1D-CNN. Between events, everything except the timer and sensor interface is clock-gated. The two-stage idea has precedent in decision-tree-gated HAR on MCUs ([arXiv 2206.07652](https://ar5iv.arxiv.org/html/2206.07652)), but not with a hardware-adaptive NPU underneath. An optional fourth contribution is **last-layer personalization**: each motor learns its own "normal" by updating only the final layer or the anomaly threshold, run on the second core.

### What to measure, so the paper survives review

Report these measurements:
- **Accuracy vs µJ per decision Pareto curves** for fixed INT8, fixed INT4, adaptive, and adaptive + early exit.
- **Escalation rate** and **exit-layer histogram** on real data.
- **False-wake and miss rates** of the cascade.
- **Average power at realistic duty cycles** (e.g. 1 decision/s), split into active, idle and sleep.
- **Area and Fmax overhead of the adaptive logic** (LEs, registers, multipliers, plus an ASIC post-layout number from Section 9).
- **MAC utilization per layer type** and end-to-end vs kernel speedup against RV32IM software on the same SoC.
- The **same model on a Cortex-M4/M33 NUCLEO board** as a commercial baseline.

State the precision, clock, voltage and measurement method for every number.

---

## 5. Keep the NPU, adopt VexRiscv + LiteX for the host, and turn the coupling choice into a result

### The decision

**Adopt the hybrid.** Move the platform (CPU, bus, peripherals, boot, debug) to **VexRiscv on LiteX**. Keep and improve **your own NPU and DMA as reusable IP**. Keep your own 5-stage core as a documented baseline, and optionally as a tapeout candidate. The reasons are concrete. A full RV32IM VexRiscv with 4 KB caches takes **about 2,407 LUTs and reaches 131 MHz on Cyclone IV** (top-level synthesis, fastest speed grade), with **1.21 DMIPS/MHz and 2.30 CoreMark/MHz** ([VexRiscv README](https://github.com/SpinalHDL/VexRiscv)). A slower DE2-115 grade inside a real SoC will be lower, but plausibly well above 50 MHz **[Inference]**. That is about 3% of your current 84.6k LEs. It suggests NeuralRV's timing and area problems sit in the hand-made cores, crossbar and stubs, not in RV32IM itself **[Inference]**. LiteX then gives you UART, timers, SDRAM, SPI flash, Ethernet, SD card, a serial BIOS and Linux/RTOS paths, replacing your five stub slaves ([LiteX](https://github.com/enjoy-digital/litex)). The DE2-115 appears in the LiteX board list with a 50 MHz clock and 128 MB SDRAM, with Ethernet and SD marked "not validated" ([litex-boards fork](https://github.com/tcal-x/litex-boards)). This was checked on a fork, so confirm it upstream. Zephyr already has an upstream LiteX VexRiscv board ([Zephyr docs](https://docs.zephyrproject.org/latest/boards/enjoydigital/litex_vexriscv/doc/index.html)).

**What you give up.** You lose some "I wrote everything" credit, and you have to learn Scala/SpinalHDL. LiteX itself is Python and accepts plain Verilog modules, so your NPU can stay in Verilog ([LiteX](https://github.com/enjoy-digital/litex)). Keeping your own core in the repository as a comparison baseline, with its CoreMark, Fmax and LEs next to VexRiscv's, turns the switch into evidence of engineering judgement. **Do not migrate to VexiiRiscv now.** It is more capable (up to 5.24 CoreMark/MHz, dual issue, RV64) but still labelled "work in progress" ([VexiiRiscv](https://github.com/SpinalHDL/VexiiRiscv)). If low power is the thesis, use **X-HEEP as the architecture reference** for power domains and the accelerator interface, even though its FPGA targets are Xilinx boards ([X-HEEP](https://arxiv.org/html/2508.16959v1)). An alternative is a cheap Xilinx (Arty A7) or ECP5 board; Arty A7 is LiteX-supported and is what CFU Playground uses ([CFU Playground](https://ar5iv.arxiv.org/html/2201.01863)).

### Two ports on one NPU: the coupling study

Give the NPU two front ends.

**Loose coupling.** A bus slave with CSRs plus DMA master (Wishbone/AXI in LiteX). This is the style of most X-HEEP accelerators, which report **4–84x speedups** ([X-HEEP](https://arxiv.org/html/2508.16959v1)).

**Tight coupling.** A custom-instruction port. For VexRiscv this is a plugin or the CFU interface, which takes two registers in and returns one result and is called from C with `cfu_op(funct7, funct3, a, b)` ([CFU Playground](https://ar5iv.arxiv.org/html/2201.01863)). For portability, also implement the OpenHW **CV-X-IF**. It has issue, commit/kill, result and memory request/response sub-interfaces, cannot offload branches, and suggests a timing budget of about 20% core / 20% interconnect / 60% coprocessor ([CV32E40X manual](https://cv32e40x-user-manual.readthedocs.io/en/latest/x_ext.html)). CV-X-IF is the only one of these interfaces that is core-portable *and* has a memory path, which lets a VMM stream operands without its own DMA.

Then run the same layers both ways and report cycles, energy, area and lines of driver code. Two pieces of CFU Playground evidence show why this matters. Keyword spotting got 75x overall, but **only 3x came from the custom unit** and about 25x from CPU configuration, software and memory changes. MobileNetV2 1x1 convolutions ran 55x faster, yet the whole network only 3x ([CFU Playground](https://ar5iv.arxiv.org/html/2201.01863)). **No paper found compares loose and tight coupling of the same INT8 array on the same core and FPGA**, which is gap 4 in Section 3. Note also that today's design mixes both styles badly: a custom-0 opcode starts an AXI-slave NPU and then the core stalls, so it pays for the bus and gets no overlap (NeuralRV source audit; [Inference]).

For context, the standards-track "vector" route is RVV Zve32x through CV-X-IF (Vicuna, Spatz). Spatz cuts the energy of a 32-bit MAC to **7.9 pJ vs 13.1 pJ on scalar cores** in 22 nm ([Spatz, arXiv 2207.07970](https://ar5iv.labs.arxiv.org/html/2207.07970)). The cheap ISA route is XpulpNN-style 4-bit/2-bit SIMD dot products: **1.08 cycles/MAC and 2.22 TOPS/W at 17.5% core-area overhead** ([XpulpNN, arXiv 2011.14325](https://ar5iv.labs.arxiv.org/html/2011.14325)). The RISC-V P (packed-SIMD) extension is still a draft ([riscv-p-spec](https://github.com/riscv/riscv-p-spec)). A small INT8 SIMD custom instruction (MAC4) is a good baseline to include in the coupling study.

---

## 6. The Arduino/ESP32-style platform, layer by layer

### What "works like an ESP32" actually requires

Every mature MCU SDK stacks the same layers: startup code and linker script, a device register header, a thin hardware abstraction layer (HAL), interrupt-driven drivers, C library glue so `printf` works, a build system, a one-command flash-and-monitor tool, and a debug path ([NEORV32 User Guide](https://stnolting.github.io/neorv32/ug); [Pico SDK](https://www.raspberrypi.com/documentation/pico-sdk/index.html)). NeuralRV has the bottom layers in rough form. **NEORV32 is the best open model to copy.** It has per-app makefiles with `exe/image/install/sim/gdb` targets, an image generator for its UART bootloader, ready OpenOCD configs, an **SVD register description file**, upstream Zephyr, a FreeRTOS port, a Rust HAL and MicroPython ([NEORV32 UG](https://stnolting.github.io/neorv32/ug)). If you move to LiteX, much of this comes generated: LiteX produces the CSR headers, the BIOS and the `litex_term --kernel app.bin` serial loader ([Zephyr LiteX board](https://docs.zephyrproject.org/latest/boards/enjoydigital/litex_vexriscv/doc/index.html)).

| Layer | NeuralRV today | What to build | Model to copy |
|---|---|---|---|
| Register map (single source of truth) | Conflicting addresses in RTL comments, `soc.h`, docs | One SVD or SystemRDL file that generates the C header, docs and RTL decode | NEORV32 `sw/svd/neorv32.svd` ([UG](https://stnolting.github.io/neorv32/ug)) |
| Startup + linker | `crt0.s`, `link.ld` | Stack, .data copy, .bss zero, constructors, trap vector; linker sections for NPU buffers and DMA-aligned data | NEORV32, Pico SDK runtime ([Pico runtime](https://www.raspberrypi.com/documentation/pico-sdk/runtime.html)) |
| Interrupts and time | None | **CLINT-compatible** `mtime/mtimecmp` (the standard RISC-V machine timer) plus a small external-interrupt controller (PLIC-lite); `mtvec` trap handler | Zephyr `riscv,machine-timer`; LiteX custom INTC |
| HAL | `gpio.h` (DIR/OUT/IN), uart, timer, seg7, npu, dht headers | Consistent `gpio_*`, `uart_*`, `timer_*`, `i2c_*`, `spi_*`, `pwm_*`, `adc_*`, `dma_*`, `npu_*` APIs; interrupt-driven UART with ring buffers | NEORV32 `sw/lib` ([UG](https://stnolting.github.io/neorv32/ug)) |
| C library | None | newlib-nano or picolibc syscalls (`_write`, `_read`, `_sbrk`, `_exit`) so `printf` goes to UART | Deeploy links picolibc ([Deeploy](https://pulp-platform.github.io/Deeploy/tutorials/introduction.html)) |
| Flashing | UART bootloader (0xDEADBEEF magic) + `flash_uart.py` | One `nrv flash --monitor` tool with CRC and auto-reset; later, boot from non-volatile flash | NEORV32 image_gen; LiteX `litex_term` |
| Debug | None | PULP `riscv-dbg` debug module (Debug Spec 0.13.2) + OpenOCD + GDB; the core needs `dcsr/dpc/dscratch` CSRs and `DRET` | [riscv-dbg](https://github.com/pulp-platform/riscv-dbg/blob/master/doc/debug-system.md); VexRiscv already includes a debug plugin |
| RTOS | None | FreeRTOS first (needs only machine timer + trap handler), then a Zephyr SoC/board port | [Zephyr SoC porting](https://docs.zephyrproject.org/latest/hardware/porting/soc_porting.html); [Bootlin guide](https://bootlin.com/blog/step-by-step-guide-to-adding-soc-and-board-support-to-zephyr-with-ch32v303/) |
| Arduino core | None | `cores/neuralrv`, `variants/<board>/pins_arduino.h`, `boards.txt`, `platform.txt` recipes, `package_neuralrv_index.json` for Boards Manager | [Arduino platform spec](https://docs.arduino.cc/arduino-cli/platform-specification/); [index spec](https://docs.arduino.cc/arduino-cli/package_index_json-specification) |
| ML runtime | Custom ONNX→C | Section 7: fixed compiler + TFLite Micro backend | — |

Interrupts are the most urgent missing piece. Without a timer interrupt and a trap handler you cannot have `delay()`/`millis()` done properly, `attachInterrupt()`, FreeRTOS or Zephyr. Making the timer CLINT-compatible at the standard offsets lets you reuse the generic Zephyr and FreeRTOS RISC-V timer code with almost no new drivers ([Zephyr NEORV32 board](https://docs.zephyrproject.org/latest/boards/others/neorv32/doc/index.html)). Fill the debug gap with riscv-dbg. It uses execution-based debug, which "requires minimal changes to the core", and it is mature enough that OpenTitan vendors it ([riscv-dbg docs](https://github.com/pulp-platform/riscv-dbg/blob/master/doc/debug-system.md); [OpenTitan mirror](https://opensecura.googlesource.com/3p/lowrisc/opentitan/+show/fe79c4be6fd2f33150b2e7ae4b72908038d75508/hw/vendor/pulp_riscv_dbg/README.md)). Its "debug over the FPGA's own JTAG cable" variant (BSCANE2) is Xilinx-only. On Cyclone IV, use a separate JTAG adapter on GPIO pins, or investigate Intel's virtual JTAG **[Unverified]**. Remove the stub peripherals from the address map until they are real. A datasheet that lists Ethernet and MIPI that return 0xDEADBEEF does more harm than good.

### The final user experience: what "blink" should look like

The goal is that you, or a classmate who has never seen your Verilog, can write plain C or an Arduino sketch, type one command, and watch an LED blink, read a sensor and run a neural network. Three examples follow.

Plain-C SDK (ESP-IDF/Pico style):

```c
#include <stdio.h>
#include "neuralrv/gpio.h"
#include "neuralrv/time.h"

int main(void) {
    gpio_set_dir(LED0, GPIO_OUT);
    while (1) {
        gpio_toggle(LED0);
        printf("tick %lu ms\n", millis());   // printf goes to the UART via picolibc
        delay_ms(500);                        // backed by the CLINT machine timer
    }
}
```

```
$ nrv build blink
$ nrv flash blink --port COM5 --monitor     # bootloader upload + CRC check + serial monitor
tick 500 ms
tick 1000 ms
```

The same board as an Arduino core, selectable from the Boards Manager:

```cpp
void setup() { pinMode(LED_BUILTIN, OUTPUT); Serial.begin(115200); }
void loop()  { digitalWrite(LED_BUILTIN, HIGH); delay(500);
               digitalWrite(LED_BUILTIN, LOW);  delay(500);
               Serial.println(millis()); }
```

And the AI part, which is what makes NeuralRV more than another soft-CPU board:

```c
#include "neuralrv/npu.h"
#include "models/vibration_cnn.h"   // generated by the NeuralRV compiler from a .tflite file

int8_t window[256]; int8_t scores[2];
accel_read_window(window, 256);                       // I2C/SPI accelerometer driver
npu_set_policy(NPU_ADAPTIVE, /*confidence_thr=*/24);  // adaptive VMM: INT4 first, escalate if unsure
npu_run(&vibration_cnn, window, scores);              // descriptors + DMA, CPU sleeps (WFI) until done
if (scores[1] > scores[0]) uart_puts("ANOMALY\n");
```

---

## 7. The compiler must implement proper INT8 requantization before any accuracy claim counts

Your compiler's raw INT32→INT8 cast is a correctness bug, not a style issue. The LiteRT (TensorFlow Lite) INT8 specification, which every tinyML benchmark follows, sets out these rules ([LiteRT quantization spec](https://developers.google.com/edge/litert/conversion/tensorflow/quantization/quantization_spec)):

- A real value is `(q − zero_point) × scale`.
- **Weights** are symmetric INT8 in [−127, 127] and **per-channel** (per output channel) for Conv2D and depthwise.
- **Activations** are per-tensor and **asymmetric**, with a non-zero zero point allowed.
- **Bias** is INT32 with scale `S_in × S_w`.
- Pooling and reshape keep scale and zero point unchanged.

The INT32 accumulator must be **requantized** by the real multiplier `M = S_in·S_w/S_out`. That multiplier is stored as a fixed-point number `M0` in [0.5, 1) times `2^−n`. The result is rounded, shifted, offset by the output zero point and saturated to INT8 ([Jacob et al., arXiv 1712.05877](https://arxiv.org/abs/1712.05877)). Implement this exactly and fuse ReLU as a clamp at the output zero point. Then put a small requantization unit (multiplier, rounding shifter, clamp) in the NPU's output path so it never goes back to the CPU **[Inference]**.

**Stop inventing scales.** Import models that are already quantized (TFLite INT8 or ONNX QDQ) so that your outputs can be checked **bit-exact** against the TFLite interpreter or ONNX Runtime. Add Conv1D/Conv2D lowered by **im2col** onto your 4x4 GEMM. im2col rearranges input patches into matrix columns so that a convolution becomes a matrix multiply. Then add pooling, and **tiling**: splitting a layer into pieces that fit your 2 KB ping-pong buffer, with double-buffered 2D DMA so the next tile loads while the current one computes. Do it the way DORY and Deeploy from the PULP group do. DORY treats tile-size choice as a constraint problem, generates C that drives DMA with double buffering, and got **2.5x better MAC/cycle than GreenWaves' own tools on GAP8** ([DORY, arXiv 2008.07127](https://arxiv.org/abs/2008.07127)). Deeploy, its successor, takes ONNX and automatically picks tile sizes, buffering and memory allocation. It also shows that **smaller scratchpads mean smaller tiles and lower utilization** ([Deeploy](https://pulp-platform.github.io/Deeploy/tutorials/introduction.html); [paper](https://arxiv.org/html/2408.04413v1)). That is exactly your 2 KB constraint, and a sizing study of buffer size vs utilization is a cheap, publishable side result. Run depthwise layers and pooling on the CPU unless you add a depthwise path, and measure that split.

As a second runtime and correctness oracle, **port TensorFlow Lite Micro (TFLM)**. It needs only a debug-log function, a timer and libc. Then override its INT8 `conv`, `depthwise_conv` and `fully_connected` kernels with NPU-backed versions, the way CMSIS-NN does for Arm ([tflite-micro](https://github.com/tensorflow/tflite-micro)). That gives you MLPerf Tiny models immediately, and CFU Playground already uses TFLM on VexRiscv ([CFU Playground docs](https://cfu-playground.readthedocs.io/en/latest/overview.html)). **Avoid TVM/microTVM/UMA**, which were phased out with Relay ([TVM forum](https://discuss.tvm.apache.org/t/questions-regarding-the-future-development-of-microtvm/17926)). IREE can run on bare metal through static libraries ([IREE sample](https://opensecura.googlesource.com/3p/openxla/iree/+show/05c9b0d230252a75ebc9322a6fbb43d0d7e8a69b/samples/static_library/README.md)), but a custom-NPU backend is too large an effort for your timeline. One more practical gap: no vendor-neutral "tiny accelerator HAL" exists now that microTVM is gone ([tflite-micro](https://github.com/tensorflow/tflite-micro)). A small, documented descriptor-based NPU/DMA API plus a TFLM kernel shim is a useful open-source contribution in its own right.

---

## 8. Measure power at three honest levels, and close timing before reporting any speed

### Three levels of energy evidence

**Level 1: FPGA tool estimate with real activity.** Simulate an actual inference (gate-level, in ModelSim/Questa), dump a VCD switching-activity file, and feed it to the Quartus Power Analyzer. The default 12.5% toggle-rate assumption is meaningless. Report core dynamic, core static and I/O power separately, because Cyclone IV static power is large and not caused by your design. The headline figure is **dynamic energy per inference = P_dynamic × latency** **[Inference: standard practice; Quartus documentation not fetched]**. On Xilinx, the equivalent is Vivado `read_saif` with `report_power` ([AMD UG835](https://docs.amd.com/r/2025.1-English/ug835-vivado-tcl-commands/read_saif)).

**Level 2: measured board power.** Put an INA219/INA226 current monitor on the supply. Because the DE2-115 carries many always-on chips (Ethernet PHYs, VGA DAC, SDRAM, LCD), report the **difference** between "running inference" and "configured but idle", averaged over many inferences, with error bars. If you can reach the FPGA core rail (VCCINT, 1.2 V), a series shunt there is better **[Unverified: DE2-115 rail access]**. This is the level the 50 MHz Zynq paper reports, at 1.85–2.14 W ([arXiv 2511.06955](https://arxiv.org/pdf/2511.06955)), and that CFU Playground never reported ([CFU Playground](https://ar5iv.arxiv.org/html/2201.01863)).

**Level 3: ASIC post-layout estimate.** Synthesize only the NPU (and optionally one core) with LibreLane on SKY130 or GF180. Run OpenROAD power analysis with activity from the same inference. Antmicro documented generating SAIF directly from Verilator for this flow in 2025, with peak and glitch power added in 2026 ([Antmicro 2025](https://antmicro.com/blog/2025/07/power-estimation-in-openroad-using-the-saif-wave-format-in-verilator); [Antmicro 2026](https://antmicro.com/blog/2026/08/peak-glitch-scoped-power-estimation-with-openroad)). Report µm², Fmax, mW at a stated voltage and corner, **pJ/MAC** and GOPS/W.

Sanity-check every result against Horowitz. An 8-bit multiply plus add is about 0.23 pJ at 45 nm, plus roughly 10x for operand access, so a few pJ/MAC at 130–180 nm is plausible. **Anything below 0.1 pJ/MAC at 180 nm signals an error** **[Inference]** ([Horowitz values](https://gist.github.com/V0XNIHILI/2b6fa61edd4c06d9ffce5551065124c1)). Expect reviewers to be picky. A 2025 RISC-V TinyML accelerator paper mixed Artix-7 board watts with 40/28 nm synthesis estimates, and its abstract and table disagreed (233 vs 252 mW) ([arXiv 2511.21232](https://arxiv.org/pdf/2511.21232)). Even Berkeley's silicon paper NeCTAr shows 108–132 GOPS/W depending on where you read ([arXiv 2503.14708](https://export.arxiv.org/pdf/2503.14708)). Always state precision, node, voltage, frequency, utilization and whether off-chip memory is included. Remember that TOPS/W at peak and on a real network can differ by 2–10x.

### Fixing −19.5 ns of slack

The guidance below is standard FPGA practice, not cited research. Slack of −19.5 ns against a 20 ns period means the worst path takes about **39.5 ns, so roughly 25 MHz is reachable today** with a proper clock. That is double your current 12.5 MHz **[Inference]**.

**Clock generation.** Replace the counter-divided clock with an **ALTPLL** output on a global clock network, or keep a single 50 MHz clock and use **clock enables**. A counter output on general routing has high skew, confuses static timing analysis and creates unconstrained clock-domain crossings.

**Constraints.** Write a proper SDC file (`create_clock`, `derive_pll_clocks`, `derive_clock_uncertainty`, I/O delays). Then check whether the worst paths are real or false and unconstrained.

**Likely critical paths and their fixes:**
- The 13-slave AXI crossbar's combinational arbitration, decode and mux: add register slices (skid buffers) and pipelined arbitration.
- The RV32IM multiplier/divider: use registered embedded multipliers and a multi-cycle divider.
- The NPU multiply→accumulate chain: register between the two stages.
- Memory reads: use registered M9K block-RAM outputs.

**Tool settings.** Turn on Optimize-for-Speed, physical synthesis and retiming. Retiming needs pipeline registers to move, so it only helps after the steps above.

**Utilization.** At 74% device use, routing congestion also hurts timing, which is another argument for dropping the stub slaves and the unused second core.

Finally, report **LEs, registers, M9Ks and multipliers per block** (NPU vs crossbar vs cores vs DMA), so that your GOPS/kLE figure is fair.

---

## 9. The ASIC path: tape out an NPU slice in 2027, not the whole SoC

### Open-source flow and shuttles as of December 2026

Efabless shut down around 1 March 2025. That ended the free Google/SkyWater Open MPW and ChipIgnite programs, and Tiny Tapeout had to move ([Tiny Tapeout news](https://tinytapeout.com/news/efabless-shutsdown/)). The RTL-to-GDS flow survives as **LibreLane**, the successor to OpenLane 2, now maintained by the FOSSi Foundation. It is built on Yosys, OpenROAD, OpenSTA, Magic and KLayout, is verified on SKY130, supports GF180MCU, and added IHP SG13G2 for v3.0 ([FOSSi blog](https://fossi-foundation.org/blog/2025-08-17-librelane); [LibreLane](https://github.com/librelane/librelane)). It runs free on a laptop. Real post-route area, timing and power from it is the single biggest upgrade over Cyclone IV LE counts on your CV **[Inference]**.

**Tiny Tapeout** now runs three lines: TTSKY (SKY130), TTGF (GF180 via wafer.space) and TTIHP (IHP 130 nm). The published schedule (fetched December 2026) is below ([tinytapeout.com/runs](https://www.tinytapeout.com/runs)):

| Shuttle | Design deadline | Chips expected | Fit for you |
|---|---|---|---|
| TTIHP27a (open now) | 8 Mar 2027 | ship ~23 Aug 2027 | **IHP chips are loaned and ship only to the EU/Switzerland**, so it is unsuitable for India ([TT FAQ](https://docs.google.com/document/d/12KPutDPBst7FF0ncB1qyxErDYeATmXoQLGjRq38dfjU/mobilebasic); [Hackster](https://www.hackster.io/news/tiny-tapeout-opens-an-ihp-shuttle-for-your-open-source-chip-designs-but-beware-the-new-terms-77e0b292cae4)) |
| TTGF27a | Apr 2027 | Oct 2027 | Stretch: a simple MAC slice |
| **TTSKY27a** | **May 2027** | **Nov 2027** | **Primary target**: chips back 5 months before graduation |
| **TTGF27b** | **Jul 2027** | **Jan 2028** | **Backup / adaptive version** |
| TTSKY27b / TTGF27c | Sep / Oct 2027 | Apr 2028 | Too tight for a thesis demo |

Pricing is in the online calculator. The only verified figure is TTIHP25b at €50 per tile plus €100 per dev kit ([TT FAQ](https://docs.google.com/document/d/12KPutDPBst7FF0ncB1qyxErDYeATmXoQLGjRq38dfjU/mobilebasic)). Turnaround has historically been 6–18 months. **Confirm with Tiny Tapeout that TTSKY/TTGF chips ship to India without restrictions [Unverified].** For larger designs, **wafer.space** sells GF180 slots of about 20 mm² with 1,000 dies for $7,000–7,500 (half slots $4,000–4,500), open source not required ([Crowd Supply Run 2](https://www.crowdsupply.com/wafer-space/gf180mcu-run-2)). That is realistic only with department funding. IHP's free open-source MPW (≤2 mm², education/research) exists, but shipping to India is unknown ([Hackster](https://www.hackster.io/news/ihp-offers-open-source-chip-designs-a-shot-at-a-free-130nm-bicmos-production-run-b88d98620be9)).

### India's free route: C2S, ChipIN and SCL 180 nm

Under MeitY's **Chips to Startup (C2S)** programme, the **ChipIN Centre at C-DAC Bangalore** gives participating institutions cloud access to commercial EDA tools. It also **aggregates student designs every three months for fabrication at SCL Mohali in 180 nm CMOS**. Five shuttles between December 2024 and November 2025 carried **122 designs from 46 institutions**, and SCL delivered 56 chips ([PIB](https://pib.gov.in/PressReleasePage.aspx?PRID=2196422); [NeGD](https://negd.gov.in/press_release/government-of-india-is-democratizing-chip-design-amongst-indian-universities-with-access-to-industry-grade-electronic-design-automation-eda-tools-and-multi-project-wafer-mpw-fabrication-services/)). VIT Chennai has already received an SCL-fabricated chip ([Careers360/PTI](https://news.careers360.com/vit-chennai-develops-chip-for-portable-medical-devices-for-self-diagnostic-application)). **Ask your college's VLSI faculty whether your institution is a C2S participant and whether a student project can ride a quarterly SCL shuttle.** You join through a faculty-led project, not as an individual. The commercial tools in this route (Cadence/Synopsys synthesis, place-and-route and power sign-off) are directly CV-relevant for Indian VLSI hiring **[Unverified: exact ChipIN tool list]**. The status of 2026 shuttles (VI onward) was not found.

### What to tape out

**Do not tape out the full dual-core SoC.** At 84.6k LEs it is far beyond a Tiny Tapeout tile budget, and any on-chip buffer beyond a few KB is impossible in that area **[Inference]**. Tape out the novel part: **a 4x4 (or 2x2) INT8/INT4 precision-switchable MAC array with zero-gating, a requantization stage, the confidence comparator and an SPI load/readout interface**. Optionally add a minimal RV32I core if area allows. Use a SKY130 or GF180 tile on TTSKY27a, with TTGF27b as the follow-up. A 180 nm SCL version through C2S, possibly with your own small core, is the "real chip" for the thesis. Expected magnitudes are only rough guesses until you run the flow: about 0.1–0.3 mm² each for an RV32I core and a 4x4 array, 50–100 MHz in SKY130, and 30–80 MHz in GF180 **[Inference, unverified]**. GF180 is a low-density, higher-voltage node, so its pJ/MAC will look poor next to 28 nm papers; normalize or say so. Measuring your own chip on a Tiny Tapeout dev kit, and comparing measured silicon pJ/MAC with your Level 3 estimate, gives a complete "estimate vs measured" story that few undergraduates can show.

---

## 10. Roadmap from January 2027 to April 2028

### Month by month

The months below are the plan. The venue deadlines in the final column follow each conference's *typical* annual cycle and are **[Unverified]**. Check every call for papers. Of the conference venues listed here, VLSID is usually held in January with submissions around July–August. VDAT is usually held around August–September with submissions around April–May. ISVLSI is usually held around July with submissions around February–March. ISCAS is usually held in May with submissions around October. The tinyML Research Symposium deadline usually falls in late autumn or winter.

| Month | Hardware | Software / ML | Evidence produced | Submission target |
|---|---|---|---|---|
| **Jan 2027** | Fix docs (4x4, 0.4 GOPS, power unmeasured). ALTPLL/clock-enable, SDC, per-block resource report. Read the competitor papers. | Single register map (SVD/SystemRDL); clean `soc.h` | Honest README + timing report at ≥25 MHz | — |
| **Feb 2027** | LiteX + VexRiscv on DE2-115 (or Arty A7); NPU as a LiteX bus peripheral with DMA | picolibc `printf`, CLINT timer, trap handler, interrupt UART | `blink` + `printf` + `nrv flash --monitor` working | Consider an ISVLSI 2027 student/short paper only if numbers are ready (likely skip) |
| **Mar 2027** | NPU: register MAC→accumulate, requant unit, operand isolation + accumulator gating | Compiler: LiteRT INT8 spec, per-channel weights, bit-exact tests vs TFLite | Level 1 + Level 2 power on one FC and one conv layer; zero-gating energy curve (gap 3) | — |
| **Apr 2027** | INT4/INT8 split multiplier; width gating | im2col Conv1D/2D, tiling + double-buffered DMA, buffer-size sweep | Utilization vs buffer size; INT4 vs INT8 accuracy | **VDAT 2027**: "measured zero-gating and buffer sizing on an open 4x4 RISC-V NPU" |
| **May 2027** | Tapeout slice (MAC array + requant + SPI) through LibreLane | TFLM port + NPU kernels; DS-CNN KWS and CWRU 1D-CNN run | Level 3 post-layout pJ/MAC; first MLPerf Tiny KWS µJ number | **TTSKY27a tapeout** |
| **Jun 2027** | Confidence unit, exit/stop CSR, energy-state CSR; custom-instruction (CFU/plugin) port | Train exit-head and INT4/INT8-robust models | Adaptive vs fixed Pareto curves (first pass) | — |
| **Jul 2027** | CV-X-IF port (or second tight port); add adaptive logic to tapeout slice | Loose vs tight coupling benchmarks | Coupling study (gap 4) | **TTGF27b tapeout**; **VLSID 2028** (coupling + platform) |
| **Aug 2027** | Accelerometer front end; duty-cycled cascade, sleep modes | Arduino core (`boards.txt`, `platform.txt`, variant) + Boards Manager JSON | Average power at 1 decision/s; false-wake rate | — |
| **Sep 2027** | Field demo on a real motor or pump; optional last-layer personalization on core 2 | FreeRTOS demo; begin Zephyr port | Field data, drift experiment | Join a C2S/SCL quarterly shuttle via faculty if available |
| **Oct 2027** | Full ablation: adaptive on/off, exit on/off, gating on/off, INT4/INT8 | Cortex-M4/M33 NUCLEO baseline on the same models | Complete flagship results table | **ISCAS 2028** (flagship) |
| **Nov 2027** | Bring-up of TTSKY27a chips on dev kit | Open-source release v1.0 (RTL, SDK, compiler, scripts, data) | Silicon pJ/MAC vs Level 3 estimate | **tinyML Research Symposium** (application + measured energy) |
| **Dec 2027** | Fix issues; second measurement campaign | Zephyr board upstreaming attempt; docs | Reproducibility package | — |
| **Jan 2028** | TTGF27b chips (adaptive slice) bring-up | — | Measured adaptive-slice silicon | Present at VLSID 2028 if accepted |
| **Feb–Mar 2028** | Thesis integration | Tutorials: "your first NeuralRV sketch" | Final thesis, video demo | Journal extension (e.g., an IEEE TCAS-II brief or MDPI-style journal) |
| **Apr 2028** | Graduation | — | Portfolio: repo, papers, chip photo, demo video | — |

### What makes this stand out to NVIDIA-class employers

This subsection is judgement; no hiring sources were found. Hardware teams at NVIDIA, Qualcomm, Arm and Indian semiconductor startups screen for a few specific things: **timing-clean RTL with real constraints**, **verification discipline** (self-checking testbenches, cocotb or UVM, bit-exact model comparison), **measured PPA (power, performance, area) with an honest methodology**, an understanding of **why data movement dominates energy**, and evidence of **hardware/software co-design**: a compiler, a runtime and an SDK that someone else can use. A taped-out and measured block, even a tiny one, plus a public repository that a reviewer can build in one command, is rare at the undergraduate level. The flagship gives you a crisp interview story: "I measured that X% of energy was data movement and Y% accumulator toggling, built a confidence-adaptive VMM that cut µJ per decision by Z at equal accuracy, and verified it against an ASIC post-layout estimate and real silicon." Do not lead with GOPS. Lead with **µJ per decision on a real task, and how you know it is true**.

---

## 11. What is still uncertain or must be verified

The table below lists everything flagged during research as **unverified**, incompletely read, or internally inconsistent in its sources. Treat each as a to-do before you cite it.

| Item | Status | Action |
|---|---|---|
| Numbers in the closest competitors (Springer 2026 FPGA RISC-V + systolic SoC; 2025 secure RISC-V CNN SoC; MDPI ECG accelerator) | Not read (fetch failed) | Read them first; they set the novelty bar |
| Whether gaps 1, 2 and 7 (confidence/energy-adaptive VMM, HW early exit, shared wake-up VMM) are already closed by ISSCC/VLSI/DATE/DAC 2025–2026 papers | Not searched | IEEE Xplore + DATE/DAC search before claiming novelty |
| DS-CNN parameter count (38.6K in the MLPerf paper vs 24,908 in EdgeMark) | Sources disagree | State which variant you use |
| MLPerf Tiny per-system energy tables (v1.2/v1.3) beyond Syntiant and MAX78000 | Not extracted | Pull from mlcommons.org and the tiny_results GitHub |
| Horowitz per-op table values | Taken from a widely used gist; the PDF figure text was garbled | Cross-check against the original slides |
| PULP chip frequencies/voltages; the Vega journal year (2021 vs 2022); Marsellus 2-bit peak figures in the slide table | Partly garbled extraction | Check the JSSC papers / arXiv 2412.20391 |
| GAP8/GAP9, K210/K230, BL808, CV18xx, Ethos-U55/U65, Alif, NXP Neutron specs | Background recall only | Check datasheets if used |
| ESP32-S3 = Xtensa (not RISC-V); ESP32-P4 = RISC-V | Recall (high confidence) | Correct your notes |
| Xilinx LUT6 ≈ 1.6–2 Cyclone IV LEs; EP4CE115 embedded multiplier count | Rule of thumb / recall | Check the Intel handbook |
| DE2-115 support in upstream LiteX (seen on a fork); Ethernet/SD unvalidated | Partly verified | Check enjoy-digital/litex-boards |
| Zephyr support for LiteX VexRiscv | Verified (Zephyr docs); CFU from Zephyr not upstream | — |
| VexRiscv numbers are top-level, fastest-grade synthesis | Verified as such | Expect lower Fmax inside your SoC on a DE2-115 |
| Quartus Power Analyzer procedure, DE2-115 power-rail shunt access, INA219/INA226 accuracy | Not fetched | Read the Intel docs and datasheets |
| OpenROAD `read_saif`/`read_vcd` commands; SRAM macros available per open PDK | Not fetched | Check OpenROAD docs and PDK repos |
| Tiny Tapeout per-tile price for TTSKY/TTGF; tile size; shipping to India | Not fetched | Ask Tiny Tapeout and use their calculator |
| LibreLane 3.x release and IHP support status | Seen as a search result only | Check the LibreLane site |
| C2S/ChipIN eligibility for your institution, SCL slot size, 2026 shuttle schedule, exact tool list | Not found | Ask faculty; check chipin.cdac.in |
| Conference deadlines (VLSID, VDAT, ISVLSI, ISCAS, tinyML Research Symposium) | Typical cycles only | Check each call for papers |
| Several 2025–2026 arXiv items (POLARON, DAE-DVFS, Adaptive AI multi-exit, SPARX) | Venues unconfirmed; some report internally inconsistent figures | Cite as preprints; quote figures cautiously |
| Timing-closure guidance and ASIC area/Fmax estimates | Standard practice / rough estimates, not sourced | Replace with your own measured numbers |
| Hiring criteria at NVIDIA and others | No sources | Treat as advice |

---

## Conclusion

The research reframes NeuralRV's challenge. The project does not need more blocks. It needs **fewer, faster, measured blocks and one sharp question**. Its breadth (cores, crossbar, DMA, bootloader, compiler) is already unusual for a third-year student, but breadth without numbers reads as a collection of tutorials. The literature shows that the high-TOPS/W race belongs to 16–22 nm silicon teams. What remains open at student scale is *control*: deciding at run time, from the network's own confidence and the device's energy state, how much hardware to switch on. Answering that well needs exactly the end-to-end stack NeuralRV already half-has: RTL you can change, a compiler you control, and a board you can put a current meter on.

The order matters more than the ambition. Honest documents and a timing-clean clock come first, because every later number depends on them. A real SDK with interrupts and `printf` comes next, because it is what turns a design into a platform others can use. Then the adaptive VMM and its measured Pareto curves, and finally a small chip that checks your estimates against silicon. If you keep the NPU as your own IP, borrow a proven core and SoC plumbing, and report µJ per decision with a stated method at every step, NeuralRV can become a reproducible open reference for adaptive always-on edge AI. That is a contribution that publishes and that hiring managers recognize.

---

## References

**Your project**
- NeuralRV source audit (RTL, Quartus fit/timing reports, firmware, compiler, docs), performed directly on the project files. Not a public source.

**SoCs, accelerators and benchmarks**
- Benini, PULP ESSERC 2024 keynote slides — https://pulp-platform.org/docs/esserc2024/BeniniESSERC09-24final.pdf
- Siracusa (PULP) — https://pulp-platform.org/siracusa/
- PULP overview, "Open-Source Heterogeneous SoCs for AI" — https://arxiv.org/pdf/2412.20391
- Rossi et al., Vega — https://arxiv.org/abs/2110.09101
- Conti et al., Marsellus — https://arxiv.org/abs/2305.08415v3 ; ISSCC 2023 slides https://www.pulp-platform.org/docs/isscc2023/isscc2023_marsellus_fconti.pdf
- Genc et al., Gemmini — https://alonamid.github.io/papers/gemmini-arxiv-1911.09925.pdf
- TinyVers — https://arxiv.org/pdf/2301.03537
- ST STM32N6 Neural-ART blog — https://blog.st.com/?p=42931
- ADI MAX78000 power-optimized applications app note — https://www.analog.com/en/resources/app-notes/developing-power-optimized-apps-on-the-max78000.html
- MAX78000 datasheet (mirror) — https://www.farnell.com/datasheets/3216342.pdf
- MLCommons MLPerf Tiny v1.2 results — https://mlcommons.org/2024/04/mlperf-tiny-v1-2-results/ ; https://github.com/mlcommons/tiny_results_v1.2
- Banbury et al., MLPerf Tiny Benchmark — https://ar5iv.arxiv.org/html/2106.07597
- EdgeMark (model sizes) — https://arxiv.org/pdf/2502.01700
- EE Times Asia, Syntiant MLPerf Tiny results — https://www.eetasia.com/syntiant-leads-tinyml-benchmark-results/
- Hackster, MLPerf Tiny results — https://www.hackster.io/news/mlcommons-releases-latest-mlperf-tiny-benchmark-results-for-on-device-tinyml-3f820ae12aae
- Borras et al., open-source FPGA-ML codesign for MLPerf Tiny — https://people.ece.uw.edu/hauck/publications/TinyML.pdf
- ST STM32Cube.AI model performances — https://wiki.st.com/stm32mcu/wiki/AI:STM32Cube.AI_model_performances
- FPGA-accelerated RISC-V ISA extensions (Zynq-7020) — https://arxiv.org/pdf/2511.06955
- FPGA-validated RISC-V SoC with systolic array (Springer 2026) — https://link.springer.com/article/10.1007/s44163-026-02003-7
- FPGA secure/privacy-aware RISC-V SoC with CNN accelerator — https://www.researchgate.net/publication/396973265_An_FPGA-Based_Secure_and_Privacy-Aware_RISC-V_SoC_with_a_CNN_Accelerator_for_Edge_AI ; SPARX https://arxiv.org/pdf/2606.09946
- Ultra-lightweight ECG accelerator with RISC-V custom instructions (MDPI Sensors) — https://www.mdpi.com/1424-8220/26/23/7731
- NEURAGHE — https://cris.unibo.it/retrieve/handle/11585/653392/e1dcb331-efd2-7715-e053-1705fe0a6cc9/neuraghe-trets.pdf
- RISC-V TinyML depthwise-separable accelerator — https://arxiv.org/pdf/2511.21232
- NeCTAr — https://export.arxiv.org/pdf/2503.14708
- Skymizer tinyML Asia 2023 slides — https://cms.tinyml.org/wp-content/uploads/ew2023/Peter-Chang_tinyML-Asia-2023.pdf

**Low-power techniques**
- Horowitz, "Computing's Energy Problem," ISSCC 2014 — https://pages.cs.wisc.edu/~markhill/restricted/isscc2014_horowitz_power_scaling.pdf ; values gist https://gist.github.com/V0XNIHILI/2b6fa61edd4c06d9ffce5551065124c1 ; dblp https://dblp.org/rec/conf/isscc/Horowitz14
- Pedram et al., Dark Memory — https://ar5iv.labs.arxiv.org/html/1602.04183
- Eyeriss JSSC 2017 — https://people.csail.mit.edu/emer/media/papers/2017.01.jssc.eyeriss_design.pdf ; ISCA 2016 https://people.csail.mit.edu/emer/media/papers/2016.06.isca.eyeriss_architecture.pdf
- Sze et al., Efficient Processing of DNNs — https://arxiv.org/abs/1703.09039
- Ibrahim, Mei, Verhelst, PSMA taxonomy — https://ar5iv.labs.arxiv.org/html/2108.04773
- Camus et al., PSMA benchmarking — https://infoscience.epfl.ch/record/273529 ; https://infoscience.epfl.ch/record/264801/files/camus_aicas19.pdf?version=1
- UNPU — https://aminer.org/pub/5ac1825d17c44a1fda91417e
- Microscaling (MX) formats — https://arxiv.org/abs/2310.10537
- Danieli et al., N:M sparsity on MCUs — https://arxiv.org/html/2503.06183v2 ; https://proceedings.mlsys.org/paper_files/paper/2025/hash/8cb5b08f912600de3de07c6503599ba8-Abstract-Conference.html
- Houshmand et al., analog vs digital IMC — https://arxiv.org/pdf/2305.18335 ; SRAM CIM review https://arxiv.org/pdf/2411.06079 ; TSMC digital CIM record https://www.aminer.org/pub/604b418891e0117f82f3dd10/an-tops-w-and-tops-mm-sup-sup-all-digital-sram-based
- Nadalini et al., FP16 on-device learning on GAP9 — https://arxiv.org/pdf/2305.19167 ; PULP-TrainLib https://github.com/pulp-platform/pulp-trainlib
- Clo-HDnn — https://arxiv.org/html/2507.17953v1

**Applications, adaptivity and early exit**
- Bearing-fault CNN on STM32 (CWRU) — https://ar5iv.labs.arxiv.org/html/2304.09100
- Student PicoRV32 + accelerator bearing-fault project — https://github.com/Nitin-Shukla-eng/AI-Accelerator-on-FPGA
- SparrowSNN (ECG) — https://arxiv.org/html/2406.06543v1
- Two-stage HAR on MCUs — https://ar5iv.arxiv.org/html/2206.07652
- FreeML — https://arxiv.org/html/2405.10426v1
- SONIC/TAILS — https://arxiv.org/pdf/1810.07751
- Accelerate Intermittent Deep Inference — https://arxiv.org/pdf/2407.14514
- POLARON — https://arxiv.org/html/2506.08785v1
- Flexible precision-scaling DNN accelerator — https://arxiv.org/html/2502.00687v1
- Adaptive AI: Energy-Efficient Multi-exit TinyML (GAP9) — https://arxiv.org/pdf/2609.11939
- DAE-enabled DVFS on STM32 — https://arxiv.org/html/2407.03711v1
- Benchmarking Energy and Latency in TinyML — https://arxiv.org/pdf/2505.15622
- Power-Performance Characterization of TinyML Systems — https://arxiv.org/pdf/2608.21646
- Energy Measurement and Optimization of TinyML: mapping study — https://arxiv.org/pdf/2611.07264
- Fully quantized on-device training on Cortex-M — https://arxiv.org/html/2407.10734v1
- Continual/incremental TinyML training — https://arxiv.org/pdf/2409.07114
- TI C2000 on-device training — https://software-dl.ti.com/C2000/esd/mcu_ai/user_guide/ondevice_training/readme.html
- Towards Tiny Autonomic Computing — https://arxiv.org/pdf/2612.07995
- Attention-based TinyML (ETH) — https://www.researchgate.net/publication/382884486_Toward_Attention-based_TinyML_A_Heterogeneous_Accelerated_Architecture_and_Automated_Deployment_Flow
- TinyML surveys — https://ar5iv.labs.arxiv.org/html/2303.13569 ; https://arxiv.org/html/2506.18927v1 ; https://arxiv.org/html/2403.19076v2

**Cores, coupling and SoC generators**
- VexRiscv — https://github.com/SpinalHDL/VexRiscv
- VexiiRiscv — https://github.com/SpinalHDL/VexiiRiscv ; https://spinalhdl.github.io/VexiiRiscv-RTD/master/VexiiRiscv/Introduction/
- LiteX — https://github.com/enjoy-digital/litex ; boards (fork) https://github.com/tcal-x/litex-boards
- LiteX custom-instruction tutorial (Unicamp) — https://ic.unicamp.br/~rodolfo/mo801/litex-extra/tutorial4-custom-instruction/
- CFU Playground — https://ar5iv.arxiv.org/html/2201.01863 ; https://cfu-playground.readthedocs.io/en/latest/overview.html
- NEORV32 — https://github.com/stnolting/neorv32 ; User Guide https://stnolting.github.io/neorv32/ug ; FOSDEM 2025 CFU + Zephyr https://fosdem.org/2025/events/attachments/fosdem-2025-4482-open-source-cpu-deep-dive-into-risc-v-cfu-and-zephyr/slides/237109/Opensourc_aAGujid.pdf
- CV-X-IF (CV32E40X manual) — https://cv32e40x-user-manual.readthedocs.io/en/latest/x_ext.html ; CVA6 https://cva6.readthedocs.io/en/latest/01_cva6_user/CVX_Interface_Coprocessor.html
- X-HEEP — https://arxiv.org/html/2508.16959v1 ; https://arxiv.org/html/2401.05548v2 ; XIF config https://x-heep.readthedocs.io/en/latest/Configuration/XIFConfiguration.html ; https://github.com/esl-epfl/x-heep
- Vicuna — https://github.com/vproc/vicuna ; https://drops.dagstuhl.de/opus/volltexte/2021/13932/
- Spatz — https://ar5iv.labs.arxiv.org/html/2207.07970
- XpulpNN — https://ar5iv.labs.arxiv.org/html/2011.14325
- RISC-V P extension — https://github.com/riscv/riscv-p-spec ; LLVM PR https://github.com/llvm/llvm-project/pull/170399
- Espressif PIE introduction — https://developer.espressif.com/blog/2024/12/pie-introduction/ ; forum https://esp32.com/viewtopic.php?p=154392
- SERV — https://raw.githubusercontent.com/olofk/serv/main/README.md
- Gallmann et al., Ibex vs CV32E40P power (CARRV 2021) — https://carrv.github.io/2021/papers/CARRV2021_paper_8_Gallmann.pdf

**SDK, RTOS, debug and compilers**
- Arduino platform specification — https://docs.arduino.cc/arduino-cli/platform-specification/ ; package index spec https://docs.arduino.cc/arduino-cli/package_index_json-specification
- Raspberry Pi Pico SDK — https://www.raspberrypi.com/documentation/pico-sdk/index.html ; runtime https://www.raspberrypi.com/documentation/pico-sdk/runtime.html
- Zephyr SoC porting guide — https://docs.zephyrproject.org/latest/hardware/porting/soc_porting.html
- Zephyr NEORV32 board — https://docs.zephyrproject.org/latest/boards/others/neorv32/doc/index.html
- Zephyr LiteX VexRiscv board — https://docs.zephyrproject.org/latest/boards/enjoydigital/litex_vexriscv/doc/index.html
- Bootlin, adding an SoC/board to Zephyr — https://bootlin.com/blog/step-by-step-guide-to-adding-soc-and-board-support-to-zephyr-with-ch32v303/
- PULP riscv-dbg — https://github.com/pulp-platform/riscv-dbg/blob/master/doc/debug-system.md ; OpenTitan vendored copy https://opensecura.googlesource.com/3p/lowrisc/opentitan/+show/fe79c4be6fd2f33150b2e7ae4b72908038d75508/hw/vendor/pulp_riscv_dbg/README.md ; BoxLambda https://boxlambda.readthedocs.io/en/latest/components_riscv_dbg/
- TFLite Micro — https://github.com/tensorflow/tflite-micro ; LiteRT for MCUs https://developers.google.com/edge/litert/microcontrollers/library
- LiteRT INT8 quantization spec — https://developers.google.com/edge/litert/conversion/tensorflow/quantization/quantization_spec
- Jacob et al., integer-only inference — https://arxiv.org/abs/1712.05877
- DORY — https://arxiv.org/abs/2008.07127 ; https://github.com/pulp-platform/dory
- Deeploy — https://pulp-platform.github.io/Deeploy/tutorials/introduction.html ; https://arxiv.org/html/2408.04413v1
- IREE static library sample — https://opensecura.googlesource.com/3p/openxla/iree/+show/05c9b0d230252a75ebc9322a6fbb43d0d7e8a69b/samples/static_library/README.md
- TVM v0.20 release notes — https://newreleases.io/project/github/apache/tvm/release/v0.20.0 ; microTVM forum https://discuss.tvm.apache.org/t/questions-regarding-the-future-development-of-microtvm/17926 ; legacy phase-out https://discuss.tvm.apache.org/t/phasing-out-legacy-components/17703/20 ; UMA RFC https://apache.googlesource.com/tvm-rfcs/+/HEAD/rfcs/0060_UMA_Unified_Modular_Accelerator_Interface.md ; v0.26 rc https://newreleases.io/project/github/apache/tvm/release/v0.26.0.rc0
- PULP runtime — https://github.com/pulp-platform/pulp-runtime ; ESP-IDF https://github.com/espressif/esp-idf

**ASIC flow, shuttles and India**
- FOSSi, Announcing LibreLane — https://fossi-foundation.org/blog/2025-08-17-librelane ; https://fossi-foundation.org/librelane ; https://github.com/librelane/librelane ; 3.0 post https://fossi-foundation.org/librelane/blog/2026-03-25-website_release_3-0
- LibreLane tutorial (UCSC VLSIDA) — https://vlsida.github.io/chip-tutorials/librelane.html
- Antmicro, OpenROAD power with Verilator SAIF — https://antmicro.com/blog/2025/07/power-estimation-in-openroad-using-the-saif-wave-format-in-verilator ; peak/glitch power https://antmicro.com/blog/2026/08/peak-glitch-scoped-power-estimation-with-openroad ; trace2power https://docs.rs/crate/trace2power/0.4.4
- AMD Vivado read_saif — https://docs.amd.com/r/2025.1-English/ug835-vivado-tcl-commands/read_saif ; open_saif https://docs.amd.com/r/2024.1-English/ug835-vivado-tcl-commands/open_saif
- IHP open design library / IP — https://ihp-open-designlib.readthedocs.io/en/latest/ ; https://ihp-open-ip.readthedocs.io/en/latest/ ; HeiChips 2025 https://heichips.github.io/Heichips2025/presentations-pdf/Open-source-process-design-kit-based-on-IHP-SG13G2-technology.pdf
- Tiny Tapeout — https://tinytapeout.com/ ; runs https://www.tinytapeout.com/runs ; Efabless shutdown https://tinytapeout.com/news/efabless-shutsdown/ ; TTGF26a https://tinytapeout.com/news/ttgf26a-opens/ ; wafer.space GF180 https://tinytapeout.com/news/wafer-space-gf180/ ; chip page example https://tinytapeout.com/chips/ttihp0p4/
- Tiny Tapeout customer FAQ — https://docs.google.com/document/d/12KPutDPBst7FF0ncB1qyxErDYeATmXoQLGjRq38dfjU/mobilebasic
- Hackster, IHP shuttle terms — https://www.hackster.io/news/tiny-tapeout-opens-an-ihp-shuttle-for-your-open-source-chip-designs-but-beware-the-new-terms-77e0b292cae4 ; IHP free MPW https://www.hackster.io/news/ihp-offers-open-source-chip-designs-a-shot-at-a-free-130nm-bicmos-production-run-b88d98620be9 ; Hackaday https://hackaday.com/2024/07/08/open-source-high-speed-sige-ic-production-for-free
- Efabless closure coverage — https://tomshardware.com/tech-industry/semiconductors/efabless-shuts-down-fate-of-tiny-tapeout-chip-production-projects-unclear ; https://www.hackster.io/news/open-source-silicon-project-tiny-tapeout-hits-trouble-as-efabless-shuts-its-doors-9ac7fab1649d ; https://www.eenewseurope.com/en/tiny-tapeout-hit-as-efabless-closes/
- wafer.space GF180 — https://www.crowdsupply.com/wafer-space/gf180mcu-run-2 ; https://www.crowdsupply.com/wafer-space/gf180mcu-run-3 ; LibreLane template https://www.crowdsupply.com/wafer-space/gf180mcu-run-1/updates/librelane-template ; CNX https://www.cnx-software.com/2025/10/07/wafer-space-lets-you-design-your-custom-silicon-just-for-7-per-die/
- SKY130 MPW records — https://foss-eda-tools.googlesource.com/third_party/shuttle/sky130/mpw-002/slot-031/+/4539ef3ec7b1aed0cf0bd35e2a3574dda90aae7f/info.yaml?autodive=0 ; https://par.nsf.gov/servlets/purl/10495551
- PIB, C2S/ChipIN MPW shuttles — https://pib.gov.in/PressReleasePage.aspx?PRID=2196422 ; Jan 2026 doc https://static.pib.gov.in/WriteReadData/specificdocs/documents/2026/jan/doc2026118760301.pdf
- NeGD press release — https://negd.gov.in/press_release/government-of-india-is-democratizing-chip-design-amongst-indian-universities-with-access-to-industry-grade-electronic-design-automation-eda-tools-and-multi-project-wafer-mpw-fabrication-services/
- Tribune India — https://www.tribuneindia.com/news/business/122-design-tapeouts-by-46-institutions-across-country-in-5-mpw-shuttles-organised-in-past-one-year-ministry-of-electronics-it ; CircuitDigest https://circuitdigest.com/news/india-democratizes-chip-fabrication-with-5-mpw-runs-over-the-past-12-months
- Business Standard, SCL student chips — https://www.business-standard.com/industry/news/scl-completes-fabrication-of-20-chips-designed-by-students-36-more-being-fabricated-by-year-end-125072700541_1.html
- Careers360/PTI, VIT Chennai SCL chip — https://news.careers360.com/vit-chennai-develops-chip-for-portable-medical-devices-for-self-diagnostic-application
- NIC Informatics, Jan 2026 — https://informatics.nic.in/files/websites/january-2026/government-democratizes-chip-design-access-across-indian-universities.php
- ElectronicsForU, Tiny Tape-Out programme for Indian fabs — https://www.electronicsforu.com/news/tiny-tape-out-programme-aims-to-connect-students-with-indian-fabs
