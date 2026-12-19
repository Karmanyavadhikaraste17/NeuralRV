# DE2-115 bring-up with Quartus Prime 24.1 Lite (do this on your own PC)

Nothing in this file has been run by the Phase-1 audit: Quartus is not
available in the audit environment. Every step below is what *you* run, with
what to look for. Write the numbers you get into the "Results" table at the end
and into `README.md`'s status table.

## 0. What you need
* Quartus Prime Lite 24.1 with **Cyclone IV E** device support, the bundled
  USB-Blaster II driver, Questa-Intel FPGA Starter (optional).
* DE2-115, its 12 V supply, USB cable to the **USB-Blaster** port (left, near
  the power jack), and an RS-232 cable or USB-RS232 adapter on the DB9.
* A RISC-V GCC (`riscv-none-elf-gcc` from xPack is fine on Windows), Python 3.
* Optional for power: a multimeter/current probe (see step 7).

## 1. Build the firmware image Quartus will put in the BRAMs
From the repository root (Git Bash / WSL on Windows):
```bash
scripts/build_sim_fw.sh build/fw
```
This produces `build/fw/program.hex` (one 32-bit word per line). The `.qsf`
points `FIRMWARE_HEX` at `../build/fw/program.hex`, and the same image is
loaded into IMEM *and* DMEM (the DMEM copy is needed for `.rodata`; see
`docs/MEMORY_MAP.md` §3). The image is the same self-test that the simulator
runs: on success it lights LEDG[3:0] and prints `NRV OK` on the UART.

Optional sanity check before spending 20 minutes in Quartus:
```bash
scripts/run_regression.sh      # must end with "0 failed"
```

## 2. Open and check the project
1. `File > Open Project > synth/NeuralRV_DE2_115.qpf`.
2. `Assignments > Settings > General`: top-level entity must be
   **`fpga_top_pipeline`** (the old `fpga_top_de2_115` no longer exists).
3. `Assignments > Settings > Files`: 39 files from `../rtl/`, nothing from
   `archive/`, plus `NeuralRV_DE2_115.sdc` under Timing Analyzer.
4. `Assignments > Settings > Compiler Settings > Verilog HDL Input`:
   macro `NEURALRV_USE_ALTPLL=1` must be listed (it comes from the .qsf).
5. `Assignments > Pin Planner`: compare the HEX0..HEX7 and SW0 (`sensor_in`)
   locations with Terasic's `DE2_115.qsf` (DE2-115 System CD) or the DE2-115
   User Manual. CLOCK_50 = Y2, KEY0 = M23, UART TXD = G9, RXD = G12 and
   LEDG0..3 = E21/E22/E25/E24 are the assignments that existed before.

## 3. Compile at 25 MHz (default)
`Processing > Start Compilation` (Ctrl+L). Expect 10-30 minutes.

Look for:
* **Analysis & Synthesis**: 0 errors. Read the warnings for "inferred latch",
  "truncated", "can't find file program.hex" (= step 1 not done) - none of
  these should appear.
* **Fitter > Resource Section**: total logic elements, registers, memory bits,
  M9Ks, 9-bit embedded multipliers. Expect fewer LEs than the old 84,620 (NPU
  multipliers are now 8x8 and only one array instance). Since 19 Dec 2026 the
  L1 cache tag/data arrays are written for block RAM: check
  *Analysis & Synthesis > RAM Summary* lists `tag_w0/1` and `data_w0/1` of every
  `u_icache`/`u_dcache` as M9K (Yosys predicts ~5.4k registers for the whole SoC
  instead of ~25k).
* **Fitter > Resource Section > PLL Usage**: one PLL, c0 = 25.000 MHz.
* **Timing Analyzer** (`Tools > Timing Analyzer`, then *Report All Summaries*):
  - `Slow 1200mV 85C Model > Setup Summary`: clock
    `u_pll|...|clk[0]` slack must be **>= 0**. TNS 0.
  - Hold slack >= 0 in all corners.
  - `Report Unconstrained Paths`: should be empty apart from the cut I/O.
  - `Report Clocks`: CLOCK_50 (20 ns) and the PLL clock (40 ns at 25 MHz).
  - If setup fails: `Report Top Failing Paths` (100 paths), note the
    From/To registers and compare with `docs/TIMING_REPORT.md` §3.

## 4. Try 50 MHz (and 12.5 MHz if 25 fails)
In `synth/NeuralRV_DE2_115.qsf` change
```
set_parameter -name CLK_HZ 25000000
```
to `50000000` (or `12500000`), recompile, and read the same Setup Summary.
Record the **worst slack** and the **Fmax** (`Fmax Summary`, slow 85C model)
for each run. The design runs at the frequency the PLL produces; Fmax tells you
the margin.

Rule: use the highest CLK_HZ whose slow-85C setup slack is positive for the
board, and tell the software side (`sw/hal/soc.h` `CLK_HZ`).

## 5. Program the board
1. Power the DE2-115, set the RUN/PROG slide switch to **RUN**.
2. `Tools > Programmer`, *Hardware Setup* = USB-Blaster, mode JTAG,
   add `output_files/NeuralRV_DE2_115.sof`, tick *Program/Configure*, *Start*.
3. Open a serial terminal on the RS-232 port: 115200 baud, 8N1, no flow control.
4. Press **KEY0** (reset).

Expected within a fraction of a second:
* LEDG[3:0] go 1 -> 2 -> 3 (too fast to see) and end at **all four on (0xF)**.
  `0xA` (LEDG1 + LEDG3) means a self-check failed.
* Terminal prints `NRV OK`.
* HEX displays show `00005678` (test T8 writes 0x12345678 to the low-digit register; the upper digits stay 0).

If nothing happens: check the PLL locked (add `pll_locked` to an LED as a quick
debug), that the .sof was built from the current RTL, and that `program.hex`
was found during synthesis.

## 5b. Run your own C program instead of the self-test (SDK)
```bash
make -C sdk APP=examples/hello_printf            # or blink, dht_anomaly, your own folder
make -C sdk APP=examples/hello_printf flash-jtag # copies the image + runs quartus_cdb/quartus_pgm
```
`flash-jtag` puts `<app>.imem.hex` where the .qsf expects it, updates the memory
initialisation in the compiled design (no full recompile) and programs the board.
Open a terminal at 115200 8N1 on the RS-232 port to see `printf` output.
Examples that keep large constants in DMEM (`vibration_ee`, `DINIT=0`) also need
DMEM initialised from `<app>.dmem.hex` (`DMEM_INIT_HEX` parameter of
`soc_top_pipeline`); start with the small examples.

## 5c. Optional: build with the NPU v2 (adaptive VMM) in slot 4
In `synth/NeuralRV_DE2_115.qsf` uncomment
`set_global_assignment -name VERILOG_MACRO "NRV_NPU_V2=1"` (the npu_v2 files are
already listed), recompile, then run `make -C sdk APP=examples/vmm_adaptive_demo
flash-jtag`. Record LEs / M9K / multipliers / Fmax for both builds in the Results
table - that is the legacy-vs-adaptive NPU comparison on real silicon.

## 6. Optional: in-system measurement
* SignalTap: tap `u_soc|u_cpu0|perf_cycle` and `u_soc|u_npu|e_state`, trigger
  on `e_state != 0`, to see the NPU command timing on silicon.
* The mailbox at DMEM `0x2000_3F00` holds the cycle counts (same layout as in
  `sim/tb_soc_top_pipeline.v`). Add a UART print of those words to the
  firmware to read them on the board.

## 7. Power (estimate, then measurement)
* Estimate: run the smoke test in Questa with VCD output (`$dumpvars` on
  `fpga_top_pipeline`), then `Processing > Power Analyzer Tool`, input the
  VCD, report *Core Dynamic Thermal Power Dissipation* and *Core Static*.
  Label it "PowerPlay estimate", not "measured".
* Measurement: the DE2-115 has no on-board current monitor for VCCINT. A real
  number needs a shunt in series with the 1.2 V core supply or a bench
  supply on the 12 V input (subtract the idle board with an empty design).
  Record idle (reset held) vs running (smoke test in a loop).

## Results (measured 19 Dec 2026 — Quartus Prime 24.1 Lite, `EP4CE115F29C7`)

> Note: After fixing M9K Block-RAM inference in `rtl/data_mem.v` (`NEURALRV_QUARTUS_BRAM`, 4 byte-lane banks) and `rtl/npu_local_ram.v` (unconditional read + hold mux), plus fixing `core_wbe` declaration order in `rtl/npu_v2/nrv_vmm_axil.v`, all three configurations fit under 18% of Cyclone IV LEs with 0 timing violations. Power numbers below are **Quartus PowerPlay vectorless estimates** (not board-measured).

| Run | Config | CLK_HZ | LEs (% of 114,480) | Registers | M9K (% of 432) | 9-bit mults (% of 532) | Worst setup slack (slow 85C) | Fmax (slow 85C / 0C) | Board test | Power (PowerPlay vectorless: Total / Core Dyn / Core Stat / I/O) |
|---|---|---:|---:|---:|---:|---:|---:|---|---|---|
| 1 | Legacy 4x4 NPU | 25 MHz | 15,186 (13%) | 7,563 | 115 (27%) | 24 (5%) | +12.722 ns (TNS 0) | 52.37 / 56.91 MHz | Pending board | 253.52 mW (83.61 / 103.27 / 66.64 mW) |
| 2 | Legacy 4x4 NPU | 50 MHz | 15,243 (13%) | 7,526 | 115 (27%) | 24 (5%) | +1.721 ns (TNS 0) | 54.71 / 58.97 MHz | Pending board | 327.58 mW (156.11 / 103.54 / 67.92 mW) |
| 3 | NPU v2 (`NRV_NPU_V2=1`) | 25 MHz | 20,032 (17%) | 8,965 | 121 (28%) | 40 (8%) | +11.974 ns (TNS 0) | 42.64 / 46.67 MHz | Pending board | 265.61 mW (95.29 / 103.64 / 66.69 mW) |
| 4 | Legacy 4x4 + `CACHE_SETS=256` (8 KB L1) | 25 MHz | 23,537 (21%) | 11,227 | 139 (32%) | 24 (5%) | +12.386 ns (TNS 0) | 47.11 / 51.06 MHz | Pending board | 276.11 mW (105.29 / 104.08 / 66.75 mW) |
