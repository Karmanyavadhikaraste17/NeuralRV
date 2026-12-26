# NeuralRV programme

One page to steer the project. Last update: 25 Dec 2026. Findings: [`docs/audit/FINDINGS.md`](docs/audit/FINDINGS.md), scores:
[`docs/audit/SCORECARD.md`](docs/audit/SCORECARD.md), phase gate: [`docs/audit/PHASE0_GATE.md`](docs/audit/PHASE0_GATE.md).

## Sub-projects

| # | Sub-project | Folder | State | Next step | Needs |
|---|---|---|---|---|---|
| A | CPU and SoC | `rtl/` | P0 faults fixed, simulation only | Quartus runs 8 and 9, then board | PC, DE2-115 |
| B | NPU | `rtl/npu_v2/` | Works; 1 compute cycle in 7 | Design note: keep weights loaded (NPU-1), zero point (NPU-2) | - |
| C | C library and loop translator | `sw/nrv/` | Works; loses to unrolled C on single-use weights | Faster fallback and cost table (LIB-4) | - |
| D | FPGA bring-up | `synth/`, `docs/BOARD_STEPS_QUARTUS.md` | Not started | `hw_selftest`, `nrv_hello`, `nrv_cookbook` | board |
| E | Energy with the INA226 | `tools/energy/`, `sdk/examples/energy_bench` | Kit ready, tested on a mock board | Pin fit, then C against array | board, INA226, a 3.3 V ESP32 |
| F | Paper P1: precision and gating on a tiny array | `papers/P1*` | Draft; claims to correct | EN-2, board energy | LibreLane |
| G | Paper P2: confidence cascade | `papers/P2*` | **At risk** | ML-1 passed for one of two networks; ML-5 (`kws_big_little.py`) decides the energy claim | PC with the KWS data |
| H | Paper P3: two couplings | `papers/P3*` | Ports not equal in size; whole models averaged (2.0x) | P3-1, P3-2 | LiteX (Linux) |
| I | Tiny Tapeout slice | `asic/tt_submission/` | Not submittable | GitHub Action, names | GitHub |
| J | RTOS | none | Does not exist; now possible | FreeRTOS on hart 0, after D | - |

## Branches (stacked: merge in this order)

| # | Branch | Purpose | Ready to merge? |
|---|---|---|---|
| 1 | `fix/cpu-pipeline` | MRET, repeated accesses, interrupts, `npu.wait`, EBREAK, `minstret`; random CPU test | Only together with 7 |
| 2 | `fix/soc-bus-hangs` | Arbiter, placeholder slaves, DMA settings; directed bus tests | READY in simulation |
| 3 | `fix/sw-libnrv-ci` | libnrv, nrvcc, interrupt drivers, guard tests, CI | Only together with 7 |
| 4 | `fix/sdk-nrvc-silent-miscompiles` | ONNX compiler | READY |
| 5 | `feat/energy-ina226-meter-v2` | INA226 meter and benchmark | READY as a kit; no board data |
| 6 | `docs/honest-claims` | Claims corrected | READY |
| 7 | `fix/redteam-round2` | Corrections after the second Red Team review | READY in simulation |
| 8 | `perf/litex-policy-linkorder` | INT4 coupling rule, results over 6 link orders | READY |
| 9 | `audit/full-review` | Reports, this file | READY |
| 10 | `release/v0.6.0-rc` | All of the above, plus the script for the P2 decision (ML-1) | After green CI and Quartus runs 8 and 9 |

**Condition for a release: CI green on GitHub, and Quartus runs 8 and 9 meet timing.** Only the owner merges into `main`.

## Board week

0. **Never use a bitstream of runs 1 to 7.**
1. Quartus **run 8**: NPU v2.1, 25 MHz, `CACHE_SETS` 16. **Run 9**: legacy NPU, 25 MHz. Keep the `.rpt` summaries in
   `docs/reports/quartus/`, with the commit. Later: **run 10**, NPU v2.1 with `CACHE_SETS=256`; **run 11**, legacy NPU at 50 MHz.
2. With run 8: the built-in image -> `NRV OK`, `hw_selftest` -> `HW SELFTEST PASSED`. Then `tests/irq_stress` -> `IRQ STRESS PASSED`, `tests/nrv_guards` (PART 1, 2).
3. `nrv_hello` -> `y[0] = -6111, y[31] = -252`; `nrv_cookbook` PART 1 to 5; `nrv_pragma` with NRVCC 0 and 1 (equal checksums).
4. **Run 12** with the `NRV_BOARD_I2C` lines: does the marker pin fit (SOC-5)? Then `energy_bench`, jobs 1 to 3, C and array.
5. Save each UART log in `docs/reports/board/`.

## Decision log

| Date | Decision | Alternatives | Reason |
|---|---|---|---|
| 25 Dec | `npu.wait` repeats itself and can be interrupted | Ban it under an RTOS | Small change, removes a hang for every user |
| 25 Dec | DMA burst length = LENGTH, CONFIG[7:0] ignored | Error on mismatch | Compatible with every existing program |
| 25 Dec | Bursts to register slaves get DECERR | Burst support in each slave | One place, reported to software |
| 25 Dec | nrvc refuses what it cannot compile correctly | Warn and continue | A wrong network is worse than none |

Open decisions for the owner are in the phase gate report.

## Risks

| Risk | Effect | Counter-measure |
|---|---|---|
| Today's RTL misses timing | FPGA table and board plan change | Runs 8 and 9 first at 25 MHz, where older RTL had about 12 ns of slack |
| Two networks beat the cascade on KWS (ML-5), as on CWRU (ML-2) | P2 loses its energy claim | Run it before any more work on P2; fall back to weight memory or robustness |
| AICAS deadline 13 Apr 2027 for P1 | No board energy by then | Board in January; otherwise submit with post-route numbers only, named as such |
| One student, ten sub-projects | Nothing finishes | Order: A/D, G decision, F, then the rest |
