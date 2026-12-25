# Scorecard (Phase 2)

Scores out of 10. Nothing above 7 without measured evidence, nothing above 9 without independent verification. "Before" is v0.5.0,
"now" is the 0.6.0 candidate. Scores are the chief architect's judgement on the
evidence in `FINDINGS.md`, lowered in five rows after the Red Team's second review.

| Area | Before | Now | Why | What a 10 requires |
|---|---:|---:|---|---|
| CPU correctness | 3 | 6 | Three P0 faults and four smaller ones fixed; 600 random programs per run agree with an independent model. No compliance suite, missing traps | ACT/riscv-arch-test, formal pipeline proof, traps for misaligned and bus errors |
| Memory system and bus | 3 | 5 | Hangs fixed and tested at every distance. No coherence, no protocol checker, no unit bench | Asserted AXI rules, random traffic, a defined coherence contract |
| NPU design | 5 | 5 | Datapath well tested for N=4 and 8. Uses at most 1 cycle in 7; zero-skip ineffective in compiled networks | Weight residency, measured utilisation on whole networks |
| SoC integration | 4 | 5 | One clock domain, address map consistent. Fixed priority, pins unproven | Board run, latency bounds |
| RTL quality | 6 | 6 | Lint clean with waivers, no latches. Dead predictor, unused parameters | No blanket waivers, dead code removed |
| Verification rigour | 4 | 5 | Random CPU test, directed bus tests and guard tests. The faults were found by hand; no coverage, no compliance suite, no bus assertions | Coverage goals met, sign-off criteria |
| Formal depth | 1 | 1 | One experiment outside the repository | Proofs for pipeline control, bus, DMA in CI |
| PPA | 4 | 3 | Quartus figures exist but describe older RTL (one point less until re-run) | Current reports in the repository, routed ASIC with sign-off |
| Firmware (C) | 5 | 6 | Nesting and shared-resource faults fixed. No stack check, no locks | Stack bound stated and checked, locks, one HAL |
| RTOS port | 0 | 0 | Does not exist. The faults that made one impossible are fixed | A port with measured latency |
| Compiler and SDK | 5 | 6 | Silent miscompiles fixed or refused; reproducible output. No test from ONNX to UART | End-to-end test from ONNX to UART in CI |
| ML workload reality | 5 | 5 | Two real datasets, bit-exact on RTL for few inputs. Shared recordings, one KWS seed, no on-chip MFCC | Clean splits, seeds, whole test set, board latency |
| CI and release | 4 | 5 | Guard tests run, skips visible, generated files checked. The new workflow has never run on GitHub; LiteX and Arduino not in CI, packages unpinned | Pinned tools, nightly run, protected main |
| Documentation | 5 | 6 | Rich; main contradictions and the status page corrected. Paper drafts still overclaim | Drafts corrected, every number with a script |
| Research novelty | 4 | 4 | P2's core comparison is unfavourable or missing | EN-2, ML-1, ML-2 answered |
| FPGA readiness | 3 | 3 | Every existing bitstream contains three P0 faults; today's RTL has never been compiled | Board log in the repository |
| Tapeout readiness | 3 | 3 | No GDS for the current slice | Green precheck and gate-level test |
