# Red Team, second round: review of the fixes

Reviewed: branch `docs/honest-claims` at 7a75aef (commits `v5..HEAD`), and `FINDINGS.md`, `SCORECARD.md`, `PHASE0_GATE.md`, `PROGRAMME.md` at 3d72b9f.
Method: my own benches, programs and a random generator extended for this round, in `/tmp/p0/18b` (temporary). I built the SoC models myself (Verilator, NPU v2, with and
without `NRV_ASIC`) and one model of the v0.5.0 RTL as negative control. About 25 minutes. RTL simulation and host runs only: no Quartus, no board, no synthesis result.

## Verdict on the RTL stack

**Fit to be compiled for the board, at 25 MHz first.** I found no hang, no lost or repeated access and no wrong value in hardware. Two conditions:
(1) timing is unknown: `dma_irq` now depends combinationally on `npu.start` in MEM and feeds the fetch address in EX (`axi4_dma.v:157` -> `cpu_core_pipeline.v:566-568` -> `pc_next`), so 50 MHz is open
until Quartus has run (I tried a depth comparison with Yosys and it did not finish, so I have no figure);
(2) fix or document N1 below, because the hang it causes looks like a hardware fault on the board. It does not need new hardware if solved in software, but the one-line RTL solution is better and is cheaper **before** the bitstream is built.

### Random programs, exact comparison of registers, memory and number of bus accesses per slave
Loads and stores to GPIO, UART, timer and PMU, often directly in front of MUL/DIV; `npu.start`/`npu.wait` pairs with real transfers; endless DMA in the background; interrupts by the real timer.

| Mode (full SoC, new RTL) | Programs | Instructions | Register accesses | DMA rows | Interrupts | Mismatches |
|---|---:|---:|---:|---:|---:|---:|
| endless DMA in the background | 2,721 | 1,095,291 | 90,287 | 531,070 | - | **0** |
| `npu.start` + `npu.wait` | 1,417 | 559,067 | 39,993 | 10,860 | - | **0** |
| the same with timer interrupts | 1,504 | 594,976 | 43,044 | 11,557 | 14,398 | **0** |
| **both harts active** + endless DMA | 904 | 359,032 (per hart) | 28,426 (per hart) | 182,047 | - | **0** |
| `NRV_ASIC` clock gating, all three kinds | 1,802 | 710,706 | 53,361 | 91,500 | 5,438 | **0** |
| **control: v0.5.0 RTL**, first two modes | 8 | 3,446 | 274 | 41 | - | **8 of 8 fail** (repeats, hangs) |

My tick + `nrv_matvec` 8x256 program finishes at 1000, 211 and 53 us ticks (6,000 interrupts, 129,024 DMA rows); all 144 shapes of `nrv_dma_copy2d` finish.

## Verdict per fix

| Fix | Verdict | Evidence and limit |
|---|---|---|
| CPU-2 `exmem_retired` | **Holds** | Table above. Forwarding from the held instruction still works |
| CPU-1 MRET, `trap_target` | **Holds** | Reverting MRET in a copy: `cpu_random` fails. Reverting `trap_target`: `cpu_random` passes 200 programs; only `irq_on_mret` guards it. Acceptable, it is in the same suite |
| CPU-3 `npu.wait` | **Holds with a limit** | Back-to-back transfers, timer interrupt during the wait, DMA interrupt in WFI, ASIC build: right. But it can still wait for ever: **N1**. And `npu.start; npu.start; npu.wait`: the second start is dropped and the wait returns, destination untouched (checked). "Waits for its own transfer" is true only if the start was accepted |
| SOC-1 arbiter | **Holds** | The grant could stick only if a master withdrew VALID; DMA (soft reset only while idle) and D-cache (flush tied 0) cannot. I did not simulate the USB master. Starvation unchanged: fixed priority, hart 0 last |
| SOC-2 DMA | **Holds with limits** | LENGTH 8/CONFIG 0, 3 rows with strides, unmapped source, error in row 2 of 3, bursts to UART, 7-seg and stub: right result or flag. Limits: LENGTH 0 and 256 move **256** words, 300 moves 44, no error (documented range 1..255). A 4-word read from the USB window reports DONE without error although only one beat came |
| SOC-2 single-beat rule | **Holds** | D-cache refills, NPU and SDRAM bursts are not in the mask. No legitimate burst found that is now refused |
| SOC-3 placeholders | **Holds** | Read by me; covered by `stub_store` |
| LIB-1 busy DMA | **Holds for libnrv, breaks the other side** | Results right. The user's own `npu.wait` or DMA interrupt after the call: N1 |
| LIB-2, LIB-3 | **Hold** | Weak symbol links with and without libnrv; `XZP` is set again for every job (`nrv_core.c:1178,1232`) |
| CC-1 repeat loop | **Holds for results, new compile error** | 10 of 12 tricky loops equal C on 4x4, 8x8, 16x16 models or are refused; see N2, N3 |
| CC-2 `nrvc` | **Holds** | 19 common torch models, fixed and dynamic batch: 13 compile at 37 to 45 dB in both forms (dropout, flatten, `view(x.size(0),-1)`, residual of two ReLU branches, stride-2 shortcut, padded AveragePool 41.6 dB). Refused for good reason: BN after ReLU, leaky ReLU, `x*0.5`, BN on the input, group 2. One needless refusal, harmless: `reshape(N, C*H*W)` computed from sizes compiles with a fixed batch but not with a dynamic one. Still wrong: N5 |
| FW-1 nesting, `csrci` | **Holds** | Read, plus `nrv_guards`. `nrv_sleep_until()` (`pmu.c:46-54`) still opens interrupts inside a handler; bounded now, but not covered by the commit title |
| FW-1 UART handler | **Holds with a limit** | N4 |
| EN-1 meter | **Holds** | My mock with real averaging, skewed clock and reconfiguration: 336.5 of 337.0 uJ (array), 2,543 of 2,547.5 (C); the second run no longer breaks. LED gone |
| CI-1 `--strict`, `check_generated.py` | **Hold with small holes** | 6 of 6 mutations in its scope caught. Not in scope: `asic/src/tt_um_neuralrv_vmm.v` against the submission copy, model C against `.qgraph.pkl`. Without any tool: `--strict` exits 8, right. A mistyped option (`--strct`) is accepted silently. `libnrv` still prints PASS "random nests on 9 hardware models" when no C compiler exists and only the refusals ran |
| New tests | **Can fail** | On v0.5.0 RTL: 5 of 5 directed cases I ran fail, `cpu_random` fails at the first program; 2 of 3 partial reverts caught by `cpu_random` alone |

## New findings

| ID | Sev | Finding | Evidence | Fix |
|---|---|---|---|---|
| N1 | **P1** | **`npu.wait` never returns, and a DMA interrupt is lost, when libnrv (or `nrv_dma_*`) used the DMA in between.** `NRV_DMA_START(...); nrv_matvec(...); NRV_DMA_WAIT();` The library starts its transfer without IRQ_EN; `dma_irq = DONE & IRQ_EN` stays 0 for ever. With interrupts masked during the call, 0 of 5 DMA interrupts arrived | SoC, `app/w`, case 1: still waiting at the 3 M cycle limit, STATUS = DONE, irq_en = 0. By reading, older than the fix; but the fix makes this sequence look supported | RTL: let `npu.wait` test "no transfer running" instead of the interrupt line. It then cannot hang at all, not even without a DMA. Keep `dma_irq` for the PLIC |
| N2 | P2 | **`nrvcc` now writes C that does not compile** for a repeat loop in the element form: `for f { for i { y[i] = 0; for k y[i] += A[f][i][k]*b[k]; } }` -> `'i' undeclared`. Caused by 0bb8337 (before: compiled and was wrong). The same error already existed for `y[i]=0; ...; y[i] >>= 3;` | `cc/e.c`, `cc/e2.c`, old and new `nrvcc.py` | `__typeof__` of the element with the loop variables replaced by their start values, as `whole()` does. The new test `repeat` uses only the scalar form |
| N3 | P2 | A `float` accumulator with an `int32_t` output passes the width check (`sizeof` equal) and is summed in integers. With int16 factors all 18 array runs differ from C. The array result is the more exact one, but "the program always computes the same numbers" is false | `cc/l.c` facc, array model | Compare the type (`NRV__TY`), not the size |
| N4 | P2 | The UART receive handler switches a pending NPU or DMA source off **for good**. A program that sleeps in WFI until its copy is done works once; the second time it sleeps for ever. Better than the endless interrupt before, but silent | SoC, `app/u`: round 0 done, "sources enabled 1", then no wake-up | Let the program register a second handler, or say it in `nrv_uart.h` (nothing there today) |
| N5 | P2 | `nrvc` ArgMax over more than 127 classes still returns the index cut to int8 (`(int8_t)nrv_argmax_s8(..., 200)`). It was in report 12; `FINDINGS.md` lists it neither as fixed nor as open | `g/t2.py` | Refuse, or an int16 output |
| N6 | P3 | FW-3 stays open and matters more now: an ISR that calls `nrv_dma_copy` while `hw_dma` is between two register writes still gives a silent wrong copy | read, not run | the planned lock |

## Corrections to your documents

1. **`docs/PROJECT_STATUS.md` was not touched, and it is the page people read.** It still says: v0.5.0; "fits and meets timing ... 50 MHz" for RTL that no longer exists; "v2.0 full sign-off" (266 failing endpoints at ss and one antenna net, from reports 09 and 17);
   "13 everyday C jobs 1.2x to 8.4x"; KWS 0.73-0.80x and CWRU 0.87x without the INT8-only reference (0.91x / 1.00x / 1.08x); "policy chosen on noisy validation data" for thresholds read on the test split;
   "5,688 official test clips". Line 67 tells the student to **push v0.5.0 and run the existing NPU v2.1 bitstream on the board: that bitstream hangs and repeats UART writes.** Fix this line first.
2. **`README.md`, FPGA table:** 57.0 MHz and "Clock used 50 MHz" without a word that the table describes the RTL before the fixes. `CHANGELOG.md` says "rebuild the bitstream"; the README must say it next to the table.
   "Bit-identical to a standard INT8 layer" needs "for weights limited to -119..119".
3. **`models/kws_dscnn/RESULTS.md:11-12`** and `docs/QUARTUS_RESULTS.md` are unchanged too: "+2.95 pp over W4A8" subtracts two different clip sets; "50 MHz officially supported" is void for today's RTL.
4. **`RTL_FIXES.md` G:** "Published cycle and accuracy numbers do not change". Accuracy: yes. Cycles: the README table itself moved (matrix product in C 105,384 -> 113,777), and `minstret` figures do change. Write "no published result was wrong because of these faults".
5. **`PHASE0_GATE.md`:** `@@TABLE@@` is still a placeholder. `final_run.log` names no commit and starts at 11:16, before the last commit (11:28); a log without a hash is weak evidence. "Has not yet reviewed the fixes" can now go.
6. **`FINDINGS.md`:** FW-1 "the UART part has no test yet" is out of date (7a75aef). Reopen part of LIB-1 and CPU-3 for N1, part of CC-1 for N2 and N3. Add N4, N5. CC-2: "other forms accepted silently" is not complete while N5 is open.
7. **`PROGRAMME.md`:** branch 3 "READY": not before N2 is fixed, it breaks builds that used to compile. Branches 1 and 2: ready in simulation, agreed. Board week: put `hw_selftest` and `irq_stress` **before** the 50 MHz run, and state that run 7 must not be used.
8. **`papers/CLAIMS_TO_FIX.md`:** missing: P1 break-even "about 12 %" (v2.1 estimated RC against an uncleaned v2.0 baseline); P2:331 "official test clips"; P2:335 cascade on 3,000 clips compared with W4A8 on 5,688; row 2 should give 0.70x for `base` as well.

### Scores I would change
| Area | Yours | Mine | Reason |
|---|---:|---:|---|
| FPGA readiness | 5 | **3** | You took a point from PPA because no Quartus run has today's RTL, and none here. The only existing bitstreams carry three P0 faults |
| Compiler and SDK | 7 | **6** | A translator that emits C which does not compile, a float case that differs, ArgMax above 127; and no test from ONNX to UART |
| Verification rigour | 6 | **5** | The random test follows the one from my first round, so it is not a new way to find faults; no coverage, no compliance suite, no bus assertion. The faults were found by hand, not by a method that would find the next one |
| CI and release | 6 | **5** | The new workflow has never run on GitHub |
| Documentation | 6 | **5** | Point 1 above |
| CPU correctness | 6 | 6 | Agreed. This round supports it |
| Memory system and bus | 5 | 5 | Agreed. The two-hart result is new evidence, but not a protocol proof |

## Limits of this round
* The comparison ignores values read from registers, so a wrong register value through the shared address mux (SOC-4) would not show. No nested traps, no misaligned accesses, no SDRAM, no USB master, no error injection.
* N1 and N4 ran on the RTL; N2 and N3 on the host with the project's array model.
* A first version of my generator reported 4 mismatches. The error was mine (branches into the middle of my own instruction groups made the DMA read the timer); corrected before the table above.
* Not reviewed: Arduino copies beyond the check script, LiteX, `perf/litex-policy-linkorder`, the power figures.
