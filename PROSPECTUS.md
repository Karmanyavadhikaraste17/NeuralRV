# NeuralRV: prospectus (draft of 25 Dec 2026)

Draft: the owner's decisions in `docs/audit/PHASE0_GATE.md` can change the order. Dates marked (unverified) must be checked in the call for papers.

## 1. What NeuralRV is today
A complete, open, simulated RISC-V system for small neural networks: an own RV32IM processor, an adaptive 4/8-bit matrix unit, a C library and loop translator
that let ordinary C use it, an ONNX compiler, an SDK, and a chip slice. It runs real keyword-spotting and bearing-fault networks bit-exactly on the RTL. Nothing has been
measured on a board or on silicon, and the current RTL has not been through Quartus since three serious faults were removed.

## 2. Three lists

**Possibly new, each needs the evidence named in section 3:** exact reuse of partial sums between a 4-bit and an 8-bit pass, controlled by confidence
and energy level; measured limits of precision scaling and zero gating on a 4x4 array; a loop translator and library that decide per call between processor and array on a
microcontroller-class chip.

**Standard, well done:** RV32IM pipeline, AXI4 system, INT8 quantisation with an exact reference model, libraries and board packages, random and directed tests.

**Not yet true:** lower energy than an INT8-only chip; better than the best static mixed precision; hardware decision in compiled networks; 50 MHz with today's RTL;
any board, energy or silicon figure; an RTOS.

## 3. Papers

| Paper | Venue as planned | Core claim that can be defended | In hand | Missing | Stop if |
|---|---|---|---|---|---|
| **P1** precision and gating on a tiny array | AICAS 2027, 13 Apr 2027 | Where 4-bit weights and zero gating stop paying on a 4x4 array, negative results included | Post-route v2.0 data, layer sparsity, 3 seeds | INT8-only v2.1 slice, consistent flow, one board measurement | Both chips cannot be routed the same way by mid March |
| **P2** confidence cascade | ISCAS 2028, about Oct 2027 (unverified) | Exact escalation without a second set of weights | Arithmetic proof, RTL, KWS and CWRU data | Comparison with the best static model (script ready), INT8-only reference, clean data splits, more seeds | A static model keeps INT8 accuracy for less energy on both tasks: then write it as a negative result |
| **P3** two ways to attach an NPU | CARRV, tinyML or VLSID 2028 (unverified) | Weight re-use decides the coupling, with code placement measured | Whole models over 6 placements: 2.0 ± 0.1x | Equal lanes and memory at both ports, single layers over several placements | The rule disappears with equal ports |
| **P4** array from plain C (candidate) | Software or embedded venue, to be chosen | A translator that is safe by construction and declines when C is faster | libnrv, nrvcc, 23 test nests, random tests | Cost model against good C (it is wrong today), user study or real programs, literature check | Unrolled C wins on most real loops |

Publishable now: none. Publishable with defined work: P1, P3. Open: P2, P4.

## 4. Technical roadmap

| Horizon | CPU and SoC | NPU | Software | Verification | Measurable exit |
|---|---|---|---|---|---|
| **1. Harden** (Jan to Mar 2027) | Quartus at 25 MHz, board bring-up | INT8-only v2.1 slice, Tiny Tapeout GDS | Faster C fallback, correct cost model | riscv-arch-test, coverage report, asserted AXI rules | `irq_stress` and `nrv_guards` pass on the board; ACT for RV32IM passes; precheck green |
| **2. Capability** (Apr to Sep 2027) | Traps for misaligned and bus errors, cache flush, bounded DMA bursts | Weights stay loaded across input chunks | FreeRTOS on hart 0, locks for DMA and array | Formal proofs for pipeline control, arbiter and DMA in CI | Interrupt latency and context switch measured; MAC per cycle at N=4 above today's limit of 2.29 |
| **3. Leap** (Oct 2027 to Apr 2028) | 64-bit path to the NPU | N=8, requantisation in the array | Networks with the decision in hardware | Silicon bring-up if chips return | Whole network at least 2x faster than horizon 1 at equal accuracy |

## 5. Targets and how they are measured
Every speed figure: RTL cycles, `-O2` **and** unrolled `-O3` C, several link orders. Every energy figure: same flow for both chips, stage named (global route, post-route, board). Named baselines:
plain C on the same core, the INT8-only slice, VexRiscv with the CFU port.

## 6. Open-source release
0.6.0 after Quartus runs 8 and 9. Apache-2.0. Before it: `NOTICE` for the LiteX linker scripts and dataset samples, pinned Python packages, protected `main`, the workflow seen green once.

## 7. What could kill the programme
1. No board or chip measurement by summer 2027: no paper survives review. Counter: board before everything else.
2. P2's experiment goes against it. Counter: run it now, while the topic can still change.
3. Too many parts for one student. Counter: one sub-project at a time, in the order of section 9.
4. Another silent fault like the three found on 25 Dec. Counter: compliance suite and coverage before new features.

## 8. Merge order
See the branch table in `PROGRAMME.md`.

## 9. The ten next actions

| # | Action | Who | Effort | Unblocks |
|---|---|---|---|---|
| 1 | Apply 0.6.0 on the PC, push the branch, see CI green | Manav | 1 h | everything |
| 2 | `kws_static_vs_cascade.py` | Manav's PC | about 1.5 h of computing | decision on P2 |
| 3 | Quartus runs 8 and 9 | Manav's PC | 1 to 2 h | board |
| 4 | Board: `hw_selftest`, `irq_stress`, `nrv_guards`, `nrv_hello`, `nrv_cookbook` | Manav, college | half a day | P1 to P3 |
| 5 | Fit of the marker pin, then `energy_bench` with INA226 and a 3.3 V ESP32 | Manav | 1 day | first energy figures |
| 6 | INT8-only v2.1 slice through the same flow | Linux, LibreLane | 2 to 4 days | P1, P2 |
| 7 | Tiny Tapeout repository, names, GDS action | Manav | 1 day | tapeout |
| 8 | riscv-arch-test and coverage | simulation | 2 days | trust in the core |
| 9 | Correct P1 and P3 drafts from `papers/CLAIMS_TO_FIX.md` | writing | 2 days | AICAS |
| 10 | Unrolled C fallback and cost model | simulation | 1 to 2 days | honest libnrv claims, P4 |
