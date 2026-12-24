# Phase 0, specialist 08: formal verification

Tree: `audit/full-review` (b94bd60). FACT = seen in code or in a log, CLAIM = only a document says so, INFERENCE = my reasoning.
My experiments are in `/tmp/p0/08` (scratch, not in the tree). Nothing in the tree was changed except this file.

## 1. What exists

**No formal proof of any RTL exists in this repository** (FACT: no `.sby`, `.ys`, `.smt2`, `.eqy` or bind file; no call to `sat`,
`equiv_*`, `yosys-smtbmc` or `abc pdr/cec` in any script). What does exist:

| Item | What it is | Tool, parameters | What it shows, and its assumptions |
|---|---|---|---|
| `sim/npu_v2/bp_proof.py:23-37` | Exhaustive check of `16*hi*(x-zp) + lo*(x-zp) == w*(x-zp)` | NumPy int64; w in [-119,119], x and zp in [-128,127] | True exhaustive check of an integer identity in Python. 15,663,104 products (I ran it), but only **122,129 distinct** (w, x-zp) pairs. No RTL is involved |
| `bp_proof.py:69-115`, steps 2 and 3 | Random layers, a Python core model, 20 wrap cases | `--cases` 1000 (`--quick`) or 10000 | Random test of the golden model, not a proof |
| `papers/P2_*/main.tex`, Lemma 1 and Prop. 1 | Pencil proof: range of hi/lo, linearity, mod 2^32 | none | Argument is correct. It covers the **arithmetic**, not `nrv_vmm_core.v`. Needs abs(w) <= 119 (w = 120 gives hi = 8); the compiler asserts this (`compiler/nrvc/qmath.py:167`), the hardware does not check it |
| `models/dht_anomaly/train.py:105` | All readings of a 2-input grid through the int8 model | Python | Exhaustive for that model's accuracy, golden model only |
| `scripts/run_regression.sh`, step 2b | `yosys check -assert` on the flattened board top | Yosys 0.33 | Structural lint (multiple drivers, loops). Not a proof of behaviour |
| `rtl/axi4_dma.v:492-507` | 5 immediate assertions under `ifdef FORMAL` | **never run by anything** | **Wrong as written**, see lead 5 |
| `sim/axi4_protocol_checker.sv` | 14 SVA assertions for AXI | **never instantiated or compiled**; only a history document names it | Verilator 5.020 parses it (lint, exit 0); Icarus 12 gives syntax errors; open-source Yosys cannot read its `property` blocks (INFERENCE) |

**Called "proof" or "equivalence" in the documents, but simulation:**

| Where | Wording | Reality |
|---|---|---|
| `docs/PROJECT_STATUS.md:30` | "mathematical proof + exhaustive check (15.7 M products) + about 258 k RTL checks" | The proof and the exhaustive part cover the integer identity; the RTL part is random simulation. Correct only if read that way |
| `docs/PROJECT_STATUS.md:34`, `asic/README.md:21,138` | "1 M requantiser and 40 k confidence equivalence vectors" | Random simulation. `asic/test/tb_requant_mc.v:1` itself says "Equivalence-by-simulation". The input is 126 bits wide. No testbench for the 40,000 `DEC_PIPE` vectors is in the tree |
| `rtl/npu_v2/README.md:12` | "proved exhaustively per product and on >10^4 ..." random layers | Random layers prove nothing |
| `sim/npu_v2/RESULTS_v2_1.md:26` | "bit-identical (proved)" for the hardware | Proved for the algorithm, tested for the RTL |
| `docs/RTL_FIXES.md:88,106,119` | Column title "Proof" | Names of regression tests |

**Tools on this machine (each checked):** present: `yosys` 0.33, `yosys-smtbmc`, `yosys-abc`, `yosys-witness`, Verilator 5.020, Icarus 12.0.
**Missing:** `sby`, `z3`, `boolector`, `bitwuzla`, `yices`, `cvc4/5`, `mathsat`, `btormc`, `eqy`, `mcy`, `sv2v`, `ebmc`; Python `z3`, `pysat`, `yowasp_yosys`.
`yosys-smtbmc` therefore stops with "SMT Solver 'yices-smt2' not found in path" (same for z3). Two engines do work without any installation: the SAT
solver built into Yosys (`sat -tempinduct`) and `yosys-abc` (`pdr`, `bmc3`, `cec`, `dsec`). CI already installs Yosys (`ci.yml`), so
unbounded proofs could run there with no new tool.

### Experiment: bubble after MRET or trap in ID/EX (old = v0.5.0 `128b2c6`, new = `a090c93`)
Real `cpu_core_pipeline.v`, `csr.v`, `control_unit.v`, `imm_gen.v`. Caches, register file, mul/div, ALU and predictor are replaced by free outputs
(over-approximation: a proof carries over, a counterexample must be confirmed). Default parameters, `NRV_ASIC` off, reset in cycle 0, then free.

| Property | old | new |
|---|---|---|
| A: cycle after `trap_take`, all 13 ID/EX active flags are 0 | proved (induction, k = 1) | proved (k = 1) |
| B: the same after `mret_take` | **counterexample, step 5 from reset** | **proved, unbounded** (k = 1; also `abc pdr`) |
| C: first valid instruction in EX after a redirect has `idex_pc == trap_target` | **counterexample, step 5** | **proved, unbounded** (k = 1 with one helper invariant; `abc pdr` without it) |

Old counterexample: MRET at PC 0; the word at PC 4 is in EX with `idex_valid = 1` one cycle after `mret_take`. The proof is not vacuous: an MRET
redirect is reachable at step 5 in the new RTL. Run time was 3 to 10 s per property after removing unrelated logic (100 to 200 s before). This proves the G1 fix
for these properties, not the correctness of traps in general.

## 2. Interfaces and contracts to other domains

| Contract | Defined in | Formal use, and duplicates |
|---|---|---|
| Requantisation, bit-planes | `docs/CONTRACTS.md` 1 and 5 | Reference for equivalence. Re-implemented in `golden.py`, `qmath.py`, `nrv_requant.v`, `nrv_requant_mc.v`, C kernels |
| Address map | `docs/MEMORY_MAP.md`, `scripts/gen_axi4_interconnect.py` | Reference for a decoder proof (`decode_addr` in the generated file) |
| AXI | AMBA AXI4 A3.2.1 (VALID and payload stable), A3.4.1 (4 KB boundary) | Assume for masters, assert for each RTL port |
| CPU-cache handshake | only in comments (`l1_dcache.v` header, `cpu_core_pipeline.v`) | Needed as assume/assert: `cpu_addr` stable until `cpu_done`, `cpu_addr_next` rule |
| DMA software rule | `docs/RTL_FIXES.md` D: LENGTH 1..255 and equal to CONFIG[7:0] | An assumption the hardware does not enforce |

## 3. Commands

| Command | Checks | Needs | `run_all_tests.sh` | CI |
|---|---|---|---|---|
| `python3 sim/npu_v2/bp_proof.py --cases N` | Identity + random layers | NumPy (undeclared in the suite 3 check) | yes, suite 3 | yes |
| `scripts/run_regression.sh` step 2b | Structural check | Yosys | yes, suite 1 | yes |
| `iverilog ... asic/test/tb_requant_mc.v` (`asic/README.md:345`) | Random comparison | Icarus | **no** | **no** |
| Any formal command | does not exist | | no | no |

## 4. What does not exist
RVFI port; riscv-formal set-up; any proof script; AXI assertions in use; equivalence check RTL to netlist (for the ASIC slice only gate-level simulation is documented);
sequential equivalence `nrv_requant` to `nrv_requant_mc`; CDC/RDC proof; X-propagation analysis; cover properties; a list of assumptions.

### Proposed property set
U = unbounded, B = bounded. Difficulty is my estimate (INFERENCE). "CEX" = I already have a counterexample.

| # | Module | Property (real signals) | Type | Difficulty |
|---|---|---|---|---|
| C1 | `cpu_core_pipeline` | After `trap_take` or `mret_take` the ID/EX flags are 0; first `idex_pc` equals `trap_target` | U | **done in scratch** |
| C2 | same | An instruction in EX/MEM retires, and raises `mem_we`/`mem_re`, once before `!stall_idex_exmem` replaces it | U | low; **CEX, lead 1** |
| C3 | same | `!(trap_take && mret_take)`, or `trap_target == mtvec` whenever `trap_take` | U | low; **CEX, lead 2** |
| C4 | same | `pc_next` equals the next value of `pc`; `cpu_addr_next` equals the next `exmem_alu_result_addr` | U | low |
| C5 | same | `fwd_rs1`/`fwd_rs2` equal the youngest older write of `idex_rs1_a`/`idex_rs2_a` (one symbolic register) | U | medium |
| C6 | same | `load_use_hazard`: a load in EX never supplies a dependent instruction without a bubble | U | low |
| C7 | same | After `ex_flush` the wrong-path instruction never sets `exmem_valid`, `npu_start_pulse` or `mem_we` | U | low |
| C8 | same | WFI: `sleep_q && wake_pending` leads to `!sleep_stall`; no instruction lost over sleep | U + B liveness | medium |
| T1 | `csr` | Trap entry: `mepc == commit_pc`, MPIE = old MIE, MIE = 0, correct `mcause`; MRET restores MIE | U | low |
| T2 | `csr` | CSRRW/S/C change only the addressed register; read-only addresses never change state | U | low |
| T3 | `csr` + core | An interrupt is taken only with `irq_window`, and the squashed PC is the one saved | U | low |
| T4 | `control_unit` | Decode of all 2^17 opcode/funct inputs against a table: illegal, EBREAK, MRET, WFI | complete (combinational) | low; will fail, leads 7 and 8 |
| X1 | `axi4_interconnect` | At most one `Sx_AWVALID`/`Sx_ARVALID`; target equals `decode_addr`; map equals `MEMORY_MAP.md` | U | low |
| X2 | same | One response per request; `wr_active`/`w_open`/`rd_active` consistent; DECERR returns ARLEN + 1 beats (`err_rbeats`) | U | medium |
| X3 | `axi4_arbiter` | `S_AWVALID && !S_AWREADY` keeps `S_AWADDR` stable (same for AR) | U | low; **CEX, lead 4** |
| X4 | same | B and R beats go only to `wr_owner`/`rd_owner`; M0 waits a bounded time if M1..M3 are bounded | U / B | medium |
| D1 | `axi4_dma` | VALID and payload stable on AR, AW, W, including under `ctrl_soft_reset` | U | low; will fail, lead 6 |
| D2 | same | `M_WLAST` exactly on beat `M_AWLEN` + 1; needs `latched_length[7:0] == latched_config[7:0]` | U | low |
| D3 | same | FIFO: beats written equal beats read, no overflow (`fifo_wr_ptr`, `fifo_rd_ptr`), data order (one symbolic beat) | U | medium |
| D4 | same | No burst crosses 4 KB; `m_start_pulse` leads to `m_done_pulse` under a fair bus | U / B liveness | low / medium |
| L1 | `l1_dcache` | Never `way0_hit && way1_hit` | U | medium |
| L2 | same | A cacheable load returns the last value written to that address (one symbolic address, single master) | U, B first | high |
| L3 | same | One MMIO request gives one bus transfer; one `cpu_done` per request | U | low |
| L4 | same | A line becomes valid only after all beats arrived with `M_RRESP` OKAY | U | low; will fail, lead 9 |
| N1 | `axi4_npu_slave` | `cmd_count` equals pushes minus pops, never above depth; one `irq` per command | U | low |
| N2 | same | `e_state` returns to `E_IDLE` in a bounded number of cycles | B | low |
| N3 | `nrv_vmm_axil` | `state` reaches `S_DONE` for any configuration held stable; `S_PWAIT` always gets `cf_dv` | B, small `r_kt` | medium |
| N4 | same | EXIT, ESCALATE, ACCEPT, SKIP match the table in CONTRACTS.md section 3/5 (`bp_code`, `cf_exit`, `lvl`, `cf_min`) | U | low |
| N5 | `nrv_vmm_core` | Hi pass then lo pass gives the W8A8 accumulator, N = 4, one symbolic lane | U | medium to high (8x9-bit multiplier) |
| N6 | `nrv_requant_mc` | Same result as `nrv_requant` | U | high (32x32 multiplier; prove partial products as a lemma) |

### Can riscv-formal be attached to `cpu_core_pipeline`? Yes, after adding pipeline registers. No RVFI signal exists today.

| RVFI field | Today | Missing |
|---|---|---|
| `valid`, `order` | `memwb_valid`, `perf_instr` | Not one-to-one with instructions (lead 1); needs its own counter |
| `insn` | `ifid_instr` in ID only | Carry it through ID/EX, EX/MEM, MEM/WB |
| `trap`, `intr`, `halt` | `trap_take` in EX | A trapped instruction becomes `exmem_valid = 0` and never reaches WB; needs a trap-retire path and a first-in-handler flag |
| `pc_rdata`, `pc_wdata` | `idex_pc`; `ex_flush_target`, `idex_pc_plus4`, `trap_target` | Carry to WB; no single next-PC signal exists |
| `rs1/rs2_addr`, `rdata` | `idex_rs1_a`, `idex_rs2_a`, `fwd_rs1`, `fwd_rs2` | Carry to WB; force 0 when unused |
| `rd_addr`, `rd_wdata` | `memwb_rd_a`, `memwb_result`, `memwb_reg_write` | Only force 0 for x0 |
| `mem_*` | `exmem_alu_result_addr`, `mem_wstrb`, `mem_wdata_aligned`, `mem_rdata_w` | Read mask; carry to WB |
| CSR fields | `csr_rdata`, `next_csr_data` in `csr.v` | Port out |

Also needed: a model for `reg_file` (it writes on the falling edge, so it needs `clk2fflogic` or a write-through replacement), stubs for the caches, an
`ALTOPS` option in `mul_div_unit`. Expected failures (INFERENCE from the code): misaligned load/store and misaligned jump targets do not trap.
Needs `sby` and an SMT solver, which are not installed here.

## 5. Leads for Phase 1

1. **One load or store runs on the bus many times when a DIV/REM follows it** (`cpu_core_pipeline.v:156, 584, 675-684, 798`). While the divider stalls EX,
   EX/MEM keeps the finished instruction and `mem_txn_started` is already cleared, so the access starts again. VERIFIED on the real RTL in Icarus (ideal zero-wait bus):
   `sw` to MMIO then `div` gave **12 bus writes** instead of 1; `lw` then `div` gave 12 reads. Old and new RTL both. `mul` gave 1. Effect: repeated UART bytes, lost
   FIFO reads, repeated W1C. `minstret` over-counts too (42 against 10 for the same program with `mul`). Not verified: the count on the full SoC; how often GCC emits this pair.
2. **An interrupt taken while MRET is in EX jumps to the old `mepc` and leaves interrupts off** (`csr.v:107-109`: the target mux tests `mret_exec`, not `trap_take`).
   VERIFIED: reachable from reset in 6 steps (formal), and in Icarus the handler never ran, `mstatus` = 0x80, `mcause` = 0x8000000B. It needs MIE = 1 at MRET:
   not the normal SDK handler, but nested interrupts or an RTOS start by MRET.
3. **"Proved" is used for hardware that was only simulated** (section 1). A reviewer of P2 will ask for N5. Prove N5 or change the wording.
4. **The arbiter changes the address while VALID waits for READY** (`axi4_arbiter.v:204-209, 294-299`): a higher-priority master takes over. VERIFIED for AW with masters that obey
   A3.2.1: 3-step counterexample. AR has the same structure, not run. Not verified: whether any slave here latches an address before READY.
5. **The DMA's own FORMAL block is wrong** (`axi4_dma.v:495, 498, 501`). It omits `$past(VALID)`, so it fails in the first cycle of ARVALID. VERIFIED for ARADDR: 4-step counterexample in which the RTL behaves correctly.
6. **DMA soft reset drops ARVALID/AWVALID/WVALID without a handshake** (`axi4_dma.v:387-393`) and forgets an outstanding burst, which can block the arbiter (`rd_busy`). Read in code, not run. Prove with D1.
7. **EBREAK is decoded as ECALL** (`control_unit.v:202-203`, only funct7 is tested), so `mcause` = 11 instead of 3. Read in code. Prove with T4.
8. **Every SYSTEM word with funct7 = 0x18 and funct3 = 0 acts as MRET** (`control_unit.v:200`; the solver used 0x30000073). Reserved funct3/funct7 codes do not trap (documented in RTL_FIXES E2).
9. **Bus errors are ignored**: `M_RRESP` is an input of both caches and is never read (`l1_dcache.v:104`, `l1_icache.v:75`), so a DECERR refill is marked valid. The missing trap is documented; the caching of bad data is not.
10. **NPU v2 accepts configuration writes while busy** (`nrv_vmm_axil.v:623-635`). Lowering `r_kt` during a job makes `kt_next == r_kt` (`:446, :460`) miss, and the job runs until the 16-bit counter wraps. Read in code.
11. **DMA bursts are not checked against the 4 KB boundary** (`axi4_dma.v:359-361`). Read in code. Prove with D4.
12. **The 40,000-vector `DEC_PIPE` comparison cannot be repeated**: no bench for it in the tree (`asic/README.md:139`).
