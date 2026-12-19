## How it works

A 4x4 weight-stationary INT8 vector-matrix-multiply array from the NeuralRV
NPU v2 (`nrv_vmm_core`). Each processing element uses a bit-split 9x4 + 9x4
multiplier, so the same hardware runs **W8A8** (4 output channels per pass) or
**W4A8** (two packed INT4 weights per byte, 8 output channels per pass).
Zero-valued activations or weights are skipped with **operand isolation**
(multiplier inputs frozen), disabled rows are **clock-gated** with
`sky130_fd_sc_hd__sdlclkp` cells, and five 32-bit **activity counters** count
busy cycles, issued lane-ops, zero-gated lane-ops, row-gated lane-ops and
precision switches. A bit-exact TFLite requantizer (int32 -> int8) and a
**confidence unit** (top-1 / top-2 margin, threshold, energy-budget
escalation policy) post-process the accumulators; the decision is visible on
`uio[6]` (EXIT) and `uio[7]` (ESCALATE).

A `BENCH` command streams up to 65535 back-to-back activation chunks from an
on-chip xorshift32 generator with programmable sparsity. It runs at full
array throughput, so the supply current of the tile can be measured for
W8A8 / W4A8 and 0 / 50 / 80 % sparsity on real silicon.

## How to test

Byte protocol: put a byte on `ui_in`, raise `uio[0]` (WR) for >= 2 clocks,
lower it for >= 2 clocks. Read: command `01 a` sets the read address,
`uo_out` shows the byte, and a rising edge on `uio[1]` (RD) moves to the next
byte. The full command / read map is in the header of `src/tt_um_neuralrv_vmm.v`.

Example (W8A8, 4x4 weights `W`, activations `x`):
```
02 02            CFG: W8A8, zero-skip on
06               clear accumulators
10 w00 w01 w02 w03  ... 13 w30 w31 w32 w33   (weight rows)
20 x0 x1 x2 x3   one array pass  (repeat WROW/XPUSH for longer K)
08               POST: requantize + confidence decision
01 00 + 32 x RD  read ACC[0..7] (int32, little-endian)
01 20 + 8 x RD   read OUT8[0..7]
```
`test/test.py` (cocotb) checks everything bit-exactly against a Python model.

## External hardware

None. The RP2040 / RP2350 on the TT demo board drives the byte protocol.
