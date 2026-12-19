# Yosys generic estimates: VexRiscv vs the NeuralRV hand-written core (NOT Quartus results)

Produced by `./yosys_compare.sh` (Yosys 0.33) and summarised by `parse_yosys.py`.
- **C4E** columns: `synth_intel -family cycloneive`. Cells are Cyclone IV E logic cells
  (LUT4) and `dffeas`. "RAM blocks" counts `altsyncram` instances (M9K).
  **Multipliers are built from LUTs**, because Yosys does not map to the embedded 9x9/18x18
  multipliers. Quartus would use DSP blocks, so multiplier-heavy designs (vex_full,
  nrv_cfu/mmio, npu) look much larger here than they will in Quartus.
- **LUT4 / depth** columns: technology-independent synthesis with inferred RAMs kept as
  `$mem` cells, followed by `abc -lut 4` and `ltp -noff`. Logic depth is the number of
  LUT4 levels on the longest register-to-register path. There are no carry chains, so
  adders count as several levels. Use it only to compare designs with each other.
- Multipliers: `$mul` cells after `proc; flatten; opt; wreduce`, given as count x result width.

| design | C4E LUT4 cells | C4E FFs | C4E RAM blocks | LUT4 cells (depth flow) | FFs (depth flow) | $mem cells kept | LUT4 logic depth (ltp) | multipliers (width) |
|---|---|---|---|---|---|---|---|---|
| vex_min | 1468 | 856 | 2 | 1445 | 856 | 1 | 24 | 0 |
| vex_lite | 2692 | 1090 | 5 | 2633 | 1090 | 3 | 25 | 0 |
| vex_full | 6974 | 1703 | 12 | 7004 | 1703 | 8 | 24 | 2x32b, 2x34b |
| vex_fullcfu | 7035 | 1712 | 12 | 7145 | 1712 | 8 | 29 | 2x32b, 2x34b |
| nrv_cfu | 1389 | 74 | 0 | 1315 | 74 | 0 | 28 | 4x18b |
| nrv_mmio | 1467 | 106 | 0 | 1385 | 106 | 0 | 28 | 4x18b |
| nrv_cpu_pipeline | 19013 | 12012 | 0 | 23951 | 10982 | 1 | 50 | 1x64b |
| nrv_npu_axi | 48381 | 17359 | 0 | 3953 | 909 | 1 | 25 | 8x16b |

Reading the table:
- **VexRiscv `full`** has 4 KiB I$ and 4 KiB D$ in 12 M9K, a pipelined multiplier, and a
  dynamic branch predictor. It is about 7.0k LUT4 (with LUT multipliers) and 1.7k FFs,
  with logic depth **24**.
- **`full+cfu`** adds only the CFU bus and early-branch logic: +61 LUT4 and +9 FFs. Depth
  goes from 24 to 29 because of the branch logic in execute. The dot4 unit itself is a
  separate ~1.3-1.4k LUT4 (its four 10x8 multipliers are in LUTs here; in Quartus they
  would be 4 embedded multipliers).
- **CFU vs MMIO wrapper:** both have the same datapath. The Wishbone version costs +78
  LUT4 and +32 FFs (the X latch and the read-data register). Same depth (28 levels,
  dominated by mult + adder tree + accumulator).
- **NeuralRV `cpu_core_pipeline`** (with its 2x512 B L1 caches) comes out at about 19-24k
  LUT4 and **11-12k FFs**, with depth **50**.
  1. The cache data and tag arrays are written as asynchronously reset register arrays.
     They cannot be inferred as RAM, so about 10k FFs plus read-mux trees replace what
     should be 2-4 M9K blocks. The fix is to remove the reset from the arrays and use the
     synchronous-read RAM template.
  2. The longest path goes `memwb_valid` → forwarding mux → **single-cycle 32x32→64
     multiplier** (`mul_div_unit`) → `result`. This is the path that limits the core to
     about 12.5 MHz. VexRiscv splits its multiply across execute, memory, and writeback.
- **`axi4_npu_slave`**: 4.0k LUT4 and 0.9k FFs, depth 25, when its 2 KiB local RAM is
  kept as `$mem`. In the C4E flow Yosys could not map that dual-port RAM to M9K and
  turned it into 17k FFs. Check the Quartus fitter report: if Quartus also fails to
  infer M9K, rewrite `npu_local_ram.v` with the Intel true-dual-port template (no reset,
  registered read).
