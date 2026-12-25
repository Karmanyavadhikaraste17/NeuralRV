# Phase 0, no. 18: Red Team review

Tree: `audit/full-review` at 3740e23 (RTL as in b94bd60). I wrote my own testbenches and programs before opening any author's bench; they are in `/tmp/p0/18` (temporary: `tb/`, `a/`, `app/`,
`rnd/`, `g/`, `meter/`). Marks: **MINE** = I ran or read it myself, **THEIRS** = taken from a report, **INFERENCE** = reasoning. Everything is RTL simulation or host
execution. Nothing was measured on a board. "SoC" = full `soc_top_pipeline`, compiled by me in Icarus; "SoC-V" = a Verilator model that was already on the machine and
that I did not build (its stamp 558670768 equals the checksum of this tree's RTL).

## 1. Verdict per P0 candidate

| # | Candidate | Verdict | Exact trigger (MINE) | Who hits it | My severity |
|---|---|---|---|---|---|
| a | Access directly before DIV/REM is repeated | **Confirmed** (SoC) | Load, store or `npu.start` **immediately** followed by an **independent** divide. UART and other stores: 5 writes; GPIO 7; timer read 9; NPU START 9; `npu.start` 4 DMA starts | No shipped program, but plain user code: section 1.1 | **P0** |
| b | CPU access during a DMA hangs the hart for ever | **Confirmed, worse than reported** (SoC, SoC-V) | Read **or write** of UART, timer or PMU in the one cycle before the DMA raises ARVALID (reads) or AWVALID (writes). GPIO, 7-seg, NPU, DMEM and DMA registers are safe | Ordinary SDK programs: section 1.2 | **P0** |
| c | Store to a stub slave hangs | **Confirmed** (SoC): all of 0x9, 0xA, 0xB, 0xC, 0xD000_0000. Loads work. USB, unmapped and NULL stores do not hang. SDRAM: first access waits 20,000 cycles, then completes | any store | Only a stray pointer. No program in the tree writes there | P2 (one-line fix, wrong text in MEMORY_MAP) |
| d | DMA settings that hang the bus | **Confirmed** (SoC) | LENGTH < burst in CONFIG, also LENGTH=8 with **CONFIG forgotten (0)**: every later data read hangs. Burst of 2 or more words to UART, GPIO, timer, PMU, 7-seg or a stub: every later write hangs. SOFT_RESET on an idle DMA: next DMA register write hangs. Not a hang: LENGTH > CONFIG, LENGTH=CONFIG=0, 1 word to UART, bursts from GPIO/UART/unmapped | Only code that writes the DMA registers itself, or gives `nrv_dma_copy` a peripheral address. `dma.c` and libnrv set both fields correctly | P1 |
| e1 | libnrv returns OK with wrong output, DMA busy | **Confirmed, narrower** (SoC-V): rc 0, 1 of 8 outputs wrong | The user's transfer must still run when libnrv reaches its first DMA. One 255-word `npu.start` just before the call was **too short** (0 wrong); 40 rows of 255 words did it | Asynchronous DMA users only. `nrv_dma_*` is blocking | P1 |
| e2 | Same, WMEM changed | **Confirmed** (SoC-V): rc 0, `resident=1`, 4 of 16 wrong after 4 words through `nrv_vmm_write_wmem` | Matrix is `const` or `nrv_keep()`, already loaded, then the SDK's own VMM driver writes | Programs that mix both drivers | P1 |
| f | nrvcc sums over a loop missing from the output index | **Confirmed on the RTL** (SoC-V) | Repeat loop around a 16x16x64 product: 2, 3 and 8 repetitions give results exactly 2x, 3x and 8x too large; **5 repetitions are right**, because the planner then predicts C to be faster (`nrv_explain()` says so). `nrv_check(1)` reports 0 errors for a second wrong nest | No marked loop in the tree has this form (grep). A benchmark repeat loop inside the pragma does | P1 (silent, and no warning) |
| g | nrvc: padded AveragePool, BatchNorm after Relu | **Confirmed** with my own ONNX graphs against ONNX Runtime: Conv-Relu-BN 8.7 dB (Conv-BN-Relu 37.7); AveragePool with `count_include_pad=1` after Relu 12.3 dB (35.8 with 0); top-1 agreement 77-80 % | as given | **None of the 13 committed ONNX files has either pattern** (I checked every graph; report 12 left this open). No published accuracy is affected | P1 |

### 1.1 (a) in plain C
```c
do { NRV_UART_TXDATA = '0' + n % 10u; n /= 10u; } while (n);      /* n = 12345, 8-byte FIFO */
```
GCC 13.2 emits `sw a3,0(a1)` + `divu a5,a5,a2` at -Os, and the same pair at -O2. On the SoC this prints `5555544444333332222211111` instead of `54321`. MINE.
Scan of 58 ELF files (21 examples at -Os and -O2, 16 at -O3; five -O3 builds do not fit IMEM): every independent pair I could trace addresses RAM (stack, tables, planner
structures), where the repeat is harmless. No MMIO pair in shipped code, because the drivers do register access inside functions that end in `ret`. That is luck of
code generation, not protection: inlining (`static inline`, LTO, C++ headers) removes it. Not hit: one instruction in between, MUL, divide by zero, a divide that uses the loaded value.

### 1.2 (b) in plain C
* **1 ms tick + libnrv.** `nrv_timer_periodic(1000, isr)` with an empty callback while `main()` calls `nrv_matvec(y, A, x, 8, 256)`: the hart stopped before cycle 500,000
  (20 ms of chip time) and never came back; 5 ms tick: before 600,000; 211 and 53 us ticks: after about 133,000 cycles, on the **first** tick that fell into a DMA. State at the hang: load from 0x8000_2000,
  timer `ar_handled = 1`, DMA idle. With 128-byte rows (16x128) the same program survived 14 M cycles: the DMA (32 rows of 9 cycles) ends before the handler
  first touches the timer. So the condition is **long weight rows (256 bytes hang, 128 survived) plus any SDK timer interrupt**. The Arduino `attachInterrupt()` uses the same tick (`wiring.cpp:112`).
* **No interrupt needed.** `nrv_dma_copy2d()` (documented in `sdk/README.md:103`, tested nowhere) polls the timer. All shapes 1..12 words x 1..12 rows: **all 11 shapes with one-word
  rows and 2 or more rows hang** (a column copy), the other 133 pass. Report 05 saw 2x16 and 3x3. Which shapes hang depends on the build; that some do does not.
* Report 03's remark "needs one exact cycle, so passing tests prove little" is right, but "rare" would be wrong: the DMA raises a new address every 8 to 9 cycles, so each timer access inside
  a libnrv DMA has roughly a one in nine chance (INFERENCE).

## 2. Attacks on the reports

1. **"Interrupt in the same cycle as MRET is lost" is overstated (02 lead 3, 06 lead 6, 08 lead 2, 11 lead 2, 15 lead 3).** The hardware error is real: I swept 80 arrival times on the SoC and
   lost exactly one interrupt, with MIE left at 0. But it needs MIE = 1 at MRET, and software that does this is already broken on **every** RISC-V core: an interrupt between `csrw mepc` and `mret`
   overwrites mepc, and the outer MRET then returns to itself. "Hit by nested interrupts or an RTOS" is therefore wrong for correct kernels. P2 spec defect, not P1. The real bug
   nearby is in software: `timer.c:106`, `uart.c:109`, `pmu.c:53` switch MIE on inside an ISR and `crt0.S` does not switch it off again before `csrw mepc` (10 lead 5 has it).
2. **Three different answers to one question.** KWS cascade energy against an INT8-only chip: 13 and 14 say 0.77x / 0.85x, 17 says 0.91x / 1.00x. I recomputed from the JSON files. 17 is right:
   both sides are v2.0 post-route (32.79/35.97 and 11.06/11.05 uJ). 13 and 14 divide v2.1 post-global-route by v2.0 post-route. **On one basis the DS-CNN-32 cascade saves nothing against an INT8-only core.**
3. **17 is wrong that INT8 accuracy on the cascade's 3,000 clips is not reported** (section 4 and C128). `*_results.json` holds `full_acc` = 94.07 % / 92.50 % on the same clips (the bit-plane INT8), and 13 uses it.
4. **15 section 3 says `irq_stress` runs in CI. False:** `ci.yml:39` uses `--quick`, `run_all_tests.sh:66` sets `SKIP_NPU_V2=1`, `sdk/sim/run_all.sh:98` skips it. 02, 07, 10, 11, 12 and 16 are right.
5. **(b) is understated in 03 and 05.** 05's title names reads only; writes hang too (UART, timer, PMU: MINE). Neither showed a C program with a tick; 03 only infers "any ISR". 11 plans an RTOS with a tick and
   does not list this as a blocker (lead 11 speaks of latency only). It is **the** blocker: a kernel tick plus libnrv hangs. 10 lead 1 repairs BUSY handling, which does not help here.
6. **The count in (a) differs between reports and none is wrong:** 08's 12 writes come from an ideal zero-wait bus, 5/7/9 from the SoC. Use the SoC numbers. 02 says MUL repeats `npu.start`:
   the pulse is long, but the DMA is busy and ignores it; I counted 2 starts for 2 instructions.
7. **12 lead 1 "gives C x 10" hides the worse part:** the same source is right or wrong depending on the predicted cost, so a test with small sizes passes and the real size fails.
8. **07's "2 of 8 mutants caught"** measures `tb_soc_top_pipeline` alone (the report says so in one bracket). Do not quote it as the strength of the whole suite.
9. **`minstret` (02, 03, 06):** confirmed. Against my reference model it reads 1.5x to 1.9x too high on divide-rich random code (1,916 for 1,282 instructions). Ordinary code is affected less: +2 per MUL.
10. **14 S5 (array 0.85x of the best C) depends on a 4x unrolled loop written by the reviewer.** Fair as an attack on the README, but it is not "what the compiler gives". THEIRS, not re-run by me.
11. 06 lead 10 and 05 lead 5 describe the same shared address mux; it needs two active masters on one slave. With hart 1 parked and no DMA into peripherals it cannot happen. Keep it at P2.
12. No report states a priority between hang and silent error. My order of danger: a, b, then the silent ones (e2, f, new finding 3.1), then g, d, c.

## 3. Missed bug classes

### 3.1 Tried: ownership and lifetime of "constant" memory in libnrv. **New bug, in no report**
`nrv_fmat_init(M, A, m, k, buf)` calls `nrv_keep()` on the **caller's buffer** (`sw/nrv/nrv.c:203`). `nrv.h:57-63` does not say so, and nothing removes the mark. When the program later uses that memory for something else,
libnrv treats it as constant for ever. MINE, SoC-V: a static scratch buffer used for one float matrix, then for a 12x64 int8 matrix that changes per frame: frames 1 and 2 right,
**frames 3 to 5: return value 0, 12 of 12 outputs wrong**, `resident=1`. Fix idea: do not keep, or document it and add `nrv_fmat_free()`. Severity P1 (silent wrong result, valid C, public API). The stack and heap have the same exposure (INFERENCE).

### 3.2 Tried: random programs against an independent reference model. **No new CPU bug**
Nobody had one (07 section 4). I wrote an RV32IM model from the ISA manual and a generator (dense dependencies, all loads/stores, MUL/DIV corners, branches, JALR, counted loops, CSR, WFI, four aliasing cache tags) and compared registers x1 to x29 and the data memory.
| Set-up | Programs | Instructions | Interrupts | Mismatches |
|---|---:|---:|---:|---:|
| Core, random bus latency 0-7, random timer interrupts, random `halt_req` | 3,499 | 3,988,167 | 229,376 | **0** |
| Same with WFI in the stream | 3,000 | 2,679,819 | 198,699 | **0** |
| Full SoC with an endless DMA copy in the background | 284 | 95,110 | - (38,739 DMA rows) | **0** |
| **Control: core of v0.5.0 (before a090c93)** | 15 | 13,488 | 179 | **6 programs fail**, so the method sees the bug |

This costs under two minutes and belongs in the suite. It also shows that the arbiter fault (b) hangs but does not corrupt data. Not covered: MMIO side effects, traps other than the timer, misaligned accesses, `npu.*`.

### 3.3 Tried: random graphs through nrvc. **No new compiler bug in the supported subset**
113 random INT8 graphs (1-D and 2-D, depthwise, dilation, asymmetric padding, stride, residuals, pools without counted padding): generated C equals the golden model on all, address and undefined-behaviour sanitizers clean on every second one,
minimum 20.3 dB, median 36.6 dB against ONNX Runtime. 90 more with random INT4 layers and bit-plane cascades: C equals golden on all. So 12's list looks like missing input checks, not a rotten core.

### 3.4 Not looked at by anyone, not tried
* **UART receive path with real timing**: baud error, break, glitch, 8-byte FIFO overrun under interrupts (07 lists it as untested, nobody ran it).
* **Reset in the middle of work** (KEY0 during a DMA, during an NPU job, or with `DINIT=0` programs whose `.data` was modified).
* **Long run times**: `mcycle` low word wraps after 171.8 s at 25 MHz (arithmetic); nobody checked code that subtracts across it for more than one wrap, or `nrv_micros()` after 71 min.
* **Two active harts.** 05 did a little. No program, no contract; either test it or switch hart 1 off and say so.
* **Resource limits of nrvc output**: peak stack of generated code, arena against real free DMEM at link time.
* **Tool trust**: all accuracy numbers come from one training run on one PC; no hash of dataset or environment.

## 4. Attack on today's own work

### 4.1 MRET fix (a090c93)
* **The one-line fix is correct and complete for what it claims.** 6,499 random programs with 428,075 interrupts, `halt_req` and WFI: 0 mismatches; the old core fails at once. 08's induction proof says the same (THEIRS). Redirects come first in the IF
  block (`cpu_core_pipeline.v:274`), so `sleep_stall` cannot swallow the new PC.
* **Not fixed in the same expression:** `csr.v:109` still prefers mepc when an interrupt is taken on MRET (one arrival cycle of 80, MINE). `RTL_FIXES.md` G does not mention it. Low severity (section 2.1), but fix it now: `trap_target = trap_take ? mtvec : mepc`.
* **`irq_stress` is a weak guard.** (1) It **never starts the DMA**: 0 starts in 500,000 cycles (MINE), its rows are too short. The name and the PASS line "interrupt rates during array jobs" suggest cover for exactly the case that hangs (1.2).
  (2) It sees the bug only because the linker puts `lui t0,0x20000` behind MRET (I checked the image); another link order could hide the bug. Put a poison instruction behind MRET on purpose. (3) MIE is always 0 at MRET. (4) Not in CI.

### 4.2 Energy kit (b94bd60)
1. **From the second run on, the documented procedure gives garbage.** The meter starts first and waits for a low marker. A finished program leaves the marker low, so the wait ends at once; the JTAG load then releases the pin, the pull-up makes it high, and this counts as event 0.
   With the unmodified sketch and my mock board: event 0 lasts 1.5 s, the last real event is lost, result **-830 +- 2,618 uJ** instead of 337. C first, array second is exactly the documented order. That pins float during configuration is the sketch's own assumption (INFERENCE for the board).
   Fix: accept an event only after a coded start pattern, or drop events whose length differs from the median.
2. **LEDG0 is lit only during the work** (`energy_bench/main.c`, `mark()`; `fpga_top_pipeline.v:126`). Its power is inside "active minus idle" and grows with run time, so it favours the array. Size unknown; the NPU increment to be resolved is 11.68 mW (PowerPlay). Remove the LED.
3. **`--settle 1` is not enough.** The sketch reads on its own clock, not on the conversion-ready flag, so a value can cover up to 17.6 ms. My mock with real averaging: -0.4 to -1.8 % for the array event (135 ms), -0.6 % for the C event (1.02 s); with settle 2 -0.15 %.
   The bias is small and lowers the array's number. The committed host test cannot see it: its mock returns the instantaneous power (`host_test/Wire.h`, `requestFrom`).
4. **What the net number means.** On the FPGA nothing is clock-gated, so "idle" still pays the clock tree; about 96 % of the idle phase is WFI (2.88 M of 3.0 M cycles, MINE). Net energy is therefore a toggle difference on top of a 1 to 3 W board (the project's own estimate),
   through the board regulators. It can rank C against array on this board. It cannot give pJ/MAC and cannot be compared with the SKY130 numbers.
5. **Baseline:** `NRVCC=0` is the plain loop at -Os (THEIRS, 14 lead 10). Gross energy is printed per event, not per job, although the text asks for gross per job.
6. The kit's own jobs do not use the DMA (0 starts for jobs 1 to 3, MINE), so its 1 ms tick does not trigger (b). A user who replaces the job by a network with rows of 256 bytes will hang the board.

### 4.3 KWS script (branch `exp/kws-static-vs-cascade`, by reading)
* Choice on validation, one test run, exact McNemar: correct (THEIRS and MINE, formula checked).
* **The static side is handicapped:** depthwise layers are fixed at INT8 "as in the cascade" (10.8 % and 17.6 % of the MACs, THEIRS) because nrvc has no INT4 depthwise (`NotImplementedError: int4 depthwise`, MINE). Then "best static" means "best that our compiler supports". Say so.
* Escalation is charged at 16.85 pJ/MAC, one W8A8 pass. The bit-plane layers need two 4-bit passes: 17.92 on v2.0 (2 x 8.96). This favours the cascade by 6 % of the escalated part.
* No rule for the verdict: accuracy is tested, energy is not, and no margin is fixed before the run. Four targets x two models = eight looks at a test set that was already used to pick threshold 24.
* No INT8-only reference (13.54). Add it, or the result repeats the error of section 2.2.

## 5. Five claims that would get a paper rejected

| # | Claim and place | Why a reviewer stops here | What must be measured or reworded |
|---|---|---|---|
| 1 | P2 `main.tex:43-45` break-even 0.92 "post-layout"; P2:269 and `README.md:125-127` 0.87x; `README.md:99-100` 0.73x / 0.80x | The reference is the same, more expensive adaptive core. Against the repository's own INT8-only core: CWRU **1.08x** (0.868 x 16.85/13.54, both post-route), DS-CNN-32 **1.00x**, DS-CNN-64 0.91x, break-even 0.82 (mixed basis) (MINE, arithmetic on the JSON files). "Post-layout" is post-global-route with estimated RC | Harden a v2.1 INT8-only core, route both, restate every ratio against it. Until then print both ratios side by side |
| 2 | P2 core claim: reuse beats what exists (Table III, lines 267-269) | The table's own literature baseline, two separate models, reaches INT8 in 3/3 seeds at **0.629x and 0.696x**; the proposed method needs 0.868x and never reaches INT8 on `base`. The results text says only that reuse beats recompute and the static mix. 0.868 against 0.921 is not significant (THEIRS, p = 0.25) | Say it in the abstract. Claim storage (1.0x against 1.5x), or a robustness result with the threshold fixed on validation data (now 16 or 24 per model, chosen after seeing `hard`, P2:294) |
| 3 | P3 `main.tex:32-41, 248`: "same NPU through both ports", "weight re-use decides, not layer size" | 16 multipliers and 4 KB on the bus against 4 lanes and 1 KB on the CFU (`nrv_vmm_cfu.v:89`, `litex/nrv_soc.py:40-41` with the false comment "identical datapath width"). The project's own note says differences under 15 % are placement noise (`RESULTS_v2.md:4-9`); the INT8 winner of Table III leads by 6 % (THEIRS) | Equal lanes and equal buffer, v0.5 kernels, several link orders per point, held-out layers for the rule |
| 4 | Microjoules per inference (P2:333-340, `models/kws_dscnn/RESULTS.md`) and "weight-stationary" (P1) | pJ/MAC comes from 2,000 back-to-back chunks with weights already loaded (`asic/README.md:184, 524`): 16 MAC/cycle. The sequencer reloads weights for every chunk (`nrv_vmm_axil.v:450`) and computes in 1 of 7 cycles (THEIRS, 04 and 14). SRAM, CPU and bus are not included; the CPU does most of the 8.1 M cycles | Power of a real sequencer job with memories. Or give only ratios and call them "datapath energy at full throughput" |
| 5 | `README.md:44-49`: "Every layer first runs a cheap 4-bit pass. A hardware confidence unit then decides ..." and P2's "hardware cascade" | In every compiled network the decision is C code at the network output, and later layers are recomputed (THEIRS, 04, 13, 17; I confirmed the decision path in `golden.py:179-224`). The hardware unit runs in one demo | Run one network with the decision in hardware, or write "per network, in software, with a hardware unit available" |

Close behind: "+4,846 LEs and -19 % Fmax from precision scaling" (P1:294; two different accelerators), "Static QAT INT4" for KWS (P2:331; the code quantises after training, `run_kws_pc.py:280`), and libnrv 8.3x / 8.0x against a loop that is not unrolled
(`README.md:87-88`). **None of the published cycle or accuracy numbers changes because of (a), (b), (f) or (g)**, as far as I can see: no published program contains the patterns. `minstret`-based numbers do change.

## 6. Limits of this review
* About 40 minutes, two cores, no board, no Quartus, no dataset, no LiteX run, no web. Papers were read only where a claim is attacked; P1 least.
* (e), (f), 3.1 and the long tick runs used the pre-built Verilator model. The hang was repeated in my own Icarus build for the 211 us and 53 us ticks and for `copy2d` 1x3; (a), (c), (d) and the one-cycle sweeps of (b) ran in Icarus only.
* The ELF scan looks one instruction back and traces the base register about 80 instructions. It does not follow branches or function boundaries, and it covers GCC 13.2 with picolibc, not the student's xPack GCC 15.2.
* My random generator found no CPU bug; that is evidence for the instructions it generates, not a compliance result. riscv-arch-test is still needed.
* A first version of my cascade fuzz reported 21 differences. The error was mine (wrong golden function), corrected before the numbers above.
* Not checked by me: 09's FPGA and ASIC tables, 16's Windows analysis, most of 17's 138 claim rows, 11's FreeRTOS size probe, licences.
* I did not see the result of the baseline suite run. All of the hangs above are compatible with green suites.
