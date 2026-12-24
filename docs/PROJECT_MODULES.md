# NeuralRV as eight linked modules

NeuralRV is large for one person to explain at once. It is built from eight modules with small, documented interfaces.
Each one can be read, tested and demonstrated on its own, and each is a project of normal size. Together they form the chip
and its software.

```mermaid
flowchart TB
    M5["5 C library and loop translator<br/>sw/nrv"] -->|"jobs: registers + local memories"| M4["4 Neural array (NPU v2.1)<br/>rtl/npu_v2"]
    M6["6 Network compiler<br/>compiler, sw/nrv_nn"] -->|"matrix products"| M5
    M7["7 SDK, drivers, Arduino<br/>sdk, arduino"] --- M5
    M1["1 RISC-V processor<br/>rtl/cpu_core_pipeline.v"] -->|"load / store"| M2["2 AXI4 bus and DMA<br/>rtl/axi4_*.v"]
    M2 --> M4
    M2 --> M3["3 Peripherals and power unit<br/>GPIO, UART, timer, PMU"]
    M4 -->|"same Verilog"| M8["8 ASIC slice<br/>asic/tt_submission"]
```

Read the arrows as the only things two modules have to agree on.

| # | Module | Size | Interface to the others | Run it alone |
|---|---|---:|---|---|
| 1 | **RISC-V processor**: RV32IM_Zicsr, five stages, forwarding, hazard interlocks, 512-byte instruction and data caches, traps, WFI (optional branch predictor) | 2.6 k lines Verilog | AXI4 master; instruction set | `make -C sdk APP=examples/hw_selftest sim` |
| 2 | **AXI4 bus and DMA**: crossbar with 15 slaves (generated), arbiter, two-dimensional DMA | 1.9 k | AXI4 | `scripts/run_regression.sh --no-soc` |
| 3 | **Peripherals and power unit**: GPIO, UART, timer, 7-segment, interrupts, clock gating, sleep counters | 1.9 k | registers in [`MEMORY_MAP.md`](MEMORY_MAP.md) | `make -C sdk APP=examples/pmu_wfi_selftest sim` |
| 4 | **Neural array**: 4x4 multiply-accumulate array, 4-bit and 8-bit weights, zero skipping, early exit and escalation | 2.4 k | registers and two 1 KB memories; [`CONTRACTS.md`](CONTRACTS.md) | `sim/npu_v2/run_all.sh --quick` |
| 5 | **C library and loop translator**: planner, about 20 functions, `#pragma nrv` | 2.8 k C, 1.0 k Python | plain C arrays above, `nrv_hal_t` below | `python sw/nrv/tests/run_tests.py` |
| 6 | **Network compiler**: ONNX to integer C with a bit-exact reference model | 2.0 k | C code + weight tables | `python compiler/tests/run_all.py` |
| 7 | **SDK**: startup code, drivers, linker script, examples, Arduino package, simulation runner | 3.5 k | C headers | `make -C sdk APP=examples/blink sim` |
| 8 | **ASIC slice**: module 4 with a pin interface for Tiny Tapeout, SKY130 | 1.7 k | 24 pins | `asic/tt_submission/test` (cocotb) |

A second platform, LiteX with the VexRiscv processor ([`litex/`](../litex/README.md)), replaces modules 1 to 3 by existing open
cores. Modules 4 to 7 run on it unchanged, which shows that the interfaces hold.

## One line of C through all modules

`nrv_matvec(y, A, x, 32, 64)` in a program:

1. **C library (5)**: 2,048 products; predicted 16,540 cycles on the array against 24,640 in C, so the array is used. The matrix is
   cut into two loads of 16 rows, because the weight memory holds 1 KB.
2. **Processor (1)** executes the copy loops. Every store is written through the data cache.
3. **Bus (2)** decodes address `0x8000_3000` and carries each word to the array.
4. **Neural array (4)**: a job of 16 steps computes four rows in 7 x 16 + 14 = 126 cycles. Eight jobs give 32 results.
5. The processor reads the accumulators and stores `y`. Measured: about 18,000 cycles, or 0.7 ms at 25 MHz.

The same exercise works for a sensor sample (3 → 2 → 1 → 5 → 4) or a sleeping processor (3 → 1).

## Reading order

7 (blink, UART) → 1 (follow one instruction through five stages) → 2 (one AXI4 write) → 4 (one job by hand on paper) → 5 → 6 → 8.
Modules 3 and 7 need no prior knowledge; 4 needs two's complement and matrix products; 5 needs 4.

## Which parts existed before

Open RISC-V cores (VexRiscv, Rocket), accelerator generators (Gemmini, NVDLA) and network compilers (TVM, CMSIS-NN) exist and are more
complete than modules 1 to 4 and 6. The contribution of this project lies in the early-exit and escalation scheme of module 4, in the C layer
of module 5, and in the fact that everything from the C loop to the ASIC slice can be inspected in one repository. See
[`research/`](research/) for the literature checks.
