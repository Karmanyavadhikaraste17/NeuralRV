# Measured Quartus results (student's PC)

> **Runs 1 to 7 contain RTL with serious CPU and bus faults, fixed on 25 Dec 2026 (`RTL_FIXES.md` section G).** Use them as area and timing
> references only, never on a board. "50 MHz supported" must be confirmed again: the margin was 1.7 to 2.5 ns.

Quartus Prime 24.1 Lite, Cyclone IV E EP4CE115F29C7 (Terasic DE2-115), top `fpga_top_pipeline`.
Runs 1 to 7 were compiled on the student's PC (19–20 Dec 2026) with the M9K fixes for `data_mem.v` (4 byte-lane banks under
`NEURALRV_QUARTUS_BRAM`) and `npu_local_ram.v` (unconditional synchronous read). Runs 1 to 7 finished
with 0 errors, and total negative slack (TNS) was 0.000 at every corner, as did runs 8 and 9.

Power is the Quartus PowerPlay **vectorless estimate**. It is not a measurement. For papers, use activity-driven
(VCD/SAIF) PowerPlay or board measurement instead; see `docs/ENERGY_METHOD.md`.

| Run | Config | Clock | LEs (of 114,480) | Regs | M9K (of 432) | Memory bits | 9-bit mults | Setup slack, slow 85C | Hold | Fmax slow 85C / 0C | PowerPlay total (core dyn / static / I/O) |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---|---|
| 1 | Legacy 4x4 NPU, CACHE_SETS=16 | 25 MHz | 15,186 (13%) | 7,563 | 115 (27%) | 830,464 | 24 | +12.722 ns | +0.302 ns | 52.37 / 56.91 MHz | 253.52 mW (83.61 / 103.27 / 66.64) |
| 2 | Legacy 4x4 NPU, CACHE_SETS=16 | 50 MHz | 15,243 (13%) | 7,526 | 115 (27%) | 830,464 | 24 | +1.721 ns | +0.345 ns | 54.71 / 58.97 MHz | 327.58 mW (156.11 / 103.54 / 67.92) |
| 3 | NPU v2.0 (`NRV_NPU_V2`), CACHE_SETS=16 | 25 MHz | 20,032 (17%) | 8,965 | 121 (28%) | 830,464 | 40 | +11.974 ns | +0.355 ns | 42.64 / 46.67 MHz | 265.61 mW (95.29 / 103.64 / 66.69) |
| 4 | Legacy 4x4 NPU, **CACHE_SETS=256** (8 KB I$ + 8 KB D$ per core) | 25 MHz | 23,537 (21%) | 11,227 | 139 (32%) | 1,114,112 | 24 | +12.386 ns | +0.345 ns | 47.11 / 51.06 MHz | 276.11 mW (105.29 / 104.08 / 66.75) |
| 5 | **Wave-3** Legacy 4x4 + PMU/WFI, CACHE_SETS=16 | 25 MHz | 16,041 (14%) | 8,151 | 115 (27%) | 830,464 | 24 | +12.583 ns | +0.356 ns | 50.85 / 55.29 MHz | 254.35 mW (84.30 / 103.32 / 66.73) |
| 6 | **Wave-3** Legacy 4x4 + PMU/WFI, CACHE_SETS=16 | 50 MHz | 16,089 (14%) | 8,145 | 115 (27%) | 830,464 | 24 | +2.455 ns | +0.348 ns | 57.00 / 61.63 MHz | 328.67 mW (157.29 / 103.60 / 67.77) |
| 7 | **Wave-3 NPU v2.1** (`NRV_NPU_V2`, `PIPE_RECOMB=1`), CACHE_SETS=16 | 25 MHz | 23,402 (20%) | 11,185 | 122 (28%) | 830,976 | 40 | +11.972 ns | +0.359 ns | 42.01 / 45.46 MHz | 273.26 mW (102.69 / 103.92 / 66.65) |
| 8 | **v0.6.0-rc** NPU v2.1 (`NRV_NPU_V2`), CACHE_SETS=16, 26 Dec 2026 | 25 MHz | 23,441 (20%) | 11,218 | 122 (28%) | 830,976 | 40 | +12.263 ns | +0.355 ns | 43.92 / 48.01 MHz | 275.97 mW (105.33 / 103.94 / 66.69) |
| 9 | **v0.6.0-rc** Legacy 4x4 NPU, CACHE_SETS=16, 26 Dec 2026 | 25 MHz | 16,194 (14%) | 8,421 | 115 (27%) | 830,464 | 24 | +12.168 ns | +0.382 ns | 46.60 / 50.59 MHz | 257.30 mW (87.28 / 103.34 / 66.68) |

For comparison, the original V1 used 84,620 LEs (74%) with reduced memories and failed 50 MHz by -19.5 ns.

## Notes
- **Runs 8 and 9 contain the CPU and bus fixes. Use only these two on a board.**
- **50 MHz with the fixed RTL is not confirmed.** The legacy build lost 4.25 MHz against Run 5 (50.85 to 46.60 MHz, both constrained to
  25 MHz). A 50 MHz constraint makes the fitter work harder: it gave +2.3 MHz (Run 1 to 2) and +6.2 MHz (Run 5 to 6). That puts Run 11
  between about 49 and 53 MHz, so it can pass or fail. Until it is run, 25 MHz is the supported clock.
- **50 MHz, older RTL only:** met by the legacy build (Wave-3 Run 6 achieves 57.00 MHz Slow-85C Fmax, +2.455 ns setup slack). **NPU v2 / v2.1 builds:** run at 25 MHz (Slow-85C Fmax 42.01 MHz in Run 7; the +3.4k LEs and +2.2k regs vs v2.0 come from v2.1's bit-plane accumulator RAM & `MAXOUT=16` per-channel tables).
- **CACHE_SETS=256:** in simulation it makes the CWRU bearing CNN about 25% faster (TESTING.md), for +24 M9K and about +8k LEs. Fmax drops to 47 MHz, so pair it with 25 MHz.
- **Wave-3 PMU/WFI overhead:** comparing Run 1 vs Run 5, WFI + PMU (`0x8000_5000`) + `nrv_clk_gate` add only +855 LEs (+588 regs) with zero extra M9Ks.
