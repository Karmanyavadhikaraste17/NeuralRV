# Findings register

Phase 1 of the review of v0.5.0 (25 Dec 2026). Built from 16 domain reports and two Red Team reviews (`phase0/18-red-team.md`, `REDTEAM_FIXES.md`); duplicates merged.
Severity: **P0** wrong results, hang or security; **P1** wrong under realistic conditions, or a false public claim; **P2** limited; P3 cosmetic (not listed).
"Proof" names a test that failed before and passes now. Commits are listed with branch and subject in [`COMMITS.md`](COMMITS.md).

## Fixed

| ID | Sev | Finding | Fix and proof |
|---|---|---|---|
| CPU-1 | P0 | The instruction behind MRET ran after every trap return and destroyed `t0` | `a090c93`; `sdk/tests/irq_stress`, `sim/cpu_random` |
| CPU-2 | P0 | Load, store or `npu.start` in front of DIV/REM repeated on the bus (UART 5x, NPU START 9x) | `c024830`; `soc_directed` access_div |
| SOC-1 | P0 | CPU hangs for ever when it meets the start of a DMA row at timer, UART or PMU. A 1 ms tick with `nrv_matvec` on 256-byte rows hung within 20 ms; `nrv_dma_copy2d` without any interrupt | `2408f18`; access_during_dma, irq_stress |
| CPU-3 | P1 | `npu.wait` blocks interrupts, hangs without a DMA **or after a libnrv transfer**, falls through on the second transfer | `039790b`, then `390a0b0`; npu_wait, nrv_guards |
| SOC-2 | P1 | DMA LENGTH different from CONFIG, bursts to peripherals, or soft reset block the bus; bus errors invisible to DMA users | `d09d33f`; dma_config (12 cases) |
| LIB-1 | P1 | libnrv returns 0 with wrong results when the DMA is busy | `ef48286`; `sdk/tests/nrv_guards` |
| LIB-2 | P1 | ... after the program wrote the weight memory | `ef48286`; nrv_guards |
| LIB-3 | P1 | ... when the buffer of `nrv_fmat_init` is used again (found by the Red Team only) | `ef48286`; nrv_guards, test_easy |
| CC-1 | P1 | `nrvcc`: a repeat loop multiplies the results, depending on size. The first fix produced C that did not compile for `y[i] = 0; y[i] += ...`; float accumulators differed | `0bb8337`, `ef6a441`; loops.c repeat, overlapped, repeat_element, scaled_element, float_sum |
| CC-2 | P1 | `nrvc`: padded AveragePool wrong in C **and** golden model; BatchNorm/constant behind an activation folded in front; six other forms accepted silently, among them ArgMax above 128 values | `b7767cc`, `8c16d03`; test_ops with an SNR limit and 7 refusals |
| FW-1 | P1 | Timer callback that restarts its timer nests without end; UART handler never clears NPU/DMA sources | `2e37835`, `4be8e7d`; nrv_guards |
| FW-6 | P1 | On the chip with the NPU v2 the built-in FPGA image and `hw_selftest` used the registers of the legacy array: **a healthy board would have shown `NRV FAIL`** in the first test of run 8. The legacy network backend returned wrong results there without an error. Found by running the board plan on the RTL | subjects "NPU driver, legacy backend and self-tests" and "the built-in image tests the array"; `tb_soc_top_npu_v2`, three programs on both chips in `run_all.sh` |
| CI-1 | P1 | CI never ran the only MRET regression test; skipped suites counted as success; 8 of 9 changes to generated files went unnoticed | `77c594d`; `--strict`, `check_generated.py` |
| EN-1 | P1 | Energy kit counted FPGA configuration as an event, LED favoured the array | `980c508`; host test with a floating pin and real averaging |
| DOC-1 | P1 | README: energy ratios against the dearer chip only, hardware decision in compiled networks, libnrv against a slow loop, equal ports in P3 | `docs/honest-claims`; the LaTeX drafts are listed in `papers/CLAIMS_TO_FIX.md`, **not yet changed** |
| CPU-4 | P2 | Interrupt on MRET lost (needs MIE = 1 there); EBREAK cause 11; `minstret` wrong around MUL/DIV/MRET | `94cf502`, `7e1d75c`, `c024830`, `039790b` |
| SOC-3 | P2 | Stores to the five placeholder slaves hang | `f1bd506`; stub_store |
| FW-2 | P2 | CMake build: 4 of 12 examples did not link | `77c594d`; built by hand, not in a suite |

## Open

| ID | Sev | Finding | Evidence | Minimal fix, effort | Endangers |
|---|---|---|---|---|---|
| HW-1 | **P1** | **No Quartus run contains today's RTL.** CPU, arbiter, interconnect and DMA changed; 50 MHz had only 1.7 to 2.5 ns margin; `npu.wait` adds a path from the DMA to fetch | 09 | Runs 8 to 10 (list in `PROGRAMME.md`), 0.5 day on the PC | FPGA table, all board work |
| HW-2 | **P1** | Nothing has been measured on a board or on silicon | all reports | Board plan in `PROGRAMME.md` | P1, P2, P3 |
| EN-2 | **P1** | No INT8-only chip of the v2.1 generation: every cascade ratio lacks its proper reference. With the v2.0 reference CWRU costs 1.08x, KWS 0.91x / 1.00x | 17, 18, recomputed | Harden `NRV_BASELINE=1`, route both; 2 to 4 days with LibreLane | P1, P2 core claims |
| ML-1 | **P1**, answered in part | KWS cascade against the best static mixed-precision model: run on 26 Dec 2026. `dscnn64`: 0.72x against 1.00x (static) and 0.80x (INT8-only chip), -0.12 points [-0.40, +0.15]. `dscnn32`: never reaches INT8 on validation | 13, 18, `static_vs_cascade.md` | One seed, no QAT, energy from the v2.0 chips | P2 core claim |
| ML-5 | **P1** | A small network first (`dscnn32`) and the big one when unsure (`dscnn64`) was never compared. On the INT8-only chip it needs 11.05 uJ + 35.97 uJ x escalation; the bit-plane cascade needs 32.35 uJ. It is cheaper up to 59 % escalation, for 1.32x the weights | computed from `static_vs_cascade.json` | Run `kws_big_little.py`, about 5 to 10 min | P2 energy claim |
| ML-2 | **P1** | On hard CWRU two separate models (0.63x) beat plane reuse (0.87x); reuse never reaches INT8 on `base` | MULTISEED_SUMMARY | Claim weight memory or robustness instead | P2 |
| ML-3 | P1 | CWRU train and test windows come from the same 40 recordings (split in time, no overlap) | 13, `cwru.py:38` | Split by load or recording, 3 seeds, 1 day | P1, P2 accuracy |
| ML-4 | P1 | The always-on demo samples at 1 kHz by default; its model was trained at 12 kHz. MFCC does not run on the chip | 13 | State it, or resample; 1 day | P2 demo |
| P3-1 | **P1** | The two ports differ in size: 4 multipliers and 1 KB against 16 and 4 KB | 04, 14 | Equal builds or a new claim; 2 to 3 days | P3 core claim |
| P3-2 | P1 | Single-layer tables of P3 are single runs; whole models moved by up to 20 % with code placement (done for those: 2.0 ± 0.1x) | 14, `litex/RESULTS_v2.md` | The same study for `run_coupling.py`, 1 day of simulation | P3 tables |
| NPU-1 | P1 | Weights are reloaded for every chunk: at most 2.29 MAC/cycle for N=4, one compute cycle in seven. Microjoule figures assume 16 | 04, 14 | Keep the tile over several input chunks (**design note needed**); restate energy | Performance and energy claims |
| NPU-2 | P1 | Zero-skip does nothing in compiled networks: XZP is set to 0, hidden layers have zero point -128 | 04 | Program XZP and correct the bias; 1 day | P1 |
| LIB-4 | P1 | The planner compares with slow C, so single-use weights go to the array although unrolled C wins (0.8x) | 14, repeated today | Unrolled fallback loops, new cost table; 1 to 2 days | libnrv claims |
| DV-1 | P1 | No coverage measurement, no riscv-arch-test, no toggle or line figures | 07 | Verilator coverage on the suites, ACT for RV32IM; 2 days | Credibility |
| DV-2 | P1 | Caches, arbiter and interconnect have no unit bench; no AXI rule is asserted | 03, 07, 08 | Bind a checked AXI monitor, random traffic; 2 to 3 days | |
| ASIC-1 | P1 | Tiny Tapeout package: author "FILL IN", generic top name, no GDS, no precheck, no gate-level test for v2.1b | 09 | Run the GitHub Action; owner supplies names; 1 day | Tapeout |
| FW-3 | P1 | libnrv and the drivers are not reentrant, DMA and array have no lock: a DMA copy in an ISR can still spoil a transfer that is being set up | 10, 11, 18 | Lock hooks in the HAL; needed before an RTOS | RTOS |
| FW-4 | P1 | 4 KB stack without overflow detection | 10 | Pattern check plus link-time figure; 0.5 day | |
| CPU-5 | P2 | Misaligned access, unknown CSR, bad `funct7`, bus error: no trap, silent wrong data | 02, 15 | Traps with cause 2, 4, 5, 6, 7 (**design note**: changes contract) | Compliance |
| MEM-1 | P2 | No coherence, no cache invalidate: a DMA destination that was read before stays stale | 03 | `fence` or a flush register (**design note**) | RTOS, DMA users |
| MEM-2 | P2 | Fixed priority: one load took 513 cycles behind a DMA row | 03 | Bounded bursts or round robin | Interrupt latency |
| SOC-4 | P2 | Two masters on one peripheral in one cycle read the wrong register; USB registers are cached; SDRAM read path untested | 03, 05, 06 | Only with hart 1 or SDRAM in use | |
| SOC-5 | P2 | The I2C/marker pins share an I/O bank with 7-segment pins; the fit is unknown | 05 | One fitter run **before** buying time on energy | Energy work |
| NPU-3 | P2 | Registers can be changed during a job without an error flag | 04 | Lock or error bit | |
| LIB-5 | P2 | If the array fails inside a `+=` nest, the C loop adds everything again | 12 | Report instead of repeating | |
| DV-3 | P2 | `tb_requant` passes without its vector file; `sensors_selftest` computes a 1 % check and drops it | 07, 16 | One line each | |
| SOC-6 | P2 | DMA LENGTH 0 or 256 moves 256 words, 300 moves 44, without an error (documented range 1 to 255) | 18 | Error flag | |
| FW-5 | P2 | Quartus payload `sw/main.c` says it uses the NPU but links only CPU kernels; `sw/hal` has stale constants | 10 | Link the backend, delete dead files | |
| SEC-1 | P2 | Dataset downloads without checksum, tar files extracted without a filter, unpinned packages, pickles loaded by the tools | 15 | Hashes, `filter="data"`, a lock file | |
| LEG-1 | P2 | `NOTICE` omits LiteX linker scripts and derived dataset samples. One history document names another author | 15 | Owner decides on the name; text fix | Release |
