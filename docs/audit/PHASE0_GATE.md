# Phase 0 gate, and what followed

25 Dec 2026. Reviewed: v0.5.0 plus the MRET fix. 16 specialists mapped the project read-only, then the Red Team attacked their reports.

## Architecture map
Own SoC, one clock domain (`clk_sys`), reset synchronised with 3 flip-flops. Two RV32IM_Zicsr harts (hart 1 parked), each with 512 B + 512 B L1 caches, no
coherence. Two fixed-priority arbiters, one 1-to-15 interconnect, 32 KB IMEM per hart, 32 KB shared DMEM, one DMA, one NPU slot (legacy 4x4 or v2.1),
timer, UART, GPIO, 7-segment, PMU. Machine mode only. Software: `crt0` -> drivers -> `libnrv` / `nrv_nn` -> applications; `nrvc` (ONNX) and `nrvcc` (C loops)
generate C. No RTOS. Second platform: LiteX/VexRiscv. ASIC: one NPU slice for Tiny Tapeout. Details: `phase0/02` to `phase0/16`.

## Build and test state (run by the chief architect, Linux container)

| Suite | v0.5.0 + MRET fix (`phase0/baseline_run.log`) | 0.6.0 candidate (`final_run.log`, commit d4784c8) | In CI |
|---|---|---|---|
| rtl | PASS, 17 passed, 0 failed, 0 skipped, 44 s | PASS, 18 passed, 0 failed, 0 skipped, 68 s | yes |
| cpu | did not exist | PASS, 600 programs, 308707 instructions, 18271 interrupts; 28 of 28 directed cases, 34 s | yes (new) |
| sdk | PASS, 29 passed, 0 failed (C examples on the RTL), 401 s | PASS, 34 passed, 0 failed (C examples on the RTL), 354 s | most programs, now with the guard tests |
| npu_v2 | PASS, 38 / 38 passed, 191 s | PASS, 38 / 38 passed, 143 s | yes |
| compiler | PASS, qmath + 5 op-coverage models (ref + NPU-emul, bit-exact), 26 s | PASS, qmath + 7 op-coverage models (ref + NPU-emul, bit-exact), 21 s | yes |
| litex_cfu | PASS, TEST PASSED (20000 random CFU ops), 1 s | PASS, TEST PASSED (20000 random CFU ops), 0 s | yes |
| litex | PASS, litex/run_tests.sh: 23 passed, 0 failed, 252 s | PASS, litex/run_tests.sh: 23 passed, 0 failed, 131 s | no: LiteX not installed |
| arduino | PASS, 3/3 (compile Blink, SerialEcho; Blink on the RTL), 49 s | PASS, 3/3 (compile Blink, SerialEcho; Blink on the RTL), 28 s | no: arduino-cli not installed |
| sync | PASS, register map, NPU v2 header copy, Arduino SDK copy up to date, 1 s | PASS, register map, interconnect, Arduino copies, ASIC RTL copies up to date, 0 s | yes |
| tools | PASS, 9 checks (DMEM lanes, MIF updater, energy tools), 0 s | PASS, 9 checks (DMEM lanes, MIF updater, energy tools), 1 s | yes |
| libnrv | PASS, 6 groups: random nests on 9 hardware models, C and C++ API, nrvcc, 49 s | PASS, 6 groups: random nests on 9 hardware models, C and C++ API, nrvcc, 38 s | yes |
| vibration | PASS, avg cycles/inference: adaptive 5326732, full 8683479 (2 of 4 windows exit early), 78 s | PASS, avg cycles/inference: adaptive 5305414, full 8657263 (2 of 4 windows exit early), 61 s | no (`--long`) |

The first board tests were also run on the RTL of the NPU v2.1 chip, with images built by xPack GCC 15.2.0, the compiler of the
Windows PC: built-in image, `hw_selftest`, `irq_stress`, `nrv_guards` 1 and 2, `nrv_hello`, `nrv_cookbook` 1 to 5, all pass.

Not run by anyone in this review: Quartus, LibreLane, a board, GitHub Actions, Windows, training.

**All suites were green while the CPU could hang and repeat writes.** That is the most important result of Phase 0.

## Claims
138 grouped claims (`phase0/17-claims-papers.md`): 42 supported by raw data or code, 70 weakly supported, 5 unsupported, 21 contradicted.

## Found
Register: `FINDINGS.md`. P0: **3**, all fixed. P1: 12 fixed, 17 open. P2: 3 fixed, 12 open.

* CPU-1: the instruction behind MRET was executed.
* CPU-2: an access in front of a division was repeated on the bus.
* SOC-1: the CPU could hang for ever during a DMA.
* FW-6, found last, by running the board plan on the RTL with the board's compiler: the first two board tests would have failed on a healthy
  chip with the NPU v2.

## Fixed with proof
See the first table of `FINDINGS.md`. New permanent tests: `sim/cpu_random`, `sim/soc_directed` (28 cases), `sdk/tests/irq_stress`, `sdk/tests/nrv_guards`,
`scripts/check_generated.py`, SNR limits and refusal tests in the compiler.

## Red Team
Report `phase0/18-red-team.md`, unedited. It confirmed both faults that were still open then, found LIB-3, which nobody else saw, and overturned two readings of the
specialists. Its second round (`REDTEAM_FIXES.md`) attacked the fixes: about 9,300 random programs on the full SoC with 0 mismatches, one more hang (`npu.wait`
after a libnrv transfer), two faults in my translator fix, and a status page that told the student to load a faulty bitstream. All are corrected.
Verdict: **the RTL may be compiled for the board, at 25 MHz first.** The corrections made after that verdict have passed the suites but no third review.

## Decisions needed from the owner

| # | Decision | Options | Recommendation |
|---|---|---|---|
| 1 | Direction of paper P2 | (a) run the static-against-cascade experiment first, (b) keep writing | **(a)**, about 1.5 h on the PC. It can end the current claim |
| 2 | FPGA or tapeout first | (a) board in January, tapeout package in March, (b) both at once | **(a)**; the RTL changed, and P1 to P3 all lack board data |
| 3 | Paper P3 | (a) build both ports at equal size, (b) present two design points without a winner | **(a)** if there are 2 to 3 days, else (b) |
| 4 | RTOS | (a) FreeRTOS on hart 0 after the board works, (b) none | **(a)**, not before the board |
| 5 | Author name | `NOTICE` says Manav Sharma, a document in `docs/history` says Manav Patel | Confirm, then correct |

## Next
Phase 4 (coverage, compliance suite, asserted AXI rules) and the design notes for NPU-1 and CPU-5. `PROSPECTUS.md` is a draft until decisions 1 to 4 are taken.
