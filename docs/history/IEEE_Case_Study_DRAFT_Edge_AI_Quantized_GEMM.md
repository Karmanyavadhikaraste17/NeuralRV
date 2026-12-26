# DRAFT - Hardware-Software Co-Design for Edge AI Quantized Matrix Multiplication on a Pipelined RISC-V SoC: What a Small INT8 Accelerator Really Buys

**Author:** Manav Sharma
**Affiliation:** Department of Computer Science & Engineering
**Testbed:** NeuralRV SoC - 5-stage RV32IM_Zicsr + 4x4 INT8 weight-stationary NPU
**Target hardware:** Terasic DE2-115 (Cyclone IV E EP4CE115F29C7) - *not yet re-compiled after the Dec 2026 fixes*
**Status:** working draft, Dec 2026. Every number in this draft is either (a) reproduced by `scripts/run_regression.sh` (cycle-accurate RTL simulation, Icarus Verilog 12) or (b) explicitly marked *TO MEASURE*.

> **Note on the previous version.** An earlier text (`IEEE_Case_Study_Edge_AI_Quantized_GEMM.md`, Sep 2026) reported a 16x16 output-stationary array, 25.6 GOPS at 50 MHz, 94.2 % MAC utilisation, 657.9x / 95.1x speed-ups, <420 mW and a Quartus resource table. None of these were produced by the RTL in this repository: the array is 4x4, the fit report belongs to an older top level, no power was measured, and the speed-up tables were projections. They are withdrawn (Section VIII). This draft replaces them with measured data.

---

## Abstract

General matrix multiplication dominates quantized DNN inference, and small edge SoCs increasingly pair a microcontroller-class RISC-V core with a tiny INT8 MAC array. We report a cycle-accurate case study on NeuralRV, a student-built SoC with a 5-stage RV32IM core, an AXI4 interconnect, a burst DMA and a 4x4 INT8 weight-stationary NPU (4 MAC/cycle) fed through memory-mapped ping-pong SRAM. On a 16x16 INT8 GEMV the NPU path takes **4,368 cycles versus 3,174 cycles for plain RV32IM code (0.73x)**, although only **112 of those cycles are MAC cycles (2.6 %)**. Moving one 32-bit word over the CPU's uncached MMIO path costs ~9-10 cycles, while the DMA moves a 64-word block in ~3.5 cycles/word. The result quantifies, on a real RTL design, the well-known lesson that an accelerator attached through a load/store interface is bounded by data movement and control overhead, not by MAC count, and it gives concrete targets (operand reuse, DMA-driven tiling, larger tiles) for the next iteration. FPGA Fmax, resource use and power are listed as open measurements.

---

## I. Introduction

Edge inference must fit tight power and memory budgets [1], [3], [4]. INT8 quantization [10]-[13] cuts storage by 4x versus FP32 and makes integer MAC datapaths sufficient. Many open and commercial edge designs therefore attach a small MAC array to a RISC-V core [6], [7], [17]. The open question for such *small* systems is not peak throughput but how much of it survives the CPU-to-accelerator interface.

Contributions of this draft:
1. A fully reproducible, self-checking RTL testbed (open-source tools only) for a RISC-V + NPU SoC, including bit-exact checks of the NPU against a golden model.
2. Measured cycle counts for software GEMV versus NPU-offloaded GEMV, and a breakdown of where the NPU-path cycles go.
3. Measured costs of the three data-movement mechanisms available on the SoC (CPU MMIO store/load, cached DMEM load, AXI4 burst DMA).
4. A list of the design changes the measurements point to, and of the FPGA measurements still missing.

## II. Quantization background (unchanged from the earlier text)

Symmetric INT8 quantization uses $S = \max|r|/127$, $q = \text{clip}(\lfloor r/S \rceil, -128, 127)$ [10]. With $S_B = S_X S_W$ the layer reduces to an integer dot product $q_{acc} = \sum_k q_{X,k} q_{W,k} + q_B$, followed by fixed-point requantization $q_{out} = \text{clip}(\text{RDBPOT}(\text{SRDHM}(q_{acc}, M_0), n))$ with $M_0 \in [2^{30}, 2^{31})$ (gemmlowp/TFLite semantics, see `CONTRACTS.md`). Products of two INT8 values need 15 bits, so a 32-bit accumulator cannot overflow for $K \le 2^{16}$ (proof in the earlier text, Sec. II-E; it is correct and kept).

Note: the current NPU outputs INT32 accumulators; requantization runs in software. A hardware requantizer is part of the next NPU revision.

## III. The NeuralRV testbed as built

| Block | What the RTL implements |
|---|---|
| CPU | 5-stage RV32IM_Zicsr, forwarding, load-use stall, multi-cycle MUL/DIV, 2-way L1 I$ and write-through D$ (16 sets x 16 B), static not-taken branches |
| Bus | 2-level AXI4 arbiter (CPU0/CPU1; CPU/DMA/USB), 1->14 demultiplexing interconnect, one outstanding read and one write |
| NPU | 2 KB dual-port SRAM (ping-pong buffers A/B), 4-entry command queue, one 4x4 INT8 weight-stationary array: 4 rows x INT32 accumulators, one activation element broadcast per cycle -> **4 MAC/cycle**; bias add, ReLU; 33 engine cycles per tile (load 4 weight rows + x + 4 bias, 5 compute, 4 write-back) |
| DMA | AXI4 master, INCR bursts up to 255 beats, 2-D strides, MMIO configuration (0x8000_6000) or custom-0 instruction trigger |
| Memories | 32 KB IMEM per hart (fetch only), 32 KB shared DMEM |

Peak NPU throughput is $4 \text{ MAC} \times 2 \times f$: **0.10 GOPS at 12.5 MHz, 0.20 GOPS at 25 MHz**. (The earlier 25.6 GOPS figure assumed 256 MAC/cycle at 50 MHz.)

## IV. Methodology

* RTL simulation of `soc_top_pipeline` (both harts instantiated, hart 1 parked) with Icarus Verilog 12.0; firmware `sim/fw/soc_smoke.c` compiled with GCC (`-march=rv32im_zicsr -O2`).
* Cycle counts from the `mcycle` CSR (added for this study), instruction counts from `minstret`; NPU compute cycles from the NPU's own performance counter (`0x8000_3810`).
* Correctness: every NPU result in the run is compared with a software reference (60 checks in total; 0 failures). The stand-alone NPU testbench additionally checks 200 random tiles with random bias/activation settings.
* Workload: $y = Wx$, $W \in \mathbb{Z}_8^{16 \times 16}$, $x \in \mathbb{Z}_8^{16}$. NPU version: 16 tiles of 4x4, buffers alternated A/B, the CPU packs bytes, writes 4 weight words + 1 activation word per tile over MMIO, launches, polls STATUS, reads 4 outputs and accumulates partial sums.

Reproduce: `scripts/run_regression.sh`, then read `build/regress/tb_soc_top_pipeline.log`.

## V. Results

### Table I - 16x16 INT8 GEMV (256 MACs), RTL simulation

| Implementation | Cycles | Instructions | MAC-active cycles | Speed-up vs RV32IM |
|---|---:|---:|---:|---:|
| RV32IM software loop (`mul`) | 3,174 | 2,422 | - | 1.00x |
| NPU 4x4 via MMIO (16 tiles) | 4,368 | 2,370 | 112 (2.6 %) | **0.73x** |

Per tile, the NPU path costs ~273 CPU cycles for 16 MACs; the NPU engine itself needs 33 of them.

### Table II - Cost of moving 64 32-bit words (RTL simulation)

| Mechanism | Cycles | Cycles/word |
|---|---:|---:|
| CPU stores to NPU SRAM (uncached MMIO) | 599 | 9.4 |
| CPU loads from NPU SRAM (uncached MMIO) | 663 | 10.4 |
| CPU loads from DMEM, cold D$ (write-no-allocate) | 604 | 9.4 |
| DMA DMEM -> NPU SRAM, one 64-beat burst (incl. setup + status polling) | 226 | 3.5 |

### Discussion

1. **The interface, not the array, sets performance.** With ~10 cycles per MMIO word and per-tile packing, launch and polling, a 16-MAC tile costs ~17 cycles per MAC - more than the ~12 cycles per MAC of the RV32IM loop. Amdahl's law [27] applies twice: the MAC phase is 2.6 % of the offloaded runtime.
2. **Operand reuse is missing.** Each weight is used exactly once per GEMV, so the weight-stationary array never amortises its weight load. Reuse requires batching activations (GEMM, convolution) so that one weight tile serves many input vectors [17], [24].
3. **DMA helps but does not remove control overhead.** The DMA is ~2.7x cheaper per word than CPU stores, but configuring it costs ~6 MMIO writes, which only pays off for blocks well above the 9 words of a 4x4 tile.
4. **Design directions supported by the data:** (a) larger tiles or a true 2-D array so that compute per transferred word grows; (b) compiler-side pre-packing of weights in the NPU layout so the DMA can stream them; (c) an NPU-side sequencer (descriptor list) instead of per-tile CPU launches; (d) interrupt-driven completion instead of polling; (e) on-NPU requantization to INT8 so that 4x fewer output words come back.

## VI. What still has to be measured (open items)

| Item | How | Status |
|---|---|---|
| Fmax of the current top (`fpga_top_pipeline`) | Quartus 24.1 Lite, Timing Analyzer slow 85C, at CLK_HZ = 25 and 50 MHz | TO MEASURE |
| Logic elements, registers, M9K, 9-bit multipliers | Quartus fitter report of the current RTL | TO MEASURE (old 84,620-LE figure is from an older top) |
| Board-level correctness | Program DE2-115, check LEDG = 0xF and `NRV OK` on UART | TO MEASURE |
| Power | Quartus Power Analyzer with a VCD from the smoke test (estimate) and a board current measurement on the 1.2 V core rail (measurement) | TO MEASURE |
| Energy per inference | power x runtime for a real model (e.g. the DHT11 anomaly MLP, a keyword-spotting MLP) | TO MEASURE |
| GEMM / convolution with reuse | extend `soc_smoke.c` with batched GEMM and DMA-fed tiling | TO DO |
| Comparison baselines | same kernels on an off-the-shelf core (e.g. VexRiscv on the same FPGA, or a Cortex-M class MCU with CMSIS-NN) | TO DO |

## VII. Threats to validity

* All results are from RTL simulation; they are cycle-accurate for this RTL but say nothing about achievable clock frequency.
* The GEMV workload has no data reuse and favours the CPU; GEMM/conv results will differ.
* The firmware is hand-written C with `-O2`; a better driver (pre-packed weights, unrolled MMIO) would shift the numbers, which is exactly the point of item (b) above.

## VIII. Withdrawn claims from the Sep 2026 text

| Claim | Why withdrawn |
|---|---|
| 16x16 output-stationary systolic NPU, 256 MAC/cycle | RTL is a 4x4 weight-stationary array, 4 MAC/cycle |
| 25.6 GOPS at 50 MHz | Follows from the 256-MAC assumption; real peak 0.10-0.20 GOPS at 12.5-25 MHz |
| 94.2 % MAC utilisation, 5.8 % stall | Not measured; measured utilisation on GEMV is 2.6 % |
| 657.9x over RV32I, 95.1x over RV32IM | Not measured; measured NPU path is 0.73x of RV32IM on 16x16 GEMV |
| <420 mW core power | Never measured |
| Quartus Table III (CPU 68.4 MHz, NPU 54.2 MHz, 23 % logic) | Not produced by any report in the repository; the only fit report (84,620 LEs, -19.5 ns slack at 50 MHz) is from an older top level |
| Zero-skipping sparsity | `enable_sparsity` was never implemented |

## IX. Conclusion (provisional)

A 4x4 INT8 MAC array behind a memory-mapped interface does not beat a pipelined RV32IM core on GEMV: 0.73x end-to-end, with the MAC array busy only 2.6 % of the time. The measurements localise the loss in data movement and per-tile control, and they define the next experiments: DMA-fed, reuse-friendly tiling and a larger, sequencer-driven array, all measured on the FPGA for Fmax, resources and power.

## References

[1] V. Sze, Y.-H. Chen, T.-J. Yang, and J. S. Emer, "Efficient processing of deep neural networks: A tutorial and survey," *Proc. IEEE*, vol. 105, no. 12, pp. 2295-2329, 2017.
[3] W. Shi, J. Cao, Q. Zhang, Y. Li, and L. Xu, "Edge computing: Vision and challenges," *IEEE IoT J.*, vol. 3, no. 5, pp. 637-646, 2016.
[4] M. Horowitz, "Computing's energy problem (and what we can do about it)," *ISSCC*, 2014, pp. 10-14.
[6] N. P. Jouppi et al., "In-datacenter performance analysis of a tensor processing unit," *ISCA*, 2017.
[7] N. P. Jouppi et al., "Ten lessons from three generations of Google TPU platforms," *IEEE Micro*, vol. 41, no. 6, 2021.
[10] B. Jacob et al., "Quantization and training of neural networks for efficient integer-arithmetic-only inference," *CVPR*, 2018.
[11] A. Gholami et al., "A survey of quantization methods for efficient neural network inference," in *Low-Power Computer Vision*, CRC, 2022.
[12] R. Krishnamoorthi, "Quantizing deep convolutional networks for efficient inference: A whitepaper," arXiv:1806.08342, 2018.
[13] M. Nagel et al., "A white paper on neural network quantization," arXiv:2106.08295, 2021.
[17] Y.-H. Chen, T. Krishna, J. S. Emer, and V. Sze, "Eyeriss: An energy-efficient accelerator for deep convolutional neural networks," *IEEE JSSC*, vol. 52, no. 1, 2017.
[24] H. T. Kung, "Why systolic architectures?," *Computer*, vol. 15, no. 1, pp. 37-46, 1982.
[26] S. Williams, A. Waterman, and D. Patterson, "Roofline: An insightful visual performance model for multicore architectures," *CACM*, vol. 52, no. 4, 2009.
[27] G. M. Amdahl, "Validity of the single processor approach to achieving large scale computing capabilities," *AFIPS*, 1967.
[28] J. E. Smith, "Decoupled access/execute computer architectures," *ACM TOCS*, vol. 2, no. 4, 1984.
[30] ARM, *AMBA AXI and ACE Protocol Specification*, IHI 0022E, 2011.
[31] Intel, *Cyclone IV Device Handbook*, Vol. 1.

(Reference numbers kept from the earlier text so that cross-references in other documents stay valid.)
