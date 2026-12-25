<div align="center">

# NeuralRV

**An open RISC-V edge-AI system-on-chip: plain C loops run on a small systolic array,
and a confidence- and energy-adaptive neural accelerator goes from Verilog to a Tiny Tapeout ASIC slice.**

[![CI](https://github.com/Karmanyavadhikaraste17/NeuralRV/actions/workflows/ci.yml/badge.svg)](https://github.com/Karmanyavadhikaraste17/NeuralRV/actions/workflows/ci.yml)
[![License](https://img.shields.io/badge/license-Apache--2.0-blue.svg)](LICENSE)
![ISA](https://img.shields.io/badge/ISA-RV32IM__Zicsr-informational)
![FPGA](https://img.shields.io/badge/FPGA-DE2--115%20(Cyclone%20IV%20E)-orange)
![ASIC](https://img.shields.io/badge/ASIC-SKY130%20Tiny%20Tapeout-success)

[Overview](#overview) · [Results](#key-results) · [Quick start](#quick-start) ·
[Repository map](#repository-map) · [Status](#project-status) · [Papers](#papers) · [Cite](#citing-neuralrv)

</div>

---

## Overview

NeuralRV is a complete hardware/software stack for always-on machine learning on small
devices. You write plain C, as on an Arduino or ESP32, and the same program drives GPIO, UART,
sensors and a neural accelerator on the FPGA, in simulation or on a LiteX/VexRiscv SoC.

**You do not need to know the hardware to use it.** Put `#pragma nrv` in front of an ordinary loop, or call
`nrv_matvec(y, A, x, 32, 64)`; the library plans the work for the array and stays in plain C when that is faster
([`sw/nrv/README.md`](sw/nrv/README.md)):

```c
#pragma nrv
for (int n = 0; n < 512; n++) {
    int acc = 0;
    for (int t = 0; t < 64; t++)
        acc += h[t] * x[n + 63 - t];
    y[n] = acc;
}
```

The project consists of eight modules with small interfaces that can be read, tested and shown one by one:
[`docs/PROJECT_MODULES.md`](docs/PROJECT_MODULES.md).

The hardware research contribution is the **NPU v2.1 adaptive vector-matrix unit**. It computes a layer with 4-bit
weights first and can add the remaining 4 bits later: the weights are split into planes, `w = 16·hi + lo`, and the
second pass reuses the sums of the first. The escalated layer is **bit-identical to an INT8 (W8A8) layer** with
weights in -119..119 (arithmetic proven, RTL checked in simulation). A hardware unit can take the decision to stop, escalate or skip from the
top-1/top-2 margin and an energy level; `sdk/examples/vmm_adaptive_demo` uses it. **In networks compiled by `nrvc` the
decision is made once per inference, in software, at the network output**, and partial sums are reused in the first bit-plane layer.

```mermaid
flowchart LR
    subgraph SoC["NeuralRV SoC (own RTL)"]
        CPU0["RV32IM_Zicsr<br/>5-stage core x2<br/>L1 I/D caches"] --> XBAR["AXI4 crossbar<br/>15 slaves"]
        DMA["DMA"] --> XBAR
        XBAR --> MEM["IMEM / DMEM"]
        XBAR --> PER["GPIO · UART · Timer<br/>7-seg · IRQ · soft I2C"]
        XBAR --> PMU["PMU + WFI<br/>clock gating"]
        XBAR --> NPU["NPU v2.1 adaptive VMM<br/>W4A8 → confidence → W8A8"]
    end
    SDK["C SDK · Arduino core"] --> CPU0
    NRVC["nrvc compiler<br/>ONNX → INT8/INT4/bit-plane C"] --> SDK
    NPU -. same RTL .-> TT["Tiny Tapeout<br/>SKY130 slice"]
    NPU -. CFU / bus port .-> LITEX["LiteX + VexRiscv"]
```

| Layer | What is in this repository |
|---|---|
| **CPU and SoC** | Own 5-stage RV32IM_Zicsr pipeline (two harts), block-RAM L1 caches, AXI4 crossbar, DMA, interrupts, WFI and a power-management unit |
| **Accelerators** | Legacy 4x4 INT8 weight-stationary array; NPU v2.1 adaptive VMM with zero-skip, TFLite-exact requantiser and hardware early-exit / escalation |
| **C on the array** | `libnrv` (matrix, filter, image, CNN, statistics functions) and `nrvcc`, which translates marked C loops; same source on 4x4, 8x8, 16x16 arrays, on LiteX and on a PC |
| **Software** | `nrvc` ONNX compiler with a bit-exact NumPy golden model, `nrv_nn` kernel library, C SDK with 21 examples, Arduino board package |
| **Platforms** | Terasic DE2-115 (Quartus), Verilator/Icarus simulation, LiteX + VexRiscv (DE2-115, Arty A7, simulation) |
| **Silicon** | SKY130 Tiny Tapeout submission (8x2 tiles) of the adaptive VMM slice |
| **Models** | Speech Commands keyword spotting (DS-CNN), CWRU bearing-fault detection (1-D CNN), DHT11 anomaly MLP |

## Key results

All numbers below come from files in this repository. **Energy figures are estimates** from
post-layout SKY130 per-MAC energy or Quartus PowerPlay (vectorless); board and silicon
measurements are still to come (see [Project status](#project-status)).

### Plain C on the 4x4 array (cycles on the RTL, results bit-exact)

| Job | C, `-O2` | C, `-O3` unrolled | With libnrv | Gain over the faster C |
|---|---:|---:|---:|---:|
| CNN layer, 16 filters 3x3x8 | 960,549 | 1,027,798 | 125,443 | **7.7x** |
| FIR filter, 64 taps, 512 samples | 365,795 | 222,543 | 44,446 | **5.0x** |
| Covariance, 64 samples x 16 | 380,332 | 336,676 | 89,271 | 3.8x |
| Matrix product, 16x32 by 32x16 | 113,777 | 78,142 | 33,108 | 2.4x |
| Neural layer, 32 x 64, every weight used once | 24,369 | 15,462 | 18,524 | **0.8x (C wins)** |

The array pays when weights are used several times. With weights that are used once, the 32-bit bus is the limit and
well-optimised C is faster. Cycle counts move by up to about 10 % with code placement (512-byte caches).
All thirteen jobs, first-call costs, the LiteX numbers and the cases where C wins: [`sw/nrv/README.md`](sw/nrv/README.md).

### Keyword spotting on Google Speech Commands v0.02 (12 classes)

| Model | Weights | MACs | Float | INT8 (bit-exact) | Static W4A8 | Adaptive cascade (threshold 24) |
|---|---:|---:|---:|---:|---:|---|
| DS-CNN-64 | 22.6 k | 2.66 M | 94.06 % | **94.06 %** | 93.16 % | 94.03 % (INT8 on the same clips: 94.07 %), 11.7 % of clips escalate |
| DS-CNN-32 | 7.2 k | 0.82 M | 92.65 % | **92.53 %** | 89.45 % | 92.40 % (INT8 on the same clips: 92.50 %), 13.7 % escalate |

5,688 test clips: 5,171 from the official list (unknown words subsampled) and 517 generated silence clips. The cascade columns use 3,000 of
them. One training run, weights quantised after training.

**MAC energy of the cascade (estimate):** 0.73x / 0.80x of INT8 on the *same adaptive* chip. Against the smaller
INT8-only version of the chip it is 0.91x / **1.00x** (both post-route, v2.0). The gain therefore depends on
whether the chip needs the adaptive datapath anyway. A comparison with the best *static* mixed-precision model is still
open (`models/kws_dscnn/kws_static_vs_cascade.py`).

The trained DS-CNN-32 runs on the RISC-V RTL in simulation with every logit bit-exact
(14.6 M cycles per clip in C, 8.1 M with the array through libnrv, 0.33 s at 25 MHz). Details: [`models/kws_dscnn/RESULTS.md`](models/kws_dscnn/RESULTS.md).

### FPGA implementation (Quartus Prime 24.1, Cyclone IV E EP4CE115)

| Build | Logic elements | M9K | Fmax (slow 85 °C) | Clock used |
|---|---:|---:|---:|---|
| SoC + legacy NPU + WFI/PMU | 16,089 (14 %) | 115 | 57.0 MHz | **50 MHz** (+2.46 ns slack) |
| SoC + NPU v2.1 | 23,402 (20 %) | 122 | 42.0 MHz | 25 MHz (+11.97 ns slack) |

**These figures describe the RTL before the fixes of 25 Dec 2026** (CPU, arbiter, DMA). It must be compiled again before
it goes on a board; older bitstreams contain faults that hang the CPU ([`docs/RTL_FIXES.md`](docs/RTL_FIXES.md), section G).
All seven runs: [`docs/QUARTUS_RESULTS.md`](docs/QUARTUS_RESULTS.md).

### ASIC slice and coupling study

* **SKY130 Tiny Tapeout slice (v2.0):** full RTL-to-GDS with 0 DRC and 0 LVS errors, about 60 MHz typical.
  W4A8 costs **0.66x** the energy per MAC of the INT8-only chip and 0.53x of W8A8 on the same chip (post-layout
  estimates at full throughput; the SoC reloads weights for every chunk and does not reach that throughput). v2.1 adds the bit-plane datapath;
  three pipelining fixes (v2.1b) bring the slow-corner slack at 50 MHz from −5.13 ns to **−0.52 ns**
  after global routing (typical corner +8.90 ns, about 90 MHz), with every change checked bit-exact.
  See [`asic/README.md`](asic/README.md).
* **Tight vs loose coupling (LiteX/VexRiscv):** a custom-instruction (CFU) port wins small single-use layers by
  1.5–4x; a DMA bus port wins wide re-used convolutions by 1.8–2.2x. The two ports are **not equal in size**: 4 multipliers and 1 KB on the
  CFU, 16 multipliers and 4 KB on the bus. On whole CWRU models, averaged over 6 link orders, the best gain is **2.0 ± 0.1x**
  over software; which port wins depends on code placement except for the bit-plane model. See [`litex/RESULTS_v2.md`](litex/RESULTS_v2.md).
* **CWRU bearing faults, 3 seeds, hard split:** on the small model, partial-sum reuse reaches INT8 accuracy in 3/3 seeds at
  0.87 ± 0.06x the MAC energy of INT8 on the same chip (1.08x of the INT8-only chip). The best static mix needs 0.92x (difference
  not significant, n = 3), and a cascade of two separate models needs 0.63x but 1.5x the weight memory. The larger model
  shows no gain. See [`models/flagship_study/MULTISEED_SUMMARY.md`](models/flagship_study/MULTISEED_SUMMARY.md).

## Quick start

### 1. Run the whole test suite (Linux, WSL2 or macOS)

```bash
git clone https://github.com/Karmanyavadhikaraste17/NeuralRV.git && cd NeuralRV
./run_all_tests.sh          # about 8 minutes; suites whose tools are missing are skipped and listed
```

Requirements: Icarus Verilog 11+, Verilator 5+, Python 3.10+ (`pip install -r requirements.txt`),
a RISC-V GCC (`riscv64-unknown-elf-gcc` or xPack `riscv-none-elf-gcc`); optionally Yosys,
cocotb and `arduino-cli`. Expected output and tool versions: [`docs/TESTING.md`](docs/TESTING.md).

### 2. Write C for the SoC

```c
#include <stdio.h>
#include <neuralrv.h>

int main(void) {
    nrv_gpio_mode(NRV_LED0, NRV_GPIO_OUTPUT);
    printf("Hello from NeuralRV!\n");      /* UART, 115200 8N1 */
    for (;;) {
        nrv_gpio_toggle(NRV_LED0);
        nrv_delay_ms(250);
    }
}
```

```bash
make -C sdk APP=examples/blink sim           # run on the RTL in simulation
make -C sdk APP=examples/blink flash-jtag    # run on the DE2-115
```

Twenty-one examples cover GPIO, UART, interrupts, DMA, both NPUs, plain C on the array (`nrv_hello`, `nrv_pragma`,
`nrv_cookbook`), sensors over I2C, low-power sleep and complete neural networks: [`sdk/README.md`](sdk/README.md).

### 3. Compile your own model

```bash
python neuralrv_compiler.py model.onnx --calib calib.npy -o build --name mymodel
```

`nrvc` quantises per channel (TFLite scheme), plans a static memory arena and emits C that is
bit-exact against its NumPy golden model: [`compiler/README.md`](compiler/README.md).

### 4. Build the FPGA image

Open `synth/NeuralRV_DE2_115.qpf` in Quartus Prime Lite 24.1 and follow
[`docs/BOARD_STEPS_QUARTUS.md`](docs/BOARD_STEPS_QUARTUS.md).

## Repository map

| Path | Contents |
|---|---|
| [`rtl/`](rtl/) | SoC Verilog: CPU, caches, AXI4, DMA, peripherals, PMU, legacy NPU |
| [`rtl/npu_v2/`](rtl/npu_v2/README.md) | NPU v2.1 adaptive VMM with AXI-Lite, AXI4 and CFU ports |
| [`sim/`](sim/) | Unit and SoC testbenches, NPU v2 verification, sensor models |
| [`sdk/`](sdk/README.md) | C SDK: startup, drivers, linker script, examples, simulation runner |
| [`arduino/`](arduino/README.md) | Arduino IDE / `arduino-cli` board package |
| [`compiler/`](compiler/README.md) | `nrvc` ONNX → C compiler and golden model |
| [`sw/nrv/`](sw/nrv/README.md) | `libnrv` and `nrvcc`: the systolic array from plain C |
| [`sw/nrv_nn/`](sw/nrv_nn/) | Integer neural-network kernels called by compiled models |
| [`models/`](models/) | Training scripts, pretrained models and results (KWS, CWRU, DHT11) |
| [`litex/`](litex/README.md) | LiteX/VexRiscv platform and coupling study |
| [`asic/`](asic/README.md) | SKY130 flow, results and the Tiny Tapeout submission |
| [`synth/`](synth/) | Quartus project for the DE2-115 |
| [`papers/`](papers/) | Paper drafts P1–P3 and the thesis outline |
| [`docs/`](docs/README.md) | Architecture, memory map, contracts, energy method, reports, research notes |
| [`tools/`](tools/), [`scripts/`](scripts/) | Energy tools, UART loader, regression and generator scripts |

## Project status

| Area | Status |
|---|---|
| RTL, SDK, compiler, LiteX platform | Verified in simulation; all test suites pass |
| FPGA fit and timing | Measured in Quartus for older RTL (seven configurations); to be repeated |
| Keyword spotting and CWRU accuracy | Measured on real datasets |
| Energy per inference | **Estimated** (post-layout per-MAC energy, PowerPlay vectorless) |
| Board bring-up and INA226 power measurement | Planned (kit and method ready: [`docs/ENERGY_METHOD.md`](docs/ENERGY_METHOD.md)) |
| Tiny Tapeout v2.1 hardening (DRC/LVS) | **Not done.** v2.1 has only been placed and globally routed; the GitHub Action must produce the GDS. Target shuttle TTSKY27a |

Full status, evidence and the dated plan to April 2028: [`docs/PROJECT_STATUS.md`](docs/PROJECT_STATUS.md).
Block-by-block detail: [`docs/FEATURE_STATUS.md`](docs/FEATURE_STATUS.md).

## Papers

| Draft | Topic | Target venue |
|---|---|---|
| [P1](papers/P1_gap3_gap5_tiny_array_precision_gating/) | When does precision scaling pay off on a tiny array? | AICAS 2027 |
| [P2](papers/P2_gap1_confidence_energy_bitplane_cascade/) | Confidence- and energy-gated bit-plane cascade | ISCAS 2028 |
| [P3](papers/P3_gap4_gap8_open_platform/) | An open, measured RISC-V + NPU platform | VLSID 2028 |

The literature review behind these drafts is in [`docs/research/`](docs/research/).

## Contributing

Bug reports and pull requests are welcome. Please read [`CONTRIBUTING.md`](CONTRIBUTING.md);
in short, run `./run_all_tests.sh` before opening a pull request and keep every
number in the documentation traceable to a log or a script.

## Citing NeuralRV

If you use NeuralRV in academic work, please cite it using [`CITATION.cff`](CITATION.cff)
(GitHub shows a **Cite this repository** button).

## License

Copyright 2026 Manav Sharma. Licensed under the [Apache License 2.0](LICENSE).
Third-party components keep their own licenses; see [`NOTICE`](NOTICE).
