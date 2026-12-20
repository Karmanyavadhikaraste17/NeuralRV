# Measured Quartus results (student's PC)

Quartus Prime 24.1 Lite, Cyclone IV E EP4CE115F29C7 (Terasic DE2-115), top `fpga_top_pipeline`.
Compiled by the student on 19 Dec 2026 with the M9K fixes for `data_mem.v` (4 byte-lane banks under
`NEURALRV_QUARTUS_BRAM`) and `npu_local_ram.v` (unconditional synchronous read). All four runs finished
with 0 errors, and total negative slack (TNS) was 0.000 at every corner.

Power is the Quartus PowerPlay **vectorless estimate**. It is not a measurement. For papers, use activity-driven
(VCD/SAIF) PowerPlay or board measurement instead; see `docs/ENERGY_METHOD.md`.

| Run | Config | Clock | LEs (of 114,480) | Regs | M9K (of 432) | Memory bits | 9-bit mults | Setup slack, slow 85C | Hold | Fmax slow 85C / 0C | PowerPlay total (core dyn / static / I/O) |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---|---|
| 1 | Legacy 4x4 NPU, CACHE_SETS=16 | 25 MHz | 15,186 (13%) | 7,563 | 115 (27%) | 830,464 | 24 | +12.722 ns | +0.302 ns | 52.37 / 56.91 MHz | 253.52 mW (83.61 / 103.27 / 66.64) |
| 2 | Legacy 4x4 NPU, CACHE_SETS=16 | 50 MHz | 15,243 (13%) | 7,526 | 115 (27%) | 830,464 | 24 | +1.721 ns | +0.345 ns | 54.71 / 58.97 MHz | 327.58 mW (156.11 / 103.54 / 67.92) |
| 3 | NPU v2.0 (`NRV_NPU_V2`), CACHE_SETS=16 | 25 MHz | 20,032 (17%) | 8,965 | 121 (28%) | 830,464 | 40 | +11.974 ns | +0.355 ns | 42.64 / 46.67 MHz | 265.61 mW (95.29 / 103.64 / 66.69) |
| 4 | Legacy 4x4 NPU, **CACHE_SETS=256** (8 KB I$ + 8 KB D$ per core) | 25 MHz | 23,537 (21%) | 11,227 | 139 (32%) | 1,114,112 | 24 | +12.386 ns | +0.345 ns | 47.11 / 51.06 MHz | 276.11 mW (105.29 / 104.08 / 66.75) |

For comparison, the original V1 used 84,620 LEs (74%) with reduced memories and failed 50 MHz by -19.5 ns.

## Notes
- **50 MHz:** officially supported for the legacy build. **NPU v2 builds:** run them at 25 MHz until v2.1 (with `PIPE_RECOMB=1`, which shortens the bit-split recombination path) is recompiled.
- **CACHE_SETS=256:** in simulation it makes the CWRU bearing CNN about 25% faster (TESTING.md), for +24 M9K and about +8k LEs. Fmax drops to 47 MHz, so pair it with 25 MHz.
- **What these runs don't include:** they predate the wave-3 RTL (WFI, PMU at 0x8000_5000, `nrv_clk_gate`, NPU v2.1). Recompile with the current `.qsf`, which lists `axi4_pmu_slave.v` and `nrv_clk_gate.v`, and add the results here as runs 5+.
