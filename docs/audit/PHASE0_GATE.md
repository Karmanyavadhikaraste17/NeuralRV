# Phase 0 gate, and what followed

25 Dec 2026. Reviewed: v0.5.0 plus the MRET fix. 16 specialists mapped the project read-only, then the Red Team attacked their reports.

## Architecture map
Own SoC, one clock domain (`clk_sys`), reset synchronised with 3 flip-flops. Two RV32IM_Zicsr harts (hart 1 parked), each with 512 B + 512 B L1 caches, no
coherence. Two fixed-priority arbiters, one 1-to-15 interconnect, 32 KB IMEM per hart, 32 KB shared DMEM, one DMA, one NPU slot (legacy 4x4 or v2.1),
timer, UART, GPIO, 7-segment, PMU. Machine mode only. Software: `crt0` -> drivers -> `libnrv` / `nrv_nn` -> applications; `nrvc` (ONNX) and `nrvcc` (C loops)
generate C. No RTOS. Second platform: LiteX/VexRiscv. ASIC: one NPU slice for Tiny Tapeout. Details: `phase0/02` to `phase0/16`.

## Build and test state (run by the chief architect, Linux container)

| Suite | v0.5.0 + MRET fix (`phase0/baseline_run.log`) | 0.6.0 candidate (`final_run.log`) | In CI |
|---|---|---|---|
@@TABLE@@

Not run by anyone in this review: Quartus, LibreLane, a board, GitHub Actions, Windows, training.

**All suites were green while the CPU could hang and repeat writes.** That is the most important result of Phase 0.

## Claims
138 grouped claims (`phase0/17-claims-papers.md`): 42 supported by raw data or code, 70 weakly supported, 5 unsupported, 21 contradicted.

## Found
Register: `FINDINGS.md`. P0: **3**, all fixed. P1: 11 fixed, 17 open. P2: 3 fixed, 11 open.

* CPU-1: the instruction behind MRET was executed.
* CPU-2: an access in front of a division was repeated on the bus.
* SOC-1: the CPU could hang for ever during a DMA.

## Fixed with proof
See the first table of `FINDINGS.md`. New permanent tests: `sim/cpu_random`, `sim/soc_directed` (28 cases), `sdk/tests/irq_stress`, `sdk/tests/nrv_guards`,
`scripts/check_generated.py`, SNR limits and refusal tests in the compiler.

## Red Team
Report `phase0/18-red-team.md`, unedited. It confirmed both faults that were still open then, found LIB-3, which nobody else saw, and overturned two readings of the
specialists. It has **not** yet reviewed the fixes made after it; that is Phase 6.

## Decisions needed from the owner

| # | Decision | Options | Recommendation |
|---|---|---|---|
| 1 | Direction of paper P2 | (a) run the static-against-cascade experiment first, (b) keep writing | **(a)**, about 1.5 h on the PC. It can end the current claim |
| 2 | FPGA or tapeout first | (a) board in January, tapeout package in March, (b) both at once | **(a)**; the RTL changed, and P1 to P3 all lack board data |
| 3 | Paper P3 | (a) build both ports at equal size, (b) present two design points without a winner | **(a)** if there are 2 to 3 days, else (b) |
| 4 | RTOS | (a) FreeRTOS on hart 0 after the board works, (b) none | **(a)**, not before the board |
| 5 | Author name | `NOTICE` says Manav Sharma, a document in `docs/history` says Manav Patel | Confirm, then correct |

## Next
Phase 4 (coverage, compliance suite, asserted AXI rules) and the design notes for NPU-1 and CPU-5. Phase 5 (`PROSPECTUS.md`) after decisions 1 to 4.
