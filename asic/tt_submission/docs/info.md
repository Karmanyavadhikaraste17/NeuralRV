<!---
NeuralRV TT slice datasheet page (Tiny Tapeout docs/info.md).
Images must be < 512 kB each and < 1 MB in total.
-->

## How it works

A 4x4 weight-stationary INT8 vector-matrix-multiply (VMM) slice of the NeuralRV
NPU v2.1 (`nrv_vmm_core`). Every processing element has a bit-split 9x4 + 9x4
multiplier, so the same array runs:

* **W8A8**: 4 output channels per pass;
* **W4A8**: two packed INT4 weights per byte, 8 output channels per pass;
* **bit-plane (BP) jobs**: an INT8 weight `w` in [-119, 119] is split into
  two signed 4-bit planes, `w = 16*hi + lo`. The *cheap pass* runs only the hi
  plane (products scaled by 16). The hardware then decides from the
  confidence margin and an energy level:
  * **EXIT**: the margin is at or above the threshold;
  * **ESCALATE**: the margin is low and the energy level is at least MIN_LEVEL, or `BP_FULL` is set;
  * **ACCEPT_CHEAP**: the margin is low and there is not enough energy to escalate;
  * **SKIP**: the energy level is below SKIP_LEVEL at the start, so no inference runs.

  An escalation runs only the **lo-plane MACs** and adds them to the **kept
  accumulators** (partial-sum reuse). The result is **bit-identical to W8A8**.

The energy level comes from one of two sources:
* a 16-bit register, written by the MCU (for example from an INA226 reading);
* two comparator pins, `uio[3:2]`, with 2-FF synchronisers.

Other features:
* Zero activations or weights are skipped with **operand isolation**: the
  multiplier inputs are frozen.
* Disabled rows, the idle control bank, the requantizer and the confidence
  unit are **clock-gated** with `sky130_fd_sc_hd__sdlclkp` cells.
* Datapath flip-flops have no reset (`DP_RESET=0`).
* The bit-split recombination is pipelined (`PIPE_RECOMB=1`).
* A bit-exact TFLite requantizer (int32 -> int8) and a top-1 / top-2 margin
  unit post-process the accumulators.
* Two 32-bit lane-op counters and four 8-bit decision counters support energy
  accounting.

The **BENCH** command streams up to 65535 back-to-back activation chunks from an
on-chip xorshift32 generator with programmable sparsity. It runs in any mode,
including the BP hi and lo passes, at full array throughput. This lets the
tile's supply current be measured per mode on real silicon.

## How to test

**Byte protocol.**
* **Write:** put a byte on `ui_in`, then raise `uio[0]` (WR) for at least 2
  clocks and lower it for at least 2 clocks.
* **Read:** command `01 a` sets the read address. `uo_out` shows the byte,
  and a rising edge on `uio[1]` (RD) moves to the next byte.
* **Wait:** `uio[4]` (BUSY) must be low before reading results.

The full command and read map is in the header of `src/tt_um_neuralrv_vmm.v`.

| command | bytes | meaning |
|---|---|---|
| `02 f` | CFG | f0 W4A8, f1 zero-skip, f2 confidence on raw INT32, f3 legacy escalate; ends a BP job |
| `03 m` / `04 z` / `05 n` | | row mask / activation zero point / number of outputs |
| `06` / `07` / `08` | | clear accumulators / clear counters / POST (requant + decision) |
| `09 lo hi` / `0A t` / `0B s0..s3` | | BENCH count / sparsity threshold / PRNG seed |
| `0C f` | BPCFG | f0 BP_FULL, f1 AUTO_ESC, f2 SKIP_EN, f3 level from pins |
| `0D l0 l1` / `0E l0 l1` | | ENERGY_LEVEL / SKIP_LEVEL (16 bit) |
| `0F` | BP_START | sample level, SKIP check, clear, enter the hi pass |
| `1r b0..b3` / `20 x0..x3` | | weight row r / activation chunk (one array pass) |
| `30..33 v0..v3` | POLICY | THRESH, BUDGET, MIN_LEVEL, ESC_COST |
| `40..45` | | requant BIAS, M0, SHIFT, YZP, ACT_MIN, ACT_MAX |

**Example: exit layer with 8 classes, K = 4·T, as a BP job.**
```
30 <thr32>  32 <min32>  0C 02  0D <level16>   threshold, MIN_LEVEL, AUTO_ESC, energy level
05 08  0F                                      8 outputs, BP_START
repeat T: 10..13 <hi-plane rows>, 20 <x chunk>  cheap pass (row r = channels 2r/2r+1)
08, wait BUSY=0                                 POST -> decision
01 29 + RD  -> DECISION {valid, phase, code}    0 EXIT, 1 ESCALATE, 2 ACCEPT, 3 SKIP
if ESCALATE: repeat T: 10..13 <lo-plane rows>, 20 <same x chunk>; 08
01 00 + 32 RD  ACC[0..7]  (== W8A8 accumulators after an escalation)
01 2C + RD     MARGIN, TOP1_IDX, TOP1, TOP2
```

**RP2040 MicroPython sketch** (TT demo board, `tt.ui_in`, `tt.uio_in`,
`tt.uo_out` as in the TT SDK):
```python
def wr(b):
    tt.ui_in.value = b; tt.uio_in[0] = 1; tt.uio_in[0] = 1; tt.uio_in[0] = 0; tt.uio_in[0] = 0
def rd(addr, n):
    wr(0x01); wr(addr); out = []
    for _ in range(n):
        out.append(int(tt.uo_out.value)); tt.uio_in[1] = 1; tt.uio_in[1] = 0
    return out
```
At a project clock of 10–50 MHz, MicroPython GPIO writes are much slower than
the 2-clock minimum strobe width.

**Energy measurement with BENCH.**
1. Load weights and select a mode (CFG, or `0C 01` + `0F` for a BP hi pass).
2. Run `09 ff ff` (65535 chunks) and measure the current of the 1.8 V core
   supply on the demo board during the burst.
3. Measure the idle current at the same clock.
4. Compute: `pJ/MAC = (P_burst − P_idle) / f_clk / MACs_per_cycle`, with
   16 MACs per cycle in W8A8 and 32 4-bit-weight MACs per cycle in W4A8 / BP.
   The lane-op counter at `0x40` gives the issued lane-ops.

`test/test.py` (cocotb) checks every job bit-exactly against a Python model.
That includes the escalated BP result against an independent W8A8 reference.

## External hardware

None is required. The RP2040 / RP2350 on the TT demo board drives the byte
protocol. Optionally, connect two comparator outputs (for example a supply or
energy-harvester window comparator) to `uio[2]` and `uio[3]` as the energy
level.

## Pin table

| pin | direction | function |
|---|---|---|
| `ui[7:0]` | in | command / payload byte |
| `uo[7:0]` | out | read byte at the read address |
| `uio[0]` | in | WR strobe |
| `uio[1]` | in | RD strobe |
| `uio[2]` | in | ELVL0 (energy level bit 0, synchronised) |
| `uio[3]` | in | ELVL1 (energy level bit 1, synchronised) |
| `uio[4]` | out | BUSY |
| `uio[5]` | out | DONE |
| `uio[6]` | out | EXIT (legacy margin flag, or BP decision EXIT) |
| `uio[7]` | out | ESCALATE (legacy, or BP decision ESCALATE) |
