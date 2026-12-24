# Phase 0 - 02 CPU microarchitecture

Tree: `audit/full-review` at b94bd60. Paths without a directory are in `rtl/`; `core` = `cpu_core_pipeline.v`, `ctrl` = `control_unit.v`.
Marks: **FACT** = read in code or a log; **FACT-SIM** = I ran it in Icarus; **CLAIM** = only a document says so; **INFERENCE**. Unmarked table cells are FACT with the path given.
Spec clauses: RISC-V ISA manual tag `20240411` (privileged and unprivileged source files opened this session). Evidence level is RTL simulation everywhere; nothing is from a board.
My scratch benches: `/tmp/p0/02` (core alone with an AXI memory model `tb.v`/`tbm.v`; SoC case `soc.S` + `mon.v` on `sdk/sim/tb_sdk.v`). Not in the repository.

## 1. What exists

Files: `cpu_core_pipeline.v` 887 lines, `csr.v` 186, `control_unit.v` 278, `mul_div_unit.v` 196, `branch_predictor.v` 183, `alu.v` 90, `imm_gen.v` 88, `reg_file.v` 64.

```
 IF pc -> l1_icache -> IF/ID -> ID ctrl+imm_gen+reg_file -> ID/EX -> EX fwd+alu+mul_div+csr -> EX/MEM -> MEM l1_dcache -> MEM/WB -> WB
      ^-- redirect from EX only: trap/mret > branch > hold (stall) > pc+4 (core:214, 274-292)
```
| Item | Rule | Where |
|---|---|---|
| Forwarding | EX/MEM (not for loads) before MEM/WB, into EX rs1 and rs2; register file writes on negedge, so WB->ID needs no path; operands held in a stalled ID/EX are refreshed from WB | core:504-516, 478-485; reg_file:59 |
| Load-use | 1 bubble when the load is in EX and ID reads rd | core:387-390 |
| Stalls | IF/ID hold: load-use, `npu_wait_stall`, `mem_busy`, `stall_for_mul_div`, `sleep_stall`. ID/EX and EX/MEM hold: only `mem_busy`, `stall_for_mul_div`. MEM/WB has **no** hold | core:155-156, 792-806 |
| Memory | one blocking access; a store waits for its B response | core:680-690, l1_dcache:233-235 |
| Redirects | all resolved in EX, gated by `!stall_idex_exmem`; 2 younger instructions are squashed | core:562, 611-621, 274, 430 |
| MUL / DIV cost | EX is occupied 3 cycles for MUL, 35 for DIV, 4 for divide by zero (FACT-SIM, `t5.S`). The header says "single cycle" for MUL (mul_div_unit:7) | mul_div_unit:107-191 |
| Prediction | static not-taken. **The BTB/gshare cannot be switched on**: see lead 5 | core:248-252 |

**ISA decoded (ctrl:83-246).** RV32I, RV32M, CSRRW/S/C and immediate forms, ECALL, MRET, WFI (core:382). FENCE and FENCE.I are no-ops (ctrl:235); Zifencei is not claimed by README (`RV32IM_Zicsr`), and harts cannot write IMEM (soc_top:525-528).
| Input | What the hardware does (FACT-SIM unless noted) | Clause |
|---|---|---|
| Unknown major opcode, 16-bit encodings, all-0, all-1, LR/SC/AMO, custom-1/2/3, OP-FP | trap, mcause 2, exact mepc | ok |
| EBREAK (also URET 0x00200073) | trap with **mcause 11 (ECALL)**; ctrl:202 tests only funct7 = 0 | priv 3.3.1, 3.1.15: breakpoint is 3 |
| Wrong funct3/funct7 in a known opcode (e.g. Zbb ANDN) | runs as another instruction: ANDN gives AND; load funct3=011 = LW; custom-0 funct3=3..7, SRET, DRET, SFENCE.VMA = NOP | reserved = UNSPECIFIED (unpriv 2.2), legal but silent |
| SYSTEM funct3=100 | **writes the CSR** (`csr_op` 00 falls to "write", csr:118) | reserved |
| Unknown CSR read / write to read-only CSR | returns 0 / ignored, no trap | 2.1: writing a read-only CSR must trap; unknown CSR is only "reserved" |
| Misaligned LW/LH/SW/SH | **silent wrong data**: low address bits dropped, no trap | unpriv 2.6: do it or trap |
| Jump to PC with bit 1 set | runs the aligned word, PC stays off by 2, no trap | unpriv 2.5: instruction-address-misaligned |
| Bus error (RRESP/BRESP) | ignored on both ports | documented, MEMORY_MAP.md:31 |

**CSRs (csr.v).** Clauses 3.1.x unless noted.
| CSR | State | Difference from the spec |
|---|---|---|
| mstatus 300 (3.1.6) | MIE, MPIE; bits 31:8 are free storage | MPP reads whatever was written, reset 00; a machine with only M must read 11 (3.1.6.1). MPP not updated by traps |
| misa 301 (3.1.1) | RO 0x40001100 = RV32IM | ok |
| mie 304 / mip 344 (3.1.9) | MEIE/MEIP 11, MTIE/MTIP 7 | **no MSIE/MSIP**; mie bits 31:12 store anything |
| mtvec 305 (3.1.7) | direct mode only | MODE=1 reads back as 1 but is ignored (csr:109,154); WARL needs a legal value |
| mscratch 340 (3.1.13), mcause 342 (3.1.15) | RW | ok |
| mepc 341 (3.1.14) | RW, 32 bits | mepc[1:0] can be set (reads 0x1003); must be 0 when IALIGN=32; MRET then jumps misaligned |
| mcycle/minstret B00-B82 (3.1.10) | free running, **read-only** | must be writable; minstret counts wrong (lead 2); MRET not counted |
| cycle/time/instret C00-C82 | shadows; `time` = mcycle, not `mtime` | - |
| mhartid F14 (3.1.5) | parameter HART_ID | ok |
| mtval 343, mvendorid/marchid/mimpid F11-F13, mcounteren, mcountinhibit 320, mstatush 310 | not implemented, read 0 | mostly legal as zero; mtval gives handlers no address |

**Traps and interrupts.** Sync: illegal (2), ECALL (11). Interrupts: MEI then MTI (csr:139), level inputs, need `mstatus.MIE`, and are taken only when EX holds a valid, unstalled instruction (`irq_window`, core:621); that instruction is squashed, mepc = its PC. Interrupt wins over a sync exception in the same cycle (csr:137). Reset: PC = 0 and mtvec = 0, so a trap before `mtvec` is written restarts the program.
WFI: holds IF/ID, `sleep_q` set when it leaves EX, wakes on `|(mip & mie)` also with MIE=0 (3.3.3); then the core clock enable drops (core:847-876). WFI with an interrupt already pending is a NOP.
Custom-0 (`0x0B`): funct3 0 `npu.start` rs1=src, rs2=dst, S-imm=cfg, pulse to the **DMA** from MEM (core:881); 1 `npu.wait` holds in ID until input `npu_irq` = `dma_irq` (core:364, soc_top:496); 2 `npu.swap`, output unconnected (soc_top:499).
Privilege: M only, no mode register. PMP, debug module, triggers, JTAG DTM: do not exist (grep over `rtl/*.v`).
Two harts: same core, HART_ID 0/1, each with private IMEM from the same hex file. Both get the **same** `timer_irq`, `ext_irq` and `dma_irq` (soc_top:496, 516); one `mtimecmp`; no inter-processor interrupt; no A extension; no coherence. Firmware parks hart 1 (crt0.S `__nrv_park`). `halt_req` from the PMU reaches hart 1 only (soc_top:498, 518).

**Redirect x pipeline matrix (bug class of `RTL_FIXES.md` G).** Code = line that handles the cell. Test: **R** = directed repository test, **r** = only met by chance in C programs, **D** = my directed run, **-** = none.
D runs: 7 redirects (BEQ, JAL, JALR, ECALL, illegal, EBREAK, MRET) x 8 older instructions, plus BNE and JALR that depend on a load, x 14 instructions behind the redirect (ADDI, SW, LW MMIO, CSR, npu.start, npu.swap, ECALL, illegal, MRET, WFI, DIV, npu.wait, JAL, LW), cold and warm I-cache, line offsets 0/1/3: **4,872 checks, 0 wrong** (`gen.py`, bus latency 0 and 2). With `mret_take` removed again the same bench fails on MRET and then hangs, so it does detect the bug.
| Redirect | IF, I-miss in flight | ID squash | EX side effects gated | Older load/store in MEM | Older MUL/DIV | load-use into it | same cycle as another event |
|---|---|---|---|---|---|---|---|
| Branch / JAL / JALR | core:185,276; l1_icache:204 - r, D | core:430 - r, D | link write is legal | core:562 - r, D | core:562 - r, D | core:388 - r, D | interrupt wins, core:562 - r, D (sweep) |
| ECALL / illegal | same - D | trap_take - D (R for illegal) | core:650, csr:133 - D | core:616 - D | core:616 - D | n/a | interrupt wins, csr:137 - **-** |
| EBREAK | same - D | same - D | same, **wrong cause** | D | D | n/a | - |
| MRET | same - D | core:430 (fixed today) - R `irq_stress`, D | core:650 - D | core:618 - D | core:618 - D | n/a | **+ interrupt: WRONG, csr:109** - D |
| Interrupt | same - r, D (sweep) | trap_take - r, D | core:650, 661; csr:133 - D | core:621 - r, D | core:621 - r, D | load squashed, D (sweep) | with WFI in EX: mepc = WFI, WFI runs again - D |
| WFI wake | core:849, icache_idle:859 - R (T2-T5) | held, not squashed - R, D | - | waits, core:855 - D (load only) | core:859 - **-** | n/a | wake as WFI retires, core:853 - D (sweep) |
| npu.wait release | hold, core:155 - **-** | bubble, core:430 - **-** | - | D | - | n/a | **interrupt is locked out** - D |
| halt_req | core:849 - R (T7, parked hart only) | hold - R | - | - | - | - | halt + redirect - **-** |

Interrupt sweep: arrival cycles 1 to 759 over a mix of loads, stores, MMIO reads, CSR, DIV, jumps and `npu.start`: same checksum and same side-effect counts as the run without interrupt (`irq.S`, `irqb.S`, `irqc.S`; one handler entry each, counted for 1 to 419). The MMIO read stands before a DIV there and pops 7 instead of 1 in every run, with or without interrupt (lead 1). WFI sweep: 38 arrival cycles x MIE 1/0 and arrival before, on and after WFI, all right (`wfi.S`, `wfi2.S`).
Result: I found no further cell where a squashed instruction still takes effect. Wrong cell: MRET with an interrupt in the same cycle (lead 3). Cells marked **-** are read in code only. A second bug class exists beside it: **an instruction held in MEM does its work again** (leads 1 and 2).

## 2. Interfaces and contracts
| Contract | Owner | Copies / users |
|---|---|---|
| Custom-0 encodings | ctrl:216-229, imm_gen:51 | `sdk/include/nrv_dma.h:43-48`, `neuralrv_regs.h:488-490`, MEMORY_MAP.md section 6. **Same opcode, other meaning** in the CFU: `NRV_CFU` in `sdk/include/nrv_vmm_regs.h:111-122` (funct3 0 = MAC there, DMA start here), `litex/sw/nrv_bench/kernels.c:118` |
| `npu_start_pulse`, `custom_dma_*` | core:881-885 -> soc_top:291-294 -> axi4_dma `ctrl_start_override` | "pulse" is a level while MEM is held |
| CSR list | csr.v | `sdk/include/nrv_csr.h`, MEMORY_MAP.md section 5, ARCHITECTURE_REFERENCE.md:295-308 |
| Trap frame, 16 registers, mepc returned in a0 | `sdk/startup/crt0.S` | `sdk/startup/trap.c`, Arduino and LiteX variants |
| `pc_next` / `cpu_addr_next` must equal the next PC / MEM address | core:214-217 mirrors 274-283 by hand; core:720 mirrors 649-655 | l1_icache, l1_dcache. No assertion |
| MMIO = address bit 31 | l1_dcache:125 | memory map |
| `halt_req`, `sleeping`, `clk_gated` | core:124-126 | axi4_pmu_slave |

## 3. Build and test commands
| Command | Checks for the CPU | Tools | run_all_tests | CI |
|---|---|---|---|---|
| `scripts/run_regression.sh` | elaboration, lint, `yosys check`, `soc_smoke.c` T1 (9 RV32IM result checks), T7 (mhartid, counters move). No trap, no interrupt | iverilog, verilator, yosys, riscv gcc | yes | yes |
| `sdk/sim/run_all.sh` | `hw_selftest` (illegal trap, MEIP), `timer_interrupt`, `uart_echo`, `pmu_wfi_selftest` (also `NRV_ASIC`) | riscv gcc, verilator | yes | yes |
| same, `irq_stress` with `-DNRV_NO_MRET_PAD` | the only test of the MRET fix | same | **not with `--quick`** (run_all.sh:98-159, run_all_tests.sh:66) | **no**, CI uses `--quick` (ci.yml:39) |
| `make -C sdk APP=examples/hw_selftest sim` | one program | same | - | - |

## 4. What does not exist
- riscv-arch-test / ACT, riscv-tests, riscof, riscv-formal, RVFI port, reference-model co-simulation (Spike/Sail), random instruction generator. Only mentions: TIMING_REPORT.md:130 and history/00_START_HERE...md:45, as future work.
- Unit testbench for any of the eight CPU files; assertions, coverage or formal in them.
- Test of ECALL, EBREAK, misaligned access, FENCE.I, nested interrupts, `npu.start`/`npu.wait` run by the CPU (the macros have no user in the tree), two running harts, `ENABLE_BRANCH_PREDICTOR=1`.
- U/S mode, PMP, Sdext/Sdtrig debug, vectored mtvec, MSIP, mtval, PLIC priorities, A, C, D-cache or I-cache flush from software (`flush` tied to 0, core:182, 716).

## 5. Leads for Phase 1
1. **A load, store or `npu.start` directly in front of DIV/REM is done again and again.** core:156,649 hold EX/MEM during the divide, but `mem_txn_started` clears on completion (core:683) and `mem_we/mem_re` (675-676) start again; `npu_start_pulse` stays high (881). FACT-SIM on the full SoC (`soc.S`): one UART TX store before DIV sent the byte **5 times**; one NPU START write gave 9 bus writes and 5 done interrupts; one 2-word `npu.start` ran the DMA 4 times. A destructive MMIO read popped 6 values (core bench). MUL repeats only `npu.start` (3-cycle level). Needs both instructions back to back (no I-miss between them). In 5 existing ELF files I found 0 or 1 store->DIV pair each, to the stack (harmless); 13-14 load->DIV pairs in three of them, addresses not checked. Prove: put `soc.S` in the suite; scan all ELFs.
2. **`minstret` counts too many.** The held instruction retires every stall cycle (core:798, 819). FACT-SIM `t5.S`: +34 per DIV, +2 per MUL. `TESTING.md:110` ("about 23 instructions per MAC", instret 12.4 M) is built on it. Prove: compare with a retired-PC trace.
3. **Interrupt in the same cycle as MRET is lost.** csr:109 selects mepc when `mret_exec`, while csr:133-143 enters the trap. FACT-SIM `t3.S`: handler not entered, MIE = 0, mepc = address of MRET, mcause = timer. Needs MIE=1 at MRET, which SDK code can cause (`nrv_timer_periodic()` in an ISR sets MIE; report 11). Prove at SoC level with a nested case.
4. **`npu.wait` is not a safe barrier.** (a) EX holds bubbles, so `irq_window` is 0 and no interrupt is taken; without a DMA done the hart hangs, a timer interrupt cannot rescue it (FACT-SIM `t4.S`: handler 1,502 cycles after the start of the wait, right after release). (b) A second `npu.start; npu.wait` falls through in 3 cycles because DONE is still set (FACT-SIM `soc.S`: STATUS = busy, last word not yet copied).
5. **Branch predictor is not connected.** `pc_fetch_next` (core:248) has no reader, `ifid_pred_*` are constant 0 (287-289), `soc_top` does not pass the parameter, and training indexes with the fetch PC, not `update_pc` (branch_predictor:140-150). With the parameter at 1 the cycle count of `t2.S` is identical (1,926).
6. **The MRET regression is not in CI** (section 3), and `crt0.S` pads MRET with NOPs, so every other program hides the bug if it comes back. Prove: revert core:430 and run `./run_all_tests.sh --quick`.
7. **EBREAK reports ECALL** (ctrl:202). Breaks semihosting, GDB software breakpoints and the arch-test privileged suite. FACT-SIM.
8. **Misaligned load, store, jump and MRET target give silent wrong results** (core:695-703, 776-787, 555; csr:156). FACT-SIM.
9. **Sub-encodings not checked, one of them writes a CSR** (ctrl:198-228, csr:118). FACT-SIM. A toolchain with a wrong `-march` fails silently.
10. **WARL and read-only rules**: mstatus.MPP, mtvec.MODE, mepc[1:0], writable mcycle/minstret, trap on write to a read-only CSR. FACT-SIM. Prove with the ACT privileged tests.
11. **Fetch has no address check.** `imem.v:50` uses only the index bits, so a wild jump to any address runs aliased firmware and does not trap. FACT in code, not simulated.
12. **Untested cells**: `halt_req` with a redirect or a bus access in flight, WFI behind MUL/DIV, `NRV_ASIC` clock gating with interrupts at all arrival cycles. No bug seen, INFERENCE only. Prove: extend `gen.py`, or formal cover on `sleep_q`/`halt_req`.

Documents that disagree with the code: "fully integrated and can be enabled" (core:36-38) and FEATURE_STATUS.md:47 for the predictor, ARCHITECTURE_REFERENCE.md:158 (predicted target feeds the PC), :242 ("freeze EX/MEM": it repeats), :255 (ID/EX flush list without MRET), RTL_FIXES.md:77 ("NPU irq is not connected": it is since E3).
