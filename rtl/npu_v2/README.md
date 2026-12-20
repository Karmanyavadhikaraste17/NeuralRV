# NeuralRV NPU v2.1 — confidence- and energy-adaptive VMM with bit-plane escalation

> **v2.1 (Dec 2026) in one paragraph.** INT8 weights in [-119, 119] are stored as two
> signed 4-bit bit-planes (`w = 16·hi + lo`, CONTRACTS.md §5; same 8 bits/weight, no
> second copy). A **cheap pass** runs only the hi plane through the existing 9×4
> bit-split multipliers (products ×16), requantizes with the INT8 layer's own M0/shift
> and measures the confidence margin. The hardware then decides **EXIT / ESCALATE /
> ACCEPT_CHEAP / SKIP** from the margin and an energy level (register written by
> firmware from an ADC/INA226 reading, or the `energy_level_in` port). **ESCALATE adds
> only the lo-plane MACs on top of the kept hi partial sums** (in the core accumulators,
> or in a small accumulator RAM when the layer has more than 2N outputs). The escalated
> result is **bit-identical to W8A8** (proved exhaustively per product and on >10⁴
> random layers, checked on the RTL). v2.1 also adds a pipeline stage before the
> bit-split recombination (`PIPE_RECOMB`), reset-less datapath flops (`DP_RESET=0`),
> runtime/compile-time optional clock-gated counters and idle clock gating of the
> requantizer/confidence unit/config bank. All v2.0 registers, bits and CFU opcodes keep
> their meaning. Evidence: `sim/npu_v2/RESULTS_v2_1.md`.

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
| `nrv_vmm_core.v` | N×N weight-stationary array, modes (W8A8 / W4A8 / BP-hi ×16), row mask, zero-skip, optional pipeline, counters (`ADAPTIVE=0` builds the INT8-only baseline) |
| `nrv_vmm_row.v` | one array row: stationary weights, operand-isolation registers, bit-split multipliers, accumulators, optional ICG |
| `nrv_icg.v` | behavioural latch-based ICG cell, used only under `` `define NRV_ASIC `` |
| `nrv_requant.v` | 3-stage pipelined bias + SRDHM + RDBPOT + zero point + clamp (CONTRACTS §1) |
| `nrv_confidence.v` | streaming top-1/top-2/margin, exit flag, energy-budget escalation policy (CONTRACTS §3) |
| `nrv_sram_bw.v` | 1W1R synchronous byte-enable SRAM model (swap for a macro in ASIC) |
| `nrv_vmm_axil.v` | AXI4-Lite accelerator: SRAMs, sequencer, requant, confidence, legacy auto-escalation, **v2.1 bit-plane job flow + policy + ACCRAM** |
| `nrv_axi4_to_axil.v` | AXI4 (bursts, IDs) to AXI4-Lite bridge |
| `nrv_vmm_axi4.v` | **drop-in for `axi4_npu_slave`**: same port list, bridge + AXI-Lite VMM (`energy_level_in` tied to 0) |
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
| `COUNTERS` | 1 = 32-bit activity counters present (runtime freeze with `cnt_en=0`, ICG-gated under `NRV_ASIC`) |
| `PIPE_RECOMB` | 1 (v2.1 default) = register the two tree sums before the bit-split recombination + 32-bit accumulate (baseline: register the tree sum). Latency +1 cycle |
| `DP_RESET` | 0 (v2.1 default) = no reset on datapath registers that are only read under a reset valid/active bit (operand-isolation activations, weights, pipeline sums); 1 = v2.0 style. With 0, every weight lane that can be activated must be written once after reset (the AXI sequencer always does) |

**Modes.**
* `mode_w4=0` **W8A8**: row *r* gives channel *r*. `y[r]` for `r<N`, and the upper N outputs read 0.
* `mode_w4=1` **W4A8**: each weight byte holds a packed pair, per CONTRACTS §2:
  `byte = (w[2r+1] & 0xF) << 4 | (w[2r] & 0xF)`. Row *r* produces channels
  `2r` (low nibble) → `y[2r]` and `2r+1` → `y[2r+1]`, so **2N outputs per pass**
  from the same weight traffic.
* `mode_w4=1, bp_hi=1` **BP hi pass** (v2.1): same packed nibble format, holding the hi
  bit-plane of channels 2r / 2r+1; both channel sums are scaled by 16 before
  accumulation (`acc += 16·Σ hi·x`). A following `mode_w4=1, bp_hi=0` pass **without
  `acc_clear`** adds the lo plane: `acc = 16·acc_hi + acc_lo` = the exact W8A8 accumulator.
  New ports: `bp_hi`, `cnt_en`, `lane_ops[9:0]` (popcount of the computing lanes of the
  current `x_valid`, used by the wrapper's 4-bit-MAC counters).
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
* `x_valid` in cycle *t* → accumulators are updated at the end of *t+1* (`PIPE_RECOMB=0`)
  or *t+2* (`PIPE_RECOMB=1`). `busy = x_valid | v1 (| v2)`.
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
| 0x008 | CTRL | RW | b0 START (W1, ignored while busy), b1 CLEAR_ACC, b2 MODE_W4, b3 ZSKIP, b4 AUTO_ESC, b5 CONF_SRC (0 = INT8 outputs, 1 = INT32 acc), b6 IRQ_EN, b7 POST (requant + confidence after the pass), b8 CNT_CLEAR (W1); **v2.1:** b9 BP (bit-plane job), b10 BP_FULL (always escalate → exact W8A8), b11 SKIP_EN, b12 LVL_SRC (1 = `energy_level_in` port), b13 CNT_OFF (freeze + clock-gate all counters) |
| 0x00C | STATUS | R/W1C | b0 BUSY, b1 DONE (W1C), b2 EXIT, b3 ESCALATE (last conf-unit decision; legacy cascade only, 0 in BP jobs), b4 ESCALATED (pass B / BP lo pass ran), b5 current MODE_W4, b6 PASS_B; **v2.1:** b7 BP job, b8 BP job escalated |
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
| 0x068 / 0x06C | POFF_A / POFF_B | RW | per-channel parameter-table offset for pass A / B (`idx = (c + POFF) mod 2N`; BP jobs: `idx = (c + POFF_A) mod PD`) |
| 0x070 | ENERGY_LEVEL | RW | **v2.1** [15:0] energy level written by firmware (ADC / INA226 reading, any monotonic unit) |
| 0x074 | SKIP_LEVEL | RW | **v2.1** [15:0] SKIP threshold (`CTRL.SKIP_EN` and level < SKIP_LEVEL → no inference) |
| 0x078 | DECISION | RO | **v2.1** [1:0] code 0 EXIT / 1 ESCALATE / 2 ACCEPT_CHEAP / 3 SKIP, [8] valid (cleared at BP START), [31:16] effective level now |
| 0x07C | FEATURES | RO | **v2.1** `{8'h21, 2'b0, PD[5:0], 12'b0, DP_RESET, COUNTERS, PIPE_RECOMB, BP=1}` |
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
| 0x0AC | CNT_MACS_HI | RO | **v2.1** 4-bit MACs issued in BP hi-plane passes (2 per lane-op) |
| 0x0B0 | CNT_MACS_LO | RO | **v2.1** 4-bit MACs issued in BP lo-plane (escalation) passes |
| 0x0B4 / 0x0B8 / 0x0BC / 0x0C0 | CNT_BP_ESC / _EXIT / _ACCEPT / _SKIP | RO | **v2.1** BP decisions by type |
| 0x100+4c | ACC[c] | RO | `y[c]` (int32), view depends on the current mode; **after a BP job: ACCRAM[c]** (final raw accumulator: 16·acc_hi, or 16·acc_hi + acc_lo if escalated; no bias), c < PD |
| 0x180+4c | OUT8[c] | RO | requantized output (sign-extended), c < PD |
| 0x200+4c | BIAS[c] | RW | per-channel bias (int32), c < PD = max(2N, MAXOUT) (v2.0: 2N) |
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

### v2.1 bit-plane (BP) job — partial-sum-reuse escalation

Parameters of `nrv_vmm_axil` (and `nrv_vmm_axi4`): `MAXOUT` (default 16, power of two
≤ 32), `COUNTERS` (1), `PIPE_RECOMB` (1), `DP_RESET` (0). `PD = max(2N, MAXOUT)` is the
depth of the per-channel tables, OUT8 and the accumulator RAM, i.e. the largest BP layer
(C ≤ PD) handled in one job; the register windows hold 32 entries, so PD ≤ 32. Larger
layers: split the outputs into jobs of ≤ PD channels in software (each job decides on its
own channels) or feed the logits to `CONF_PUSH`.

**Memory layout** (C outputs, T = ceil(C / 2N) output tiles, KT = K / N chunks):
`WMEM[WBASE_A + (t·KT + kt)·N + r]` byte *j* = `pack(hi[2N·t + 2r][kt·N + j], hi[2N·t + 2r + 1][kt·N + j])`
(CONTRACTS §2 nibble packing, low nibble = even channel); the lo plane identically at
`WBASE_B`. Activations as before at `XBASE`. Channels ≥ C in the last row/tile are
don't-care (never post-processed); rows not needed by the last tile are not read.

**Flow** (`CTRL.BP = 1`, `NOUT_A = C`):
1. `level = CTRL.LVL_SRC ? energy_level_in : ENERGY_LEVEL` (sampled with the START write).
   `SKIP_EN & level < SKIP_LEVEL` → DECISION = SKIP, DONE; no SRAM read, no MAC.
2. **Cheap pass**, every tile: clear, hi plane through the core with ×16, rows auto-masked;
   post-processing of the tile's channels: `ACCRAM[c] = acc`, `OUT8[c] = requant(acc, BIAS/M0/SHIFT[(c+POFF_A) mod PD])`,
   value (OUT8 or acc per `CONF_SRC`) → confidence unit; channel C−1 closes the vector.
3. **Decision**: `BP_FULL` → ESCALATE; `margin ≥ THRESH` → EXIT; `AUTO_ESC & level ≥ MIN_LEVEL` → ESCALATE;
   else ACCEPT_CHEAP. The legacy BUDGET/ESC_COST token bucket is **not** used by BP jobs.
4. **ESCALATE**: lo plane from `WBASE_B`, accumulated on top of the kept partial sums —
   T = 1: in the core accumulators (no clear); T > 1: core cleared per tile and
   `ACCRAM[c]` added in post-processing. Requant + confidence run again, so OUT8,
   TOP1/MARGIN and ACC hold the **exact W8A8** layer result.

Cycle cost per tile pass: as a legacy W4A8 pass with ⌈nt/2⌉ rows (`rows + 3` cycles per
non-skipped chunk, +1 drain cycle with `PIPE_RECOMB`) plus about `nt + 5` post cycles.

**Programming sequence (C ≤ PD, here a 12-class exit layer on N=4, two tiles):**
```c
#include "nrv_vmm_regs.h"
// hi planes at word 0, lo planes at word hi_words (written once, same 8 bits/weight)
NRV_VMM_REG(NRV_KT) = K / 4;            NRV_VMM_REG(NRV_XZP) = (uint8_t)x_zp;
NRV_VMM_REG(NRV_WBASE_A) = 0;           NRV_VMM_REG(NRV_WBASE_B) = hi_words;
NRV_VMM_REG(NRV_NOUT_A) = 12;           NRV_VMM_REG(NRV_POFF_A) = 0;   // BIAS/M0/SHIFT[0..11] = INT8 layer params
NRV_VMM_REG(NRV_THRESH) = 12;           NRV_VMM_REG(NRV_MIN_LEVEL) = 300;
NRV_VMM_REG(NRV_SKIP_LEVEL) = 100;
NRV_VMM_REG(NRV_ENERGY_LEVEL) = ina226_bus_mV() / 10;   // or CTRL.LVL_SRC + energy_level_in
NRV_VMM_REG(NRV_CTRL) = NRV_CTRL_START | NRV_CTRL_BP | NRV_CTRL_ZSKIP | NRV_CTRL_AUTO_ESC
                      | NRV_CTRL_SKIP_EN;
while (!(NRV_VMM_REG(NRV_STATUS) & NRV_ST_DONE)) { /* or WFI on irq */ }
uint32_t d = NRV_VMM_REG(NRV_DECISION) & 3;            // EXIT / ESCALATE / ACCEPT / SKIP
int cls = (d == NRV_DEC_SKIP) ? -1 : (int)NRV_VMM_REG(NRV_TOP1_IDX);
NRV_VMM_REG(NRV_STATUS) = NRV_ST_DONE;
```
Hidden layers that must be exact: `NRV_CTRL_BP | NRV_CTRL_BP_FULL` (two INT4 passes = same
lane-op count and weight bytes as one W8A8 pass). Cheap-only hidden layers: `THRESH = 0`.
**Accuracy caveat:** partial sums can only be reused for a layer whose *inputs* did not
change; escalating an early layer changes all later layers' inputs, which then need a
full (BP_FULL) recompute. The intended use is a W8A8 (or BP_FULL) backbone with a BP exit
layer, or per-layer decisions on exact inputs.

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
| 4 | 6 | | → counter `in0[3:0]`: 0 lane-ops, 1 gated, 2 busy cycles, 3 W8↔W4 switches, 4 commands, 5 decisions, 6 escalations; **v2.1:** 7 BP-hi lane-ops, 8 EXIT, 9 ESCALATE, 10 ACCEPT, 11 SKIP decisions |
| 4 | 7 | | clear counters |
| 4 | 8 / 9 | | write / read policy reg `in0` (0 THRESH, 1 BUDGET, 2 MIN_LEVEL, 3 ESC_COST) |
| 4 | 10 | | zero-skip enable = `in0[0]` |
| 4 | 11 / 12 | | → top1 / top2 value of the last decision |
| 5 | – | REQUANT | → `requant(acc=in0, bias=in1)` using the stored M0/shift/zp/clamp (bit-exact) |
| 6 | 0 / 1 / 2 | CONF | 0: push `in0`; 1: push the last value → margin; 2: → `{exit[31], escalate[30], top1_idx[15:0]}` |
| 7 | 0 / 1 | ID | 0: → `0x4E524346` ("NRCF"); 1: → `0x21000001` (v2.1, BP ops) |
| 1 | b1=S16 | MAC4_BPHI | **v2.1**: W4 MAC with both products ×16 (hi plane); then MAC4_W4 without clear adds the lo plane → acc0/acc1 = exact INT8 dots of channels 2p/2p+1 |
| 2 | b2=S16 (with b1=W4) | MAC4_BUF_BPHI | **v2.1**: same from WBUF |
| 4 | 13 | | **v2.1** `energy_level = in0[15:0], skip_level = in1[15:0]` (returns the previous `{skip, level}`) |
| 4 | 14 | | **v2.1** → 1 if `level < skip_level` (SKIP; counted) |
| 4 | 15 | | **v2.1** → decision from the last CONF decision: `in0[0]` force → 1 ESCALATE; exit → 0 EXIT; `in0[1]` auto & `level ≥ MIN_LEVEL` → 1; else 2 ACCEPT_CHEAP (counted) |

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
  `nrv_confidence.v` as the CFU sources (plus `nrv_icg.v` when building with `NRV_ASIC`). Use a CPU variant with the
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
* **Legacy hardware auto-escalation** re-runs **one** W8A8 pass, so it covers exit
  layers with C ≤ N. **v2.1 BP jobs** cover C ≤ PD (default 16; MAXOUT up to 32) with
  tiling and the accumulator RAM; larger layers are split by software.
* **ACCRAM / tables** are flip-flop arrays (PD × 32 b ACCRAM without reset; tables with
  reset). On an FPGA they are LUT/FF, not block RAM (≤ 32 entries). `MAXOUT=8` (N=4)
  removes the extra entries when only single-tile BP layers are needed.
* **COUNTERS=0** now synthesises with yosys (the v2.0 hold-at-zero block had no reset
  branch and yosys rejected it).
* **NOUT / POFF** are the caller's responsibility. In W8A8 only `y[0..N-1]`
  are meaningful.
* The 1 KB memories are small (1024 INT8 / 2048 INT4 weights). Use the
  `WMEM_BYTES / XMEM_BYTES` parameters (any power of two). The window grows
  to 4·max(…), which then needs a larger crossbar slot.
* The SRAM model initialises to 0 for simulation and FPGA. An ASIC macro
  does not.
* `nrv_axi4_to_axil` handles 32-bit beats only and treats WRAP as INCR. One
  outstanding transaction per direction.
