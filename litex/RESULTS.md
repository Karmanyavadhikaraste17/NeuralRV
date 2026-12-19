# Loose vs tight coupling of the same INT8 dot-product unit: first measurements

**Platform:** LiteX `0795032` SoC with VexRiscv `full` / `full+cfu` (RV32IM, 4 KiB I$ and
4 KiB D$, dynamic branch prediction), 128 KiB on-chip main RAM, Wishbone 32-bit bus.
Simulated cycle-accurately with Verilator 5.020 on the real RTL. Software is compiled with
riscv64-unknown-elf-gcc 13.2 (`-march=rv32im`); kernels use `-O2`, the rest `-Os`.
**Metric:** `mcycle` and `minstret` deltas around each kernel. Each kernel runs twice and
the second (warm-cache) run is reported. Reading `mcycle` costs 3 cycles, which is not
subtracted. **Every result is checked bit-exactly** against the SW (`-O2`) golden output:
76/76 PASS. Raw data: [`sim/results.csv`](sim/results.csv). Reproduce with
`cd sim && python3 run_bench.py`.

## What is compared

| method | coupling | hardware | per 4 MACs, the CPU issues |
|---|---|---|---|
| `SW` | none | RV32IM, plain C loop | 8x `lb`, 4x `sub`, 4x `mul`, 4x `add`, plus loop overhead |
| `SW_U4` | none | same, 4 accumulators, unrolled | same work, less overhead |
| `MMIO` | **loose**: Wishbone slave at 0x8200_0000, 1-cycle ack | `nrv_dot4_core` | 2 `lw` (cached) + 2 uncached `sw` (X, then W triggers MAC) |
| `MMIO_U4` | loose, 4x unrolled, loads hoisted | same | same instructions, better scheduled |
| `CFU` | **tight**: VexRiscv CFU (custom-0 R-type), 1-cycle registered response | **same** `nrv_dot4_core` | 2 `lw` + 1 `cfu` |
| `CFU_U4` | tight, 4x unrolled, loads hoisted (inline asm) | same | same |
| `NPU` | loose, coarse-grained: **student's `rtl/axi4_npu_slave.v`** behind LiteX Wishbone→AXI4 bridge | 4x4 INT8 systolic tile | per 16 MACs: 5 stores (tile) + 1 start + status polling + 4 loads |

All three dot4 variants use the same Verilog datapath (`rtl/nrv_dot4_core.v`), so any
difference between them comes from the coupling. The input zero-point (CONTRACTS.md §1)
is applied in hardware: 9-bit `off`, 10-bit operands. The student's NPU has no
zero-point support, so its path adds a weight-static row-sum correction (gemmlowp
style), computed once and not timed.

## Main table (`full+cfu` SoC, registered CFU response)

| workload | MACs | SW cycles | SW_U4 | MMIO | MMIO_U4 | CFU | **CFU_U4** | NPU (own) |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| MV 16x64 | 1024 | 10463 | 6744 | 2904 | 2048 | 2596 | **1471** | 6802 |
| MV 64x64 | 4096 | 44851 | 28020 | 12700 | 9212 | 11448 | **6907** | 28526 |
| MV 256x256 (64 KiB W > 4 KiB D$) | 65536 | 861883 | 494824 | 252232 | 192240 | 232128 | **158447** | 510313 |
| MLP 16→16→2 (+requant, ReLU, argmax) | 288 | 4416 | 3554 | 2380 | 2274 | 2246 | **2056** | 3855 |

### Speed-up vs pure software (`SW`, -O2) and MAC/cycle

| workload | SW_U4 | MMIO | MMIO_U4 | CFU | CFU_U4 | NPU | MAC/cycle: SW → MMIO_U4 → CFU_U4 |
|---|---:|---:|---:|---:|---:|---:|---|
| MV 16x64 | 1.55x | 3.60x | 5.11x | 4.03x | **7.11x** | 1.54x | 0.098 → 0.500 → **0.696** |
| MV 64x64 | 1.60x | 3.53x | 4.87x | 3.92x | **6.49x** | 1.57x | 0.091 → 0.445 → **0.593** |
| MV 256x256 | 1.74x | 3.42x | 4.48x | 3.71x | **5.44x** | 1.69x | 0.076 → 0.341 → **0.414** |
| MLP 16-16-2 | 1.24x | 1.86x | 1.94x | 1.97x | **2.15x** | 1.15x | 0.065 → 0.127 → **0.140** |

### Tight vs loose (CFU_U4 / MMIO_U4), retired instructions, code size

| workload | tight-coupling gain (MMIO_U4 cycles / CFU_U4 cycles) | instret SW / MMIO_U4 / CFU_U4 | IPC SW / MMIO_U4 / CFU_U4 |
|---|---:|---|---|
| MV 16x64 | **1.39x** | 8375 / 1478 / 1205 | 0.80 / 0.72 / 0.82 |
| MV 64x64 | **1.33x** | 33383 / 5702 / 4613 | 0.74 / 0.62 / 0.67 |
| MV 256x256 | **1.21x** | 526631 / 80966 / 64325 | 0.61 / 0.42 / 0.41 |
| MLP 16-16-2 | **1.11x** | 3346 / 1500 / 1408 | 0.76 / 0.66 / 0.68 |

Kernel code size (bytes, `.text`, -O2): SW 92 · SW_U4 272 · MMIO 136 · MMIO_U4 276 ·
CFU 112 · CFU_U4 248 · NPU 540 (+80 B row-sum prep). The whole app is 7.5 KiB of `.text`
on `full` and 7.9 KiB on `full+cfu`.

### Ablations (other configs in `results.csv`)

- **CFU response latency.** A combinational (0-latency) CFU response (`--cfu-comb`) is
  **slower** than the registered one: CFU_U4 16x64 takes 1663 vs 1471 cycles,
  64x64 7675 vs 6907, 256x256 170735 vs 158447 (+8%). With VexRiscv's
  `CfuPlugin(stageCount=1)`, a registered response fits the pipeline without stalls. A
  0-latency response also puts the multiplier on the execute-stage critical path.
  Registered is better for both cycles and Fmax.
- **CPU variant.** `full` (no CFU) runs the SW, MMIO and NPU kernels 0-1% *slower*
  than `full+cfu` on the GEMVs, and 2-5% slower on the branch-heavy MLP. The CFU build
  turns on `earlyBranch` in VexRiscv, which lowers the branch penalty. That build is
  therefore not a handicap for the baseline; if anything it slightly helps it.
- **Re-runs are deterministic.** After a datapath refactor (moving the SETACC/SETOFF
  operand off the multiplier inputs) all 76 rows were re-simulated and were identical.

## What this first data point says (for the research write-up)

1. **Most of the speed-up comes from having a SIMD dot-product at all; the coupling adds
   a smaller factor on top.** On this SoC (a single-master bus with a 1-cycle-ack
   slave), the loose MMIO version already reaches 4.5-5.1x. The tight CFU adds 1.2-1.4x
   on top, about 7x in total. The tight advantage **shrinks as the working set outgrows
   the D$**: 1.39x at 16x64, 1.21x at 256x256, because both versions then wait on
   memory.
2. **Software scheduling matters as much as the coupling.** The plain CFU loop
   (`CFU`, 4.0x) is only about 10% better than plain MMIO. The VexRiscv load-use bubble
   sits right before the custom instruction, and GCC's default RV32 tuning does not
   hide it. Hoisting the loads (`CFU_U4`) is worth 1.76x by itself. A fair
   loose-vs-tight paper has to report compiler and kernel effort, not only hardware.
3. **Amdahl's law at the TinyML scale.** On the 16→16→2 MLP, requantization (64-bit
   SRDHM), argmax, and call overhead dominate, so even the CFU gives only 2.15x. To go
   further the accelerator has to take over requantization and the
   activation-to-activation chaining (P4's `nrv_requant`), not just add MACs.
4. **The student's 4x4 AXI NPU is currently *slower* than an unrolled software loop**
   once it is driven per tile from the CPU: 0.99x of SW_U4 and about 1.5x of plain SW.
   Each 16-MAC tile costs about 11 bus transactions through the Wishbone→AXI-Lite→AXI4
   bridge plus a polling loop. In the loose-coupled design, data movement and control
   cost far more than the MACs. Making it pay needs either (a) DMA or burst streaming
   with weights kept resident and double buffering (the RTL has buffers A and B; this
   benchmark only uses A), or (b) a larger tile. This is the quantitative motivation for
   the adaptive VMM (`rtl/npu_v2`).
5. **Generic area cost** (yosys, see `synth/yosys_compare.md`): the CFU hook in VexRiscv
   costs +61 LUT4 and +9 FF. The MMIO wrapper costs +78 LUT4 and +32 FF more than the
   CFU wrapper around the same datapath (about 1.3k LUT4 with LUT-built multipliers;
   about 4 embedded multipliers in Quartus). In this setup tight coupling is cheaper
   and faster.

## Caveats (read before quoting the numbers)

- The cycles come from simulation of on-chip RAM. On the DE2-115 with SDRAM
  (IS42S16320, L2 8 KiB), the 256x256 case and the NPU and MMIO cases will be somewhat
  slower. The *relative* loose/tight picture should hold, but measure it on the board
  with `litex/sw/nrv_bench`, which prints the same `RES,` lines.
- The MMIO slave here is the best case for loose coupling: single master and a 1-cycle
  ack. A crossbar, clock-domain crossing, or AXI interconnect (like the student's own
  SoC) adds latency to every store and widens the gap.
- No energy numbers yet. The research question needs power as well as cycles: use the
  Quartus PowerPlay estimate with a VCD from `nrv_sim.py --trace`, or measure on the
  board.
- Fmax is not measured here: Quartus is not available in this environment. Run
  `python3 boards/de2_115_nrv.py --build` and read `*.sta.summary`.
