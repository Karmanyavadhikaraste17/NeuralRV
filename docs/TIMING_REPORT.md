# Timing report - Dec 2026

## 0. MEASURED Quartus results (19 Dec 2026)

**MEASURED with Quartus Prime 24.1 Lite on the student's PC, EP4CE115F29C7, 19 Dec 2026**
(fitter + Timing Analyzer multicorner; power = **PowerPlay vectorless estimate**, not a board
measurement). The first compile of the current RTL did **not fit**: `rtl/data_mem.v` (262 kbit)
and `rtl/npu_local_ram.v` (16 kbit) were not inferred as M9K block RAM, giving 286,003
flip-flops / 527,079 LEs. Fixed (19 Dec 2026, `docs/RTL_FIXES.md` F6/F7): DMEM as four 8-bit
RAM lanes under `` `define NEURALRV_QUARTUS_BRAM `` (set in the .qsf), and an unconditional
synchronous read with an external hold register in `npu_local_ram.v`. The three runs below
are after the fix (the run-3 NPU v2 is v2.0; v2.1 with `PIPE_RECOMB` has not been compiled
in Quartus yet).

| Run | Config | Clock | LEs | Regs | M9K | Mem bits | 9-bit mults | Setup slack (slow 85C) | Hold slack | Fmax slow 85C / 0C | PowerPlay total (dyn / static / I/O) |
|---|---|---|---:|---:|---:|---:|---:|---:|---:|---|---|
| 1 | Legacy NPU | 25 MHz | 15,186 (13 %) | 7,563 | 115 (27 %) | 830,464 | 24 | +12.722 ns | +0.302 ns | 52.37 / 56.91 MHz | 253.52 mW (83.61 / 103.27 / 66.64) |
| 2 | Legacy NPU | 50 MHz | 15,243 (13 %) | 7,526 | 115 | 830,464 | 24 | +1.721 ns | +0.345 ns | 54.71 / 58.97 MHz | 327.58 mW (156.11 / 103.54 / 67.92) |
| 3 | NPU v2.0 (`NRV_NPU_V2`) | 25 MHz | 20,032 (17 %) | 8,965 | 121 (28 %) | 830,464 | 40 | +11.974 ns | +0.355 ns | 42.64 / 46.67 MHz | 265.61 mW (95.29 / 103.64 / 66.69) |

* Legacy build: 25 MHz has +12.7 ns slack; **50 MHz closes (+1.7 ns) and is now a supported
  clock** for this build. Fmax 52-55 MHz slow 85C, 57-59 MHz at 0C.
* NPU v2.0 build: Fmax drops to 42.6 MHz (the W4/W8 recombination and requant paths of
  `rtl/npu_v2`); it stays at 25 MHz until v2.1 (`PIPE_RECOMB`) is compiled in Quartus.
* Area cost of the NPU v2.0 slot: +4,846 LEs, +1,402 registers, +6 M9K, +16 9-bit multipliers.
  Engineer A notes that `nrv_vmm_axil`'s per-channel parameter tables keep a reset and
  therefore become flip-flops; `MAXOUT = 2N` is recommended for FPGA builds to keep them small.
* The Yosys logic-depth ranking below predates these numbers and remains useful to find
  the long paths; the top failing paths should now be taken from the Timing Analyzer.

> **Sections 1-4 are pre-Quartus.** They are not Quartus timing results. Quartus is not
> available in the audit environment. The numbers below are *logic levels*
> measured with Yosys 0.33 (`scripts/yosys_report.py depth`) and are only
> useful to rank modules and to compare before/after versions of the RTL.
> The real Fmax must come from the Quartus Timing Analyzer on the DE2-115
> project (`docs/BOARD_STEPS_QUARTUS.md` step 3-4).

## 1. Method

For each module (and for whole sub-systems) the script runs:
`proc; flatten; opt; wreduce; alumacc; memory -nomap`, then replaces every
multiplier by one opaque `DSP_MUL` box and every adder/comparator by one
`CARRY_ALU` box, maps the rest to 4-input LUTs (`abc -lut 4`, the Cyclone IV
LE), and reports `ltp -noff`: the longest combinational path, in boxes + LUTs,
between registers/ports.

Reading the numbers for Cyclone IV E speed grade C7 (rule of thumb only):
one LUT level plus local routing ~0.7-1.0 ns, a 32-bit carry chain ~2-3 ns,
an unregistered 18x18 multiplier ~4-5 ns, M9K clock-to-out ~2-3 ns. So a path
of ~20 levels with a few carry boxes is roughly 20-30 ns, i.e. it fits 25 MHz
(40 ns) with margin and does not fit 50 MHz (20 ns) - consistent with the old
Quartus result (-19.5 ns slack at 50 MHz on an older top level).

"Before" = baseline commit `aa2ea9b` (for `cpu_core_pipeline` and the SoC with
one elaboration fix applied: the multiply-driven `M_I_AR*` nets, otherwise
Yosys refuses the baseline). "After" = current RTL.

## 2. Results

Module-level runs use default parameters. CPU/SoC runs use `CACHE_SETS=2`
(the value the archived DE2-115 top used) to keep Yosys run time bounded; the
caches' own rows show the 16-set numbers.

| Module | Levels before | Levels after | LUT4 before | LUT4 after | FF before | FF after | Longest path (after) | Change |
|---|---:|---:|---:|---:|---:|---:|---|---|
| alu | 9 | 9 | 573 | 573 | 0 | 0 | `b` -> `zero` | - |
| control_unit | 4 | 4 | 46 | 46 | 0 | 0 | opcode -> uses_rs1 | - |
| imm_gen | 4 | 4 | 70 | 70 | 0 | 0 | | - |
| reg_file | 2 | 2 | 106 | 106 | 0 | 0 | (RAM macro) | - |
| csr | 6 | 6 | 290 | 525 | 176 | 176 | mie -> mepc | +mcycle/minstret/mhartid read mux |
| mul_div_unit | 5 | 5 | 396 | 396 | 140 | 140 | div_r -> result mux | - |
| l1_icache (16 sets) | 12 | 12 | 7,063 | 7,062 | 4,946 | 4,947 | cpu_addr -> cpu_hit | refill latch (bug fix), no timing change |
| l1_dcache (16 sets) | 17 | 17 | 19,625 | 19,615 | 5,051 | 5,051 | cpu_addr -> cpu_rdata | - (worst leaf module) |
| axi4_arbiter | 5 | 5 | 469 | 469 | 7 | 7 | wr_owner -> S_WVALID | - |
| **axi4_interconnect** | **17** | **8** | 1,261 | 696 | 10 | 29 | wr_sel -> err responder | bit-field decode instead of 13 chained 32-bit range compares (52 -> 1 carry boxes), DECERR responder, one more slave |
| axi4_dmem_slave | 3 | 3 | 190 | 190 | 87 | 87 | | - |
| axi4_imem_slave | 3 | 3 | 104 | 104 | 48 | 48 | | - |
| **axi4_dma** | 8 | **4** | 14,345 | **1,012** | 8,777 | **541** | w_state -> reg_status | FIFO moved to block RAM (was 8,192 FFs + a 256:1 read mux) |
| axi4_npu_slave | 11 | 12 | 5,606 | 3,129 | 2,714 | 909 | mac_step -> accumulator | DATA_WIDTH 32 -> 8, one array instead of two, control rewritten |
| npu_systolic_array (INT8) | 11 | 9 | 1,205 | 1,418 | 268 | 265 | mac_step -> accumulator mux | column-select fix |
| uart | 5 | 5 | 254 | 254 | 130 | 130 | | - |
| sdram_controller | 9 | 9 | 350 | 367 | 216 | 216 | refresh_cnt compare | case default |
| cpu_core_pipeline (CACHE_SETS=2) | 22 | 23 | 22,772 | 22,867 | 6,699 | 6,700 | exmem address -> D$ tag/hit -> stall -> fetch | +CSR counter read mux (1 level) |
| **soc_top_pipeline** (CACHE_SETS=2, flattened) | **25** | **22** | 66,220 | 52,165 | 25,849 | 16,300 | before: `u_usb.M_ARVALID` -> main arbiter -> interconnect decode/ready -> `u_cpu1.u_dcache` FSM; after: `u_cpu1.memwb_valid` -> forwarding mux -> ALU -> `ex_alu_result` | the bus request/ready loop is no longer the longest path; the CPU EX stage now is |

(The `npu_systolic_array` "before" row is the INT8 configuration of the old
array; the `axi4_npu_slave` "before" row uses the 32-bit default that the old
SoC actually instantiated.)

## 2b. Update 19 Dec 2026 - caches moved to block RAM

The two L1 caches were the deepest leaf modules (D$ 17 levels, I$ 12) and ~81 %
of all flip-flops. They now use synchronous-read tag/data memories (no reset,
one per way) read with the *next* address, so hits stay single-cycle; only
`valid`/`lru` remain flip-flops (details: `docs/RTL_FIXES.md` E6). Same Yosys
flow, default parameters (CACHE_SETS = 16), full report in
`docs/reports/yosys_depth_bram_caches.md` / `yosys_area_soc_bram_caches.md`:

| module | levels before | levels after | LUT4 before | LUT4 after | FF before | FF after | mem macros |
|---|---:|---:|---:|---:|---:|---:|---:|
| l1_icache (16 sets) | 12 | **9** | 7,062 | **466** | 4,947 | **83** | 0 -> 4 |
| l1_dcache (16 sets) | 17 | **10** | 19,615 | **591** | 5,051 | **189** | 0 -> 4 |
| cpu_core_pipeline | 23 (CACHE_SETS=2) | **20** (CACHE_SETS=16) | 22,867 (2 sets) | **3,344** (16 sets) | 6,700 | **1,261** | 1 -> 9 |
| soc_top_pipeline (flattened) | 22 (CACHE_SETS=2) | 22 (CACHE_SETS=16) | 52,165 | **13,276** | 16,300 | **5,434** | 17 -> 33 |

Area (hierarchical generic cells, flattened total): **138,579 -> 57,433 cells,
24,827 -> 5,393 flip-flops**, RAM macros 17 -> 33. The SoC-level longest path is
still the CPU EX stage (path 0 below, `memwb_valid -> forwarding -> ALU ->
ex_alu_result`), which now also feeds the D-cache array address. Paths 1 and 2
below are resolved as far as the arrays are concerned; the tag compare now starts
from a RAM output register instead of a 32:1 flip-flop mux. Cost in cycles: +1
per I-miss, +2 per D-miss (16x16 GEMV: 3174 -> 3212 cycles, +1.2 %).

Because the arrays are now M9K, a bigger cache costs almost no logic: with
`CACHE_SETS=256` (8 KB per cache) the vibration CNN ran 25 % faster
(15.7 M -> 11.8 M cycles per inference). Not the default yet; confirm the M9K
mapping in Quartus first.

## 3. Critical paths and what to do about them

Ranked by expected impact once Quartus confirms them.

0. **CPU execute stage (SoC-level longest path after the fixes, 22 levels).**
   MEM/WB result -> forwarding mux -> operand select -> ALU (carry chain,
   compare) -> result -> EX/MEM. Branch resolution in EX also drives the
   flush of IF/ID. *Recommended:* move branch comparison into its own
   comparator fed directly by the forwarding muxes (not through the ALU
   result mux), and keep the CSR read mux out of the ALU-result path by
   registering CSR reads (they are rare). Not applied (needs CPU tests
   beyond the current smoke firmware, e.g. riscv-tests/riscv-arch-test).
1. **CPU memory stage -> stall -> fetch (cpu_core, ~23 levels).** The
   D-cache hit is computed combinationally from the EX/MEM address (set index
   -> tag RAM read from flip-flops -> 2 x tag compare -> hit), it becomes
   `mem_busy`, which is part of `pipeline_stall`, which gates the I-cache
   request and the PC/IF-ID enables. *Recommended:* register the D-cache hit
   (one-cycle tag lookup started in EX), or move the stall generation to the
   start of the next cycle (`mem_busy` registered, with the replay logic that
   requires). Not applied: it changes pipeline timing and needs new hazard
   tests.
2. **D-cache read data path (17 levels).** Data arrays are flip-flops with a
   128:1 read mux (16 sets x 2 ways x 4 words). *Recommended:* stop resetting
   the data arrays, give them a registered read (M9K) and return load data one
   cycle later (adds a load-use bubble); or reduce CACHE_SETS. Not applied
   (pipeline change).
3. **Bus request/ready loop (arbiters + interconnect + slave READY).**
   `VALID` goes through two arbiter muxes and the interconnect decode, the
   slave's `READY` comes back through the same muxes. The interconnect part is
   now 8 levels (was 17). *Recommended next:* an AXI register slice
   (skid buffer) on AW/W/AR between `u_main_arbiter` and `u_interconnect`; it
   adds one cycle per transaction (MMIO cost would grow from ~9.4 to ~10.4
   cycles/word).
4. **NPU accumulator (9-12 levels incl. one multiplier box and two carry
   chains).** `mac_step` selects the weight column (4:1 mux) and the
   activation byte, then multiply, then 32-bit add. *Recommended:* register the
   selected operands (one extra cycle per tile) or use a fixed shift register
   for the activation stream; let Quartus map the 8x8 product into the 9-bit
   embedded multipliers.
5. **MUL/DIV and the ALU (5-9 levels + carry chains).** Not limiting.

Applied in Phase 1 (regression still 13/13 PASS):
* `axi4_interconnect`: one-hot style bit-field decode, gated READY, real
  DECERR (17 -> 8 levels).
* `axi4_dma`: FIFO to block RAM (8 -> 4 levels, -13k LUT4, -8.2k FF).
* NPU: 32-bit -> 8-bit datapath and a single array (-2.5k LUT4, -1.8k FF).

## 4. Performance numbers that *are* measured (RTL simulation, cycles)

From `build/regress/tb_soc_top_pipeline.log` (firmware `sim/fw/soc_smoke.c`):

| Measurement | Cycles |
|---|---:|
| 16x16 INT8 GEMV, RV32IM software | 3,174 (2,422 instr) |
| 16x16 INT8 GEMV, NPU via MMIO (16 tiles of 4x4) | 4,368 (2,370 instr) -> **0.73x** |
| ... of which NPU compute-state cycles | 112 |
| one NPU command, CTRL write -> irq (engine only) | 33 |
| 64 CPU stores to NPU SRAM (MMIO) | 599 (9.4/word) |
| 64 CPU loads from NPU SRAM (MMIO) | 663 (10.4/word) |
| 64 loads from DMEM, cold D-cache | 604 (9.4/word) |
| DMA 64 words DMEM -> NPU SRAM incl. setup + polling | 226 (3.5/word) |

Peak NPU arithmetic: 4 MAC/cycle -> 0.10 GOPS @ 12.5 MHz, 0.20 GOPS @ 25 MHz,
0.40 GOPS @ 50 MHz (if 50 MHz ever closes). These are upper bounds; the
measured end-to-end GEMV rate at 25 MHz would be 256 MAC / 4,368 cycles =
0.06 MAC/cycle = ~3 MOPS.

## 5. What Quartus must confirm

* Worst setup slack (slow 1200 mV 85C) at CLK_HZ = 25 MHz and 50 MHz.
* That the critical path is one of §3 (expect #1 or #3).
* That `npu_local_ram`, `imem`, `data_mem`, `reg_file`, the DMA FIFO **and
  (since 19 Dec 2026) the cache `tag_w0/1` and `data_w0/1` arrays** are mapped to
  M9K (Fitter > RAM Summary). If Quartus refuses a cache array (e.g. because of
  the byte-enable write in the D-cache), it reports it as "inferred as registers"
  in Analysis & Synthesis > RAM Summary.
* That the branch predictor (disabled) is removed (Analysis & Synthesis >
  "Registers Removed During Synthesis").
