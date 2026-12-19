# NeuralRV NPU v2 — confidence- and energy-adaptive VMM

This directory holds a small INT8 accelerator for always-on edge inference. It
does a **cheap pass first**: 4-bit weights (W4A8) and/or fewer active rows.
It moves up to **full W8A8 only when it has to**, which means the hardware
confidence margin is low *and* the energy budget register allows it. Zero
operands are **isolated**, so a skipped lane's multiplier inputs stay frozen.
Every action is counted in **activity counters**, so software (or a
paper) can account for energy.

Everything is plain Verilog-2005. It synthesises with yosys, passes
`verilator --lint-only -Wall` with no warnings, and is bit-exact to
`CONTRACTS.md`. Verification and the area/energy evidence are in
`sim/npu_v2/` (see `sim/npu_v2/RESULTS.md`).

```
            +----------------------------- nrv_vmm_axil ------------------------------+
 AXI4-Lite  | regs | WMEM (1 KB) | XMEM (1 KB) |     tile sequencer (FSM)            |
 ---------> |      +------+------+------+------+  x-chunk first -> tile skip if all 0 |
            |             |             |            -> load ENABLED rows only       |
            |             v             v            -> w_be masks lanes with x==zp  |
            |   +--------------- nrv_vmm_core (N x N, weight-stationary) ---------+  |
            |   | row r: N x {w reg, isolated x reg, 9x4 + 9x4 bit-split mult}    |  |
            |   |        2 shared adder trees -> acc_e (W8A8 / ch 2r), acc_o (2r+1) |  |
            |   | row_en -> clock-enable (FPGA) / ICG (NRV_ASIC) per row bank      |  |
            |   | counters: cycles, lane-ops issued, gated(zero), gated(row), modesw|  |
            |   +----------------------------------+------------------------------+  |
            |              y[0..2N-1] (int32)      v                                 |
            |   nrv_requant (3-stage, bit-exact MBQM) -> OUT8[c]                     |
            |   nrv_confidence (top1/top2/margin, threshold, budget) -> exit/escalate|
            |   escalate & AUTO_ESC -> re-run pass B in W8A8 (WBASE_B/ROW_EN_B/...)  |
            +--------------------------------------------------------------------------+
 nrv_vmm_cfu: the same arithmetic (SIMD MAC4 W8A8/W4A8 + isolation, weight buffer,
              requant, confidence, counters) as a CFU-Playground unit for VexRiscv.
```

## Files

| file | content |
|---|---|
| `nrv_vmm_core.v` | N×N weight-stationary array, modes, row mask, zero-skip, counters (`ADAPTIVE=0` builds the INT8-only baseline) |
| `nrv_vmm_row.v` | one array row: stationary weights, operand-isolation registers, bit-split multipliers, accumulators, optional ICG |
| `nrv_icg.v` | behavioural latch-based ICG cell, used only under `` `define NRV_ASIC `` |
| `nrv_requant.v` | 3-stage pipelined bias + SRDHM + RDBPOT + zero point + clamp (CONTRACTS §1) |
| `nrv_confidence.v` | streaming top-1/top-2/margin, exit flag, energy-budget escalation policy (CONTRACTS §3) |
| `nrv_sram_bw.v` | 1W1R synchronous byte-enable SRAM model (swap for a macro in ASIC) |
| `nrv_vmm_axil.v` | AXI4-Lite accelerator: SRAMs, sequencer, requant, confidence, auto-escalation |
| `nrv_axi4_to_axil.v` | AXI4 (bursts, IDs) to AXI4-Lite bridge |
| `nrv_vmm_axi4.v` | **drop-in for `axi4_npu_slave`**: same port list, bridge + AXI-Lite VMM |
| `nrv_vmm_cfu.v` | CFU-Playground interface (`cmd_*`/`rsp_*`) for VexRiscv |
| `nrv_cfu_top.v` | `module Cfu` naming shim required by the CFU-Playground / LiteX flow |
| `nrv_vmm_regs.h` | C header: register offsets, bits, CFU opcode macros |

## 1. Core (`nrv_vmm_core`)

**Function.** `y += W_tile[N×N] · (x_chunk − x_zp)`, streamed over K in chunks
of N. Accumulators are 32-bit and wrap around (`int32`). Weights are
symmetric (`w_zp = 0`). Activations are asymmetric INT8.

| parameter | meaning |
|---|---|
| `N` | 4 (default), 8 or 16 |
| `ADAPTIVE` | 1 = proposed core; 0 = baseline (W8A8 only, shared activation register, one 9×8 multiplier per PE, no gating) |
| `COUNTERS` | 1 = 32-bit activity counters present |

**Modes.**
* `mode_w4=0` **W8A8**: row *r* gives channel *r*. `y[r]` for `r<N`, and the upper N outputs read 0.
* `mode_w4=1` **W4A8**: each weight byte holds a packed pair, per CONTRACTS §2:
  `byte = (w[2r+1] & 0xF) << 4 | (w[2r] & 0xF)`. Row *r* produces channels
  `2r` (low nibble) → `y[2r]` and `2r+1` → `y[2r+1]`, so **2N outputs per pass**
  from the same weight traffic.
* **Bit-split lane multiplier.** Each lane has two 9×4 multipliers, `P_lo = xs·w[3:0]`
  and `P_hi = xs·w[7:4]`. The low nibble is **unsigned in W8A8** and **signed in
  W4A8**; that difference is a single AND gate on the 5th bit. W8A8 works because
  `w8 = s(w[7:4])·16 + u(w[3:0])`. The row sum is linear, so the same two adder
  trees give `(ΣP_hi << 4) + ΣP_lo` in W8A8, or two separate channels in W4A8.
  No multiplier and no tree is duplicated.

**Adaptive width.** `row_en[N-1:0]` disables rows. A disabled row loads no
register: its weights, operand-isolation registers and accumulators keep
their values. On FPGA this is done with clock enables. With
`` `define NRV_ASIC ``, the row bank runs on the output of an `nrv_icg` cell
whose enable is `w_we_row | (x_valid & row_en) | (v1 & ren1) | acc_clear`.

**Zero-skip with operand isolation.** `zskip_en=1` skips a lane when
`x == x_zp` (the real value is 0, e.g. after ReLU) or `w == 0`:
* the lane's activation register (`ar`) is **not reloaded**, so the
  multiplier input stays frozen;
* the lane's contribution is forced to 0 after the multiplier;
* the lane is counted as `macs_gated_zero`.

The weight operand is also frozen when the loader drops `w_be[j]` for
lanes whose next activation is zero. The AXI sequencer does this
automatically. Gate-level simulation showed this matters: if weights stream
every tile (batch-1 GEMV) and only the activation is held, the multipliers
still toggle (see RESULTS.md).

**Interface rules**
* Weight rows are written with `w_we/w_row/w_data/w_be`, one row per cycle.
  `w_we` must not be asserted in the same cycle as `x_valid`.
* `x_valid` in cycle *t* → accumulators are updated at the end of *t+1*. `busy = x_valid | v1`.
* `acc_clear` wins over an accumulation in flight.
* Counters, all 32-bit and wrapping. One *lane-op* is one activation of an
  8-bit lane multiplier, which is 1 MAC in W8A8 or 2 MACs in W4A8. For each
  `x_valid`: `issued + gated_zero + gated_row = N·N`.
  `cycles` counts busy cycles. `mode_switches` counts changes of `mode_w4`.

## 2. Requantizer (`nrv_requant`)

```
a = acc + bias (wrap) ; x = a << max(sh,0) (wrap)
s = SRDHM(x, M0)      ; m = RDBPOT(s, max(-sh,0))
q = clamp(y_zp + m, act_min, act_max)        (y_zp + m evaluated in 33 bits)
```
* Stages: S1 bias add + left shift; S2 32×32 signed multiply + nudge
  (INT32_MIN·INT32_MIN saturation flag); S3 truncating /2³¹, RDBPOT, zero
  point, clamp.
* Throughput is 1 per cycle with a latency of 3. A `TAG` field travels with
  each value.
* The 6-bit shift covers [-32, 31], which is wider than the contract range
  [-31, 30].
* Verified bit-exact against the Python model for random values, INT32_MIN/MAX,
  `M0` corner cases, shifts −32…31, and degenerate clamps.

## 3. Confidence + energy policy (`nrv_confidence`)

Values (INT32 or sign-extended INT8) stream in one per cycle. `in_last` closes
the vector.
* `top1` = maximum, using the **first** index on ties. `top2` = second largest,
  and equal values are allowed, giving margin 0. A 1-element vector uses
  `top2 = INT32_MIN`.
* `margin = top1 − top2`, unsigned 32-bit and exact.
* `exit = margin ≥ THRESHOLD`.
* `escalate = !exit & esc_en & (BUDGET ≥ MIN_LEVEL)`. On escalation,
  `BUDGET ← max(0, BUDGET − ESC_COST)`. Software refills BUDGET, for example
  from a battery or energy-harvester monitor; a software write wins over the
  decrement in the same cycle.

## 4. AXI4-Lite accelerator (`nrv_vmm_axil`)

### Address window
`MEMWIN = max(1 KB, WMEM_BYTES, XMEM_BYTES)`. With the defaults the window is **4 KB**:

| offset | region |
|---|---|
| `0x000–0x3FF` | registers |
| `0x400–0x7FF` | WMEM (32-bit R/W, WSTRB honoured) |
| `0x800–0xBFF` | XMEM (32-bit R/W, WSTRB honoured) |
| `0xC00–0xFFF` | reserved (reads 0) |

The memory word is N bytes, so for N=8 one word is two 32-bit AXI words.
* `XMEM[XBASE + kt]` byte *j* = `x[kt·N + j]`.
* `WMEM[WBASE + kt·N + r]` byte *j* = `W[r][kt·N + j]` in W8A8, or
  `pack(W[2r][k], W[2r+1][k])` in W4A8.

SRAM accesses from AXI stall (READY held low) while the sequencer is
busy. Register accesses never stall. Register writes ignore WSTRB.

### Register map (byte offsets)

| off | name | access | description |
|---|---|---|---|
| 0x000 | ID | RO | `0x4E525632` ("NRV2") |
| 0x004 | INFO | RO | `{N[31:24], WMEM words[23:12], XMEM words[11:0]}` |
| 0x008 | CTRL | RW | b0 START (W1, ignored while busy), b1 CLEAR_ACC, b2 MODE_W4, b3 ZSKIP, b4 AUTO_ESC, b5 CONF_SRC (0 = INT8 outputs, 1 = INT32 acc), b6 IRQ_EN, b7 POST (requant + confidence after the pass), b8 CNT_CLEAR (W1) |
| 0x00C | STATUS | R/W1C | b0 BUSY, b1 DONE (W1C), b2 EXIT, b3 ESCALATE (last decision), b4 ESCALATED (pass B ran), b5 current MODE_W4, b6 PASS_B |
| 0x010 | ROW_EN_A | RW | row mask, pass A (reset: all 1) |
| 0x014 | KT | RW | number of K-chunks (K/N) |
| 0x018 | WBASE_A | RW | WMEM word base, pass A |
| 0x01C | WBASE_B | RW | WMEM word base, escalated W8A8 pass B |
| 0x020 | XBASE | RW | XMEM word base |
| 0x024 | NOUT_A | RW | outputs post-processed in pass A (≤ 2N) |
| 0x028 | XZP | RW | activation zero point (signed 8) |
| 0x02C | YZP | RW | output zero point |
| 0x030 / 0x034 | ACT_MIN / ACT_MAX | RW | clamp (reset −128 / 127) |
| 0x038 | ROW_EN_B | RW | row mask, pass B |
| 0x03C | NOUT_B | RW | outputs in pass B (≤ N meaningful) |
| 0x040 | THRESH | RW | confidence threshold (margin units) |
| 0x044 | BUDGET | RW | energy-budget level (auto-decremented on escalation) |
| 0x048 | MIN_LEVEL | RW | minimum budget for escalation |
| 0x04C | ESC_COST | RW | budget cost of one escalation |
| 0x050 | MARGIN | RO | last margin |
| 0x054 | TOP1_IDX | RO | last top-1 index |
| 0x058 / 0x05C | TOP1_VAL / TOP2_VAL | RO | last top-1 / top-2 values |
| 0x060 | CONF_PUSH | WO | push a value into the confidence unit (software-fed mode, idle only) |
| 0x064 | CONF_PUSH_LAST | WO | push the last value and decide (esc_en = 1) |
| 0x068 / 0x06C | POFF_A / POFF_B | RW | per-channel parameter-table offset for pass A / B (`idx = (c + POFF) mod 2N`) |
| 0x080 | CNT_SEQ_CYC | RO | cycles the sequencer was busy (all wrapper/core counters clear with CTRL.b8) |
| 0x084 | CNT_CORE_CYC | RO | core busy cycles |
| 0x088 | CNT_MACS | RO | lane-ops issued |
| 0x08C | CNT_GZERO | RO | lane-ops gated by zero-skip |
| 0x090 | CNT_GROW | RO | lane-ops gated by the row mask |
| 0x094 | CNT_MODESW | RO | W8A8↔W4A8 switches |
| 0x098 | CNT_WREADS | RO | WMEM word reads |
| 0x09C | CNT_XREADS | RO | XMEM word reads |
| 0x0A0 | CNT_TSKIP | RO | whole tiles skipped (all-zero activation chunk) |
| 0x0A4 | CNT_ESCAL | RO | escalation decisions |
| 0x0A8 | CNT_DEC | RO | confidence decisions |
| 0x100+4c | ACC[c] | RO | `y[c]` (int32), view depends on the current mode |
| 0x180+4c | OUT8[c] | RO | requantized output (sign-extended) |
| 0x200+4c | BIAS[c] | RW | per-channel bias (int32), c < 2N |
| 0x280+4c | M0[c] | RW | per-channel Q31 multiplier (reset 2³⁰) |
| 0x300+4c | SHIFT[c] | RW | per-channel shift (signed 6-bit) |

`irq = STATUS.DONE & CTRL.IRQ_EN` (level).

### Sequencer and timing
For each `kt`:
1. Read the x word. If `ZSKIP` is set and all bytes equal `x_zp`, **skip the
   whole tile**; that costs 2 cycles and no weight reads.
2. Otherwise, read **only the enabled rows** of the weight tile, one per
   cycle, with `w_be` masking the zero-activation lanes.
3. Push x.

A non-skipped tile costs `rows_enabled + 3` cycles. Post-processing costs
about `NOUT + 5` cycles. Pass B (auto-escalation) forces W8A8 and uses
`WBASE_B / ROW_EN_B / NOUT_B / POFF_B`. Pass B never escalates again.

Typical use for a C ≤ N class exit layer:
* pass A = W4A8 on `ceil(C/2)` rows (both width and precision reduced);
* pass B = W8A8 on C rows.
* When `C > N`, software tiles the output channels. Software can then feed
  all logits to `CONF_PUSH` and decide in software, or decide with
  `STATUS.ESCALATE`.

### Minimal C driver sequence
```c
#include "nrv_vmm_regs.h"
// weights/activations already copied to NRV_VMM_WMEM / NRV_VMM_XMEM
NRV_VMM_REG(NRV_KT) = K / 4;   NRV_VMM_REG(NRV_XZP) = (uint8_t)x_zp;
NRV_VMM_REG(NRV_WBASE_A) = w4_base;  NRV_VMM_REG(NRV_ROWEN_A) = 0x3;  NRV_VMM_REG(NRV_NOUT_A) = 4;
NRV_VMM_REG(NRV_WBASE_B) = w8_base;  NRV_VMM_REG(NRV_ROWEN_B) = 0xF;  NRV_VMM_REG(NRV_NOUT_B) = 4;
NRV_VMM_REG(NRV_POFF_A) = 0;         NRV_VMM_REG(NRV_POFF_B) = 4;   // param tables: A at 0..3, B at 4..7
NRV_VMM_REG(NRV_THRESH) = 12; NRV_VMM_REG(NRV_BUDGET) = budget_from_battery();
NRV_VMM_REG(NRV_MIN_LEVEL) = 10; NRV_VMM_REG(NRV_ESC_COST) = 1;
NRV_VMM_REG(NRV_CTRL) = NRV_CTRL_START | NRV_CTRL_CLEAR_ACC | NRV_CTRL_MODE_W4 | NRV_CTRL_ZSKIP
                      | NRV_CTRL_AUTO_ESC | NRV_CTRL_POST;
while (!(NRV_VMM_REG(NRV_STATUS) & NRV_ST_DONE)) { /* or WFI on irq */ }
int cls = NRV_VMM_REG(NRV_TOP1_IDX);
NRV_VMM_REG(NRV_STATUS) = NRV_ST_DONE;   // W1C
```

## 5. CFU (`nrv_vmm_cfu`, VexRiscv CfuPlugin)

* Ports follow CFU-Playground: `cmd_valid/cmd_ready`,
  `cmd_payload_function_id[9:0] = {funct7, funct3}`,
  `cmd_payload_inputs_0/1`, `rsp_valid/rsp_ready`, `rsp_payload_outputs_0`,
  `clk`, and an **active-high** `reset`.
* One command is in flight at a time: `cmd_ready = !busy`.
* Side effects happen when the response is consumed.
* Latency is 1 cycle for most ops, 4 cycles for REQUANT and 2 cycles for
  CONF-push-last.
* Activations `x` are 4 packed INT8 values in `in0`. Zero-skip with operand
  isolation is **on after reset**.

| funct3 | funct7 | name | operation (→ result) |
|---|---|---|---|
| 0 | b0=clr | MAC4 | `acc0 = (clr?0:acc0) + Σⱼ (x_j − x_zp)·w_j`, w = 4×INT8 in `in1` → acc0 |
| 1 | b0=clr | MAC4_W4 | `acc0 += Σ (x−zp)·lo_nib(in1_j)`, `acc1 += Σ (x−zp)·hi_nib(in1_j)` (clr clears both) → acc0 |
| 2 | b0=clr, b1=W4 | MAC4_BUF | as above, but the weight word is `WBUF[wptr++]` (weight-stationary reuse, no weight traffic on the CPU) → acc0 |
| 3 | 0/1/2/3 | WBUF | 0: `WBUF[in0]=in1`; 1: `wptr=in0`; 2: → `WBUF[in0]`; 3: → wptr |
| 4 | 0/1 | CSR | → acc0 / acc1 |
| 4 | 2 | | `acc0=in0, acc1=in1` |
| 4 | 3 | | `x_zp = in0[7:0]` |
| 4 | 4 | | `M0 = in0, shift = in1[5:0]` |
| 4 | 5 | | `{act_max, act_min, y_zp} = in0[23:0]` |
| 4 | 6 | | → counter `in0`: 0 lane-ops, 1 gated, 2 busy cycles, 3 W8↔W4 switches, 4 commands, 5 decisions, 6 escalations |
| 4 | 7 | | clear counters |
| 4 | 8 / 9 | | write / read policy reg `in0` (0 THRESH, 1 BUDGET, 2 MIN_LEVEL, 3 ESC_COST) |
| 4 | 10 | | zero-skip enable = `in0[0]` |
| 4 | 11 / 12 | | → top1 / top2 value of the last decision |
| 5 | – | REQUANT | → `requant(acc=in0, bias=in1)` using the stored M0/shift/zp/clamp (bit-exact) |
| 6 | 0 / 1 / 2 | CONF | 0: push `in0`; 1: push the last value → margin; 2: → `{exit[31], escalate[30], top1_idx[15:0]}` |
| 7 | – | ID | → `0x4E524346` ("NRCF") |

C macros for every op (`.insn r CUSTOM_0, …`) are in `nrv_vmm_regs.h`. An
INT8 dot product of length K takes K/4 CFU instructions:
`cfu_mac4_first(x0,w0); for(...) cfu_mac4(x,w);`

## 6. SoC integration

### (A) Recommended: replace the legacy NPU in slot 4

The crossbar slot is 4, `0x8000_3000–0x8000_3FFF`, 4 KB. That is exactly
the default window, so **`axi4_interconnect.v` does not change**.

1. Add the RTL files to the SoC file lists (sim scripts, FPGA project):
   `rtl/npu_v2/{nrv_vmm_axi4,nrv_axi4_to_axil,nrv_vmm_axil,nrv_vmm_core,nrv_vmm_row,nrv_icg,nrv_requant,nrv_confidence,nrv_sram_bw}.v`
2. In `rtl/soc_top_pipeline.v`, keep every connection of the `u_npu`
   instance and only switch the module name behind a define:
   ```verilog
   `ifdef NRV_NPU_V2
       nrv_vmm_axi4      #(.ID_WIDTH(ID_WIDTH)) u_npu (   /* identical port connections */
   `else
       axi4_npu_slave    #(.ID_WIDTH(ID_WIDTH)) u_npu (
   `endif
           .clk(clk), .rst_n(rst_n), .S_AWID(S4_AWID), ... , .irq(npu_irq));
   ```
3. Firmware: use `nrv_vmm_regs.h` (`NRV_VMM_BASE = 0x80003000`). The legacy
   `sw/npu_driver.*` register layout is **not** compatible.

### (B) Keep both NPUs for A/B comparison on the same SoC

Add a slave 13 at **`0x8000_5000–0x8000_5FFF`**:
* in `decode_addr()`, add
  `else if (addr >= 32'h8000_5000 && addr <= 32'h8000_5FFF) decode_addr = 4'd13;`;
* add an `S13_*` port bundle and the 13th entries of the AW/W/B/AR/R muxes,
  copying slave 12.

This is more invasive, because the crossbar muxes are written by hand. It is
worth doing for a paper-style comparison of the old and new NPU on the same
SoC. Compile firmware with `-DNRV_VMM_BASE=0x80005000u`.

### (C) VexRiscv / LiteX (CFU)

* Add `nrv_cfu_top.v` (`module Cfu`), `nrv_vmm_cfu.v`, `nrv_requant.v` and
  `nrv_confidence.v` as the CFU sources. Use a CPU variant with the
  `CfuPlugin`, for example LiteX `--cpu-type vexriscv --cpu-variant full+cfu`
  with the CFU file list.
* The opcode is custom-0 (0x0B), R-type.

## 7. Design choices and known limitations

* **Clocking.** FPGA builds use only clock enables. `NRV_ASIC` replaces them
  with per-row ICG cells. `nrv_icg` is behavioural, so map it to the library
  cell (e.g. `sky130_fd_sc_hd__dlclkp`) before STA.
* **Batch-1 GEMV is weight-bandwidth bound.** Weights have no reuse across
  activations, so the array is idle while a tile's rows are loaded
  (`rows + 3` cycles per tile). The design keeps weights *stationary across
  the activation chunks presented between loads*. The CFU `MAC4_BUF` reuses
  weights across many activations, for example for convolution windows. A
  double-buffered weight tile is future work.
* **Hardware auto-escalation** re-runs **one** W8A8 pass, so it covers exit
  layers with C ≤ N (N=4: 4 classes; N=8: 8 classes). Larger layers escalate
  under software control.
* **NOUT / POFF** are the caller's responsibility. In W8A8 only `y[0..N-1]`
  are meaningful.
* The 1 KB memories are small (1024 INT8 / 2048 INT4 weights). Use the
  `WMEM_BYTES / XMEM_BYTES` parameters (any power of two). The window grows
  to 4·max(…), which then needs a larger crossbar slot.
* The SRAM model initialises to 0 for simulation and FPGA. An ASIC macro
  does not.
* `nrv_axi4_to_axil` handles 32-bit beats only and treats WRAP as INCR. One
  outstanding transaction per direction.
