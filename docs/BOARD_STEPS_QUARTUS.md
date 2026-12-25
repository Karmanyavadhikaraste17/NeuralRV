# DE2-115 bring-up with Quartus Prime 24.1 Lite (do this on your own PC)

> **Never load a bitstream of runs 1 to 7.** Their RTL has three serious CPU and bus faults (`docs/audit/FINDINGS.md`). Compile the current
> RTL first: run 8 (step 5c, NPU v2.1, 25 MHz) and run 9 (default file, 25 MHz). Order of the board tests: `PROGRAMME.md`, "Board week".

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
This produces `build/fw/program.hex` (one 32-bit word per line) **and**
`program.hex.lane0..3` (one byte per line): the DMEM is built from four 8-bit
block-RAM lanes on the FPGA (`NEURALRV_QUARTUS_BRAM` macro in the .qsf) and each
lane is initialised from its own file. `make ... flash-jtag` writes them too. The `.qsf`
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
3. `Assignments > Settings > Files`: 50 files from `../rtl/` (9 of them in `npu_v2/`), nothing from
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

## 4. 50 MHz (met by older RTL with the legacy NPU; to be confirmed as run 11)
In `synth/NeuralRV_DE2_115.qsf` change
```
set_parameter -name CLK_HZ 25000000
```
to `50000000` (or `12500000`), recompile, and read the same Setup Summary.
Record the **worst slack** and the **Fmax** (`Fmax Summary`, slow 85C model)
for each run. The design runs at the frequency the PLL produces; Fmax tells you
the margin.

Rule: use the highest CLK_HZ whose slow-85C setup slack is positive for the
board, and tell the software side (`make CLK_HZ=...`, `sw/hal/soc.h` `CLK_HZ`).
Measured (Results table): legacy NPU 25 MHz +12.7 ns, 50 MHz +1.7 to +2.5 ns (older RTL);
NPU v2.0 25 MHz +12.0 ns (Fmax 42.6 MHz, keep 25 MHz).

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

## 7. Power (estimate, then measurement) - see `docs/ENERGY_METHOD.md`
* Estimate: run the smoke test in Questa with VCD output (`$dumpvars` on
  `fpga_top_pipeline`), then `Processing > Power Analyzer Tool`, input the
  VCD, report *Core Dynamic Thermal Power Dissipation* and *Core Static*.
  Label it "PowerPlay estimate", not "measured".
* Measurement: the DE2-115 has no on-board current monitor for VCCINT. A real
  number needs a shunt in series with the 1.2 V core supply or a bench
  supply on the 12 V input (subtract the idle board with an empty design).
  Record idle (reset held) vs running (smoke test in a loop).

## Results (see also `docs/QUARTUS_RESULTS.md`)

**MEASURED with Quartus Prime 24.1 Lite on the student's PC, EP4CE115F29C7, 19 Dec 2026**
(fitter + Timing Analyzer multicorner; power = **PowerPlay vectorless estimate**, not a board
measurement). The first compile of the current RTL did **not fit**: `rtl/data_mem.v` (262 kbit)
and `rtl/npu_local_ram.v` (16 kbit) were not inferred as M9K block RAM, giving 286,003
flip-flops / 527,079 LEs. Fixed (19 Dec 2026, `docs/RTL_FIXES.md` F6/F7): DMEM as four 8-bit
RAM lanes under `` `define NEURALRV_QUARTUS_BRAM `` (set in the .qsf), and an unconditional
synchronous read with an external hold register in `npu_local_ram.v`. Runs 1–4 below are from
the pre-wave-3 RTL (runs 5–7 with wave-3 PMU/WFI/NPU v2.1 follow below and in `docs/QUARTUS_RESULTS.md`).

| Run | Config | Clock | LEs | Regs | M9K | Mem bits | 9-bit mults | Setup slack (slow 85C) | Hold slack | Fmax slow 85C / 0C | PowerPlay total (dyn / static / I/O) |
|---|---|---|---:|---:|---:|---:|---:|---:|---:|---|---|
| 1 | Legacy NPU, CACHE_SETS=16 | 25 MHz | 15,186 (13 %) | 7,563 | 115 (27 %) | 830,464 | 24 | +12.722 ns | +0.302 ns | 52.37 / 56.91 MHz | 253.52 mW (83.61 / 103.27 / 66.64) |
| 2 | Legacy NPU, CACHE_SETS=16 | 50 MHz | 15,243 (13 %) | 7,526 | 115 (27 %) | 830,464 | 24 | +1.721 ns | +0.345 ns | 54.71 / 58.97 MHz | 327.58 mW (156.11 / 103.54 / 67.92) |
| 3 | NPU v2.0 (`NRV_NPU_V2`), CACHE_SETS=16 | 25 MHz | 20,032 (17 %) | 8,965 | 121 (28 %) | 830,464 | 40 | +11.974 ns | +0.355 ns | 42.64 / 46.67 MHz | 265.61 mW (95.29 / 103.64 / 66.69) |
| 4 | Legacy NPU, `CACHE_SETS=256` (8 KB L1) | 25 MHz | 23,537 (21 %) | 11,227 | 139 (32 %) | 1,114,112 | 24 | +12.386 ns | +0.345 ns | 47.11 / 51.06 MHz | 276.11 mW (105.29 / 104.08 / 66.75) |
| 5 | **Wave-3** Legacy NPU + PMU/WFI | 25 MHz | 16,041 (14 %) | 8,151 | 115 (27 %) | 830,464 | 24 | +12.583 ns | +0.356 ns | 50.85 / 55.29 MHz | 254.35 mW (84.30 / 103.32 / 66.73) |
| 6 | **Wave-3** Legacy NPU + PMU/WFI | 50 MHz | 16,089 (14 %) | 8,145 | 115 (27 %) | 830,464 | 24 | +2.455 ns | +0.348 ns | 57.00 / 61.63 MHz | 328.67 mW (157.29 / 103.60 / 67.77) |
| 7 | **Wave-3 NPU v2.1** (`NRV_NPU_V2`) | 25 MHz | 23,402 (20 %) | 11,185 | 122 (28 %) | 830,976 | 40 | +11.972 ns | +0.359 ns | 42.01 / 45.46 MHz | 273.26 mW (102.69 / 103.92 / 66.65) |

Reading: **50 MHz is an officially supported clock for the legacy-NPU build** (positive
setup slack +1.721 ns at the slow 85C corner, Fmax 54.71 MHz): set `CLK_HZ 50000000` in the
.qsf and build software with `make CLK_HZ=50000000`. The margin is small (Fmax only 9 %
above 50 MHz), so re-check slack after RTL changes. The **NPU v2 build stays at 25 MHz**
(Fmax 42.64 MHz) until the v2.1 `PIPE_RECOMB` pipeline stage is verified in Quartus.
Board run (LEDs / `NRV OK`) and a measured power number are still to be recorded:

| Run | Board test (LEDG = 0xF, `NRV OK`) | Measured board power (INA226 / bench supply) |
|---|---|---|
| 1 | | |
| 2 | | |
| 3 | | |
| 4 | | |
