# NPU v2 (adaptive VMM): verification, area and energy results

Design: `rtl/npu_v2/` (see its `README.md`).

> **v2.1 (bit-plane partial-sum-reuse escalation, pipeline, reset-less datapath, gated
> counters) is documented in [`RESULTS_v2_1.md`](RESULTS_v2_1.md).** This file is the v2.0
> record; its test counts and run_all.sh configurations refer to v2.0 (the v2.1
> `run_all.sh` runs a superset).
Tools: Icarus Verilog 12.0, Verilator 5.020, Yosys 0.33, Python 3 + NumPy.
All numbers below were produced by the scripts in this directory and can be
regenerated (see §5).

> **Read this first.**
> * The area numbers come from **technology-independent** generic-gate
>   synthesis.
> * The energy numbers are **estimates**: RTL-measured activity multiplied by a
>   literature per-operation energy table.
> * The switching numbers are **gate-level toggle counts** on a yosys
>   generic netlist.
>
> None of these is a sign-off number from a real standard-cell library or
> SRAM compiler. Use them to compare design options, not to quote
> absolute µW.

## 1. Verification

Run `sim/npu_v2/run_all.sh`; the full regression takes about 15 min.

* Every testbench is self-checking against `golden.py`, which uses exact
  Python integer arithmetic and has no floating point anywhere.
* Every test runs under **both** Icarus and Verilator.
* Stimulus is random plus edge cases:
  - INT32_MIN/MAX accumulators and biases;
  - `M0` = 2³⁰, 2³¹−1, INT32_MIN (the SRDHM saturation path), and any int32;
  - shifts −32…31, including the negative-shift / RDBPOT path;
  - degenerate clamps (min > max);
  - x_zp = −128 / 127;
  - weights −128 / 127 and INT4 −8 / 7;
  - zero rows and random row masks;
  - activation and weight sparsity 0 / 25 / 50 / 80 / 90 %;
  - fully-zero chunks (tile skip);
  - a 17 k-cycle accumulator **wrap-around** test;
  - clear-while-in-flight;
  - random AXI valid/ready timing, AXI4 bursts, and CFU back-pressure.

| test (each × Icarus and Verilator) | checks per simulator | result |
|---|---|---|
| lint: `verilator --lint-only -Wall`, 21 module/parameter configurations | – | **clean** |
| `tb_requant` (pipelined, random bubbles) | 50 000 vectors | PASS |
| `tb_conf` (top-1/top-2/margin/exit/escalate/budget) | 5 000 decisions | PASS |
| `tb_core` N=4 adaptive (y + counters, cycle-accurate model) | 15 487 compares | PASS |
| `tb_core` N=4 `NRV_ASIC` (latch ICG clocks) | 5 142 | PASS |
| `tb_core` N=4 baseline (`ADAPTIVE=0`) | 5 007 | PASS |
| `tb_core` N=8 adaptive / ASIC / baseline | 29 836 / 9 611 / 10 176 | PASS |
| `tb_axil` N=4 (120 random jobs incl. auto-escalation, SW-fed confidence, partial strobes) | 4 580 register/memory reads | PASS |
| `tb_axil` N=8 | 6 432 | PASS |
| `tb_axi4` (AXI4 bridge + accelerator, at 0x8000_3000, plus 16-beat bursts) | 2 279 | PASS |
| `tb_cfu` (all opcodes, random gaps / back-pressure) | 23 490 commands | PASS |
| **Total** | **≈167 000 checks per simulator, 25 / 25 PASS** | |

**Coverage of the AXI jobs.** With N=8 and 100 jobs: 17 hardware
auto-escalations, 72 confidence exits, 50 W4A8 jobs, 41 skipped tiles and 92
post-processed jobs.

**Mutation sanity check.** Five single-line bugs were injected by hand and
**all five were caught**:

| injected bug | testbench | failing checks |
|---|---|---|
| RDBPOT `>` → `>=` | tb_requant | 144 |
| wrong nudge sign | tb_requant | 28 |
| W4 low nibble treated as unsigned | tb_core | 149 |
| zero-skip ignores w==0 (caught by the counters) | tb_core | 26 |
| tile-skip off-by-one | tb_axil | 154 |

## 2. Area (yosys, generic 2-input gates, NAND2 gate-equivalents)

**Flow.** `synth -flatten -noabc`, then
`abc -fast -g AND,NAND,OR,NOR,XOR,XNOR,ANDNOT,ORNOT,MUX`. The area is
converted to GE with typical static-CMOS weights (`synth/ge.py`):
* NAND2 = 1, XOR = 2.33, MUX2 = 2.33;
* async-reset DFF = 5.33, with enable = 6.33.

This is a proxy only; wiring and placement are not modelled.

| block | cells | flip-flops | GE | overhead vs baseline |
|---|---|---|---|---|
| core N=4 **baseline** (INT8-only, `ADAPTIVE=0, COUNTERS=0`) | 10 919 | 293 | 19 022 | – |
| core N=4 adaptive (`COUNTERS=0`) | 14 528 | 550 | 25 270 | **+32.8 %** |
| core N=4 adaptive + counters | 15 447 | 710 | 27 435 | **+44.2 %** |
| core N=8 **baseline** | 42 642 | 841 | 73 507 | – |
| core N=8 adaptive (`COUNTERS=0`) | 51 809 | 1 674 | 89 226 | **+21.4 %** |
| core N=8 adaptive + counters | 52 900 | 1 833 | 91 591 | **+24.6 %** |
| *(full-effort abc, N=4)* baseline / adaptive / +counters | 10 065 / 11 978 / 12 756 | 293 / 550 / 710 | 16 785 / 20 663 / 22 606 | +23.1 % / +34.7 % |
| `nrv_requant` (3-stage, 32×32 multiplier) | 9 792 | 224 | 16 617 | |
| `nrv_confidence` | 2 030 | 340 | 4 832 | |
| `nrv_vmm_cfu` (WBUF reduced to 16 words for synthesis) | 21 300 | 1 607 | 41 975 | |
| `nrv_vmm_axil` N=4, **excluding** the two 1 KB SRAM macros | 35 363 | 2 402 | 65 912 | |
| *(reference)* legacy `axi4_npu_slave` 4×4, excluding its 2 KB RAM | 11 193 | 911 | 21 589 | |

**Where the overhead comes from (N=4).**
* Operand-isolation registers: 16 × 9 b, plus 16 lane-active bits.
* The second accumulator bank (`acc_o`, 4 × 32 b) needed for 2N outputs in
  W4A8.
* Extra adder trees from the bit-split multiplier.
* The output-view mux.

The flip-flop count goes from 293 to 550.

**Effect of array size.** Per PE, the overhead is roughly a constant number of
flops, while the multiplier and tree area grow. The relative overhead therefore
**falls from +33 % (N=4) to +21 % (N=8)**. The activity counters add a fixed
≈2.2 k GE, which is significant at N=4 and small at N=8.

**Flow sensitivity.** Full-effort ABC narrows the N=4 overhead to +23 %.
Treat ±10 percentage points as the flow uncertainty.

**The wrapper.** About 66 k GE, of which:
* the bit-exact requantizer is ≈25 %, because the 32×32 multiplier dominates;
* the core is ≈42 %.

The legacy NPU has **no** bit-exact requantization (its activation/bias path
differs), so it is not an apples-to-apples comparison. Sharing one 32×32
multiplier with the CPU (via the CFU path) is an option for area-critical
builds.

## 3. Energy estimate

### 3.1 Per-operation energy model (45 nm, 0.9 V)

These are **estimates, not measurements**.

**From Horowitz, ISSCC 2014 ("Computing's energy problem"):**

| operation | energy |
|---|---|
| 8-bit add | 0.03 pJ |
| 32-bit add | 0.1 pJ |
| 8-bit multiply | 0.2 pJ |
| 32-bit multiply | 3.1 pJ |
| 8 KB SRAM, 64-bit access | ~10 pJ |

**Assumptions made here:**

| item | value / rule |
|---|---|
| 1 KB SRAM 32-bit access | **2.0 pJ** (scaled by √capacity and word width; ±2× sensitivity below) |
| flip-flop write | **5 fJ/bit** |
| control / clock overhead | **0.3 pJ per busy cycle** |
| 9×4 multiplier | ½ of a 9×8 multiplier |
| leakage | **not modelled** |

**Derived per-event energies:**

| event | composition | energy |
|---|---|---|
| W8A8 lane-op | mult8 + add8 + 9-bit register load | 0.275 pJ (1 MAC) |
| W4A8 lane-op | 2 × ½ mult8 + 2 × add8 + register load | 0.305 pJ (2 MACs) |
| gated lane | – | 0 |
| requant + confidence | per output | 3.6 pJ |

### 3.2 System level: one exit-layer inference on the RTL

**Workload.** K = 64 inputs, 8 classes, N = 4, activation sparsity = fraction
of x == x_zp (ReLU zeros).

**How the activity was measured.** The activity (SRAM reads, lane-ops, gated
lane-ops, skipped tiles, cycles) was **read back from the RTL counters**
through `tb_axil`. Every counter except the cycle count is also checked
against the golden model. The per-op energies above were then applied
(`energy.py`).

The configurations need different numbers of passes for 8 classes:

| configuration | passes |
|---|---|
| W8A8 | 2 passes × 4 rows |
| half-width W8A8 | 4 passes × 2 rows |
| W4A8 | 1 pass × 4 rows × 2 channels |

| act. sparsity | configuration | cycles | SRAM accesses | lane-ops issued | gated | E_sram | E_datapath | E_acc+wreg | E_post | E_ctrl | **E_total [pJ]** | vs W8A8 dense |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| 0 % | W8A8 dense (no zero-skip) | 248 | 176 | 512 | 0 | 352.0 | 140.8 | 33.3 | 28.8 | 74.4 | **629.3** | 1.00× |
| 0 % | W8A8 + zero-skip | 248 | 176 | 509 | 3 | 352.0 | 140.0 | 33.3 | 28.8 | 74.4 | **628.5** | 1.00× |
| 0 % | W8A8 half-width + zero-skip | 360 | 208 | 509 | 515 | 416.0 | 140.0 | 33.3 | 28.8 | 108.0 | **726.1** | 1.15× |
| 0 % | **W4A8 + zero-skip** | 128 | 96 | 254 | 2 | 192.0 | 77.5 | 23.0 | 28.8 | 38.4 | **359.7** | **0.57×** |
| 50 % | W8A8 dense (no zero-skip) | 248 | 176 | 512 | 0 | 352.0 | 140.8 | 33.3 | 28.8 | 74.4 | **629.3** | 1.00× |
| 50 % | W8A8 + zero-skip | 248 | 176 | 288 | 224 | 352.0 | 79.2 | 33.3 | 28.8 | 74.4 | **567.7** | 0.90× |
| 50 % | W8A8 half-width + zero-skip | 360 | 208 | 288 | 736 | 416.0 | 79.2 | 33.3 | 28.8 | 108.0 | **665.3** | 1.06× |
| 50 % | **W4A8 + zero-skip** | 128 | 96 | 144 | 112 | 192.0 | 43.9 | 23.0 | 28.8 | 38.4 | **326.2** | **0.52×** |
| 80 % | W8A8 dense (no zero-skip) | 248 | 176 | 512 | 0 | 352.0 | 140.8 | 33.3 | 28.8 | 74.4 | **629.3** | 1.00× |
| 80 % | W8A8 + zero-skip (incl. tile skip) | 174 | 120 | 117 | 171 | 240.0 | 32.2 | 18.7 | 28.8 | 52.2 | **371.9** | 0.59× |
| 80 % | W8A8 half-width + zero-skip | 268 | 152 | 117 | 459 | 304.0 | 32.2 | 18.7 | 28.8 | 80.4 | **464.1** | 0.74× |
| 80 % | **W4A8 + zero-skip** | 91 | 68 | 60 | 84 | 136.0 | 18.3 | 13.0 | 28.8 | 27.3 | **223.4** | **0.35×** |

The "lane-ops issued + gated" total is less than N² × pushes at 80 % because
whole skipped tiles issue no lane-ops at all.

**Sensitivity to the SRAM energy (total pJ at 50 % sparsity):**

| configuration | SRAM 1.0 pJ/access | 2.0 pJ (default) | 4.0 pJ |
|---|---|---|---|
| W8A8 dense | 453.3 | 629.3 | 981.3 |
| W8A8 + zero-skip | 391.7 | 567.7 | 919.7 |
| W8A8 half-width + zs | 457.3 | 665.3 | 1081.3 |
| W4A8 + zero-skip | 230.2 (0.51×) | 326.2 (0.52×) | 518.2 (0.53×) |

### 3.3 Confidence-gated cascade

The cheap pass is W4A8. With probability *p* the hardware escalates to a
W8A8 pass. Energy at 50 % sparsity:

| escalation rate p | E = E_W4A8 + p · E_W8A8 [pJ] | vs always-W8A8 + zero-skip | vs W8A8 dense |
|---|---|---|---|
| 0.0 | 326.2 | 0.57× | 0.52× |
| 0.1 | 382.9 | 0.67× | 0.61× |
| 0.2 | 439.7 | 0.77× | 0.70× |
| 0.3 | 496.5 | 0.87× | 0.79× |
| 0.5 | 610.0 | 1.07× | 0.97× |
| 1.0 | 893.8 | 1.57× | 1.42× |

**Break-even escalation rate: p\* = 1 − E_W4A8 / E_W8A8 ≈ 0.43.**

The cascade only pays off if fewer than ~43 % of the inputs need
escalation. **p is a property of the trained model, the dataset and the
threshold.** It has to be measured on the real model; the INT4 weights
come from P2's compiler and models. No accuracy claim is made here. The cost
of the cascade is also a **1.5× weight-memory footprint**, because the W4
copy is stored alongside the W8 weights.

### 3.4 Gate-level switching activity (core only, technology independent)

**Setup.**
* The yosys netlists of the baseline and adaptive N=4 cores (`COUNTERS=0`,
  same flow as §2) were simulated with yosys `simcells.v`.
* Every net in the DUT was dumped, and toggles were counted with `toggle.py`.
* The data stream is sequencer-like: load the enabled rows, push x, repeat,
  for 300 tiles; x_zp = −128 and the weights are dense.
* The gate-level simulation was also self-checked against the golden model
  (PASS).

**Not included:** clock-pin and clock-tree power. That is exactly the power
the ICG (`NRV_ASIC`) and clock enables remove for disabled rows and idle
banks, so the benefit of row gating is **understated** here.

| act. sparsity | core configuration | net toggles | useful MACs | toggles / MAC | vs baseline, per MAC |
|---|---|---|---|---|---|
| 0 % | baseline W8A8 (`ADAPTIVE=0`) | 1 702 471 | 4 800 | 354.7 | 1.00× |
| 0 % | adaptive W8A8, zero-skip off | 2 241 741 | 4 800 | 467.0 | 1.32× |
| 0 % | adaptive W8A8, zero-skip on | 2 241 067 | 4 800 | 466.9 | 1.32× |
| 0 % | adaptive W8A8 half-width, zs on | 1 138 705 | 2 400 | 474.5 | 1.34× |
| 0 % | adaptive **W4A8**, zs on | 2 523 706 | 9 600 | 262.9 | **0.74×** |
| 50 % | baseline W8A8 | 1 343 030 | 4 800 | 279.8 | 1.00× |
| 50 % | adaptive W8A8, zero-skip off | 1 792 416 | 4 800 | 373.4 | 1.33× |
| 50 % | adaptive W8A8, zero-skip on | 1 397 686 | 4 800 | 291.2 | 1.04× |
| 50 % | adaptive W8A8 half-width, zs on | 735 110 | 2 400 | 306.3 | 1.09× |
| 50 % | adaptive **W4A8**, zs on | 1 677 511 | 9 600 | 174.7 | **0.62×** |
| 80 % | baseline W8A8 | 921 342 | 4 800 | 191.9 | 1.00× |
| 80 % | adaptive W8A8, zero-skip off | 1 211 410 | 4 800 | 252.4 | 1.31× |
| 80 % | adaptive W8A8, zero-skip on | 778 376 | 4 800 | 162.2 | **0.84×** |
| 80 % | adaptive W8A8 half-width, zs on | 401 919 | 2 400 | 167.5 | 0.87× |
| 80 % | adaptive **W4A8**, zs on | 893 569 | 9 600 | 93.1 | **0.48×** |

**Design finding from this study.** The first version isolated only the
activation operand. Gate-level simulation showed that this did not stop the
multipliers from toggling, because the weights stream every tile in batch-1
GEMV. The core therefore gained the `w_be` per-lane weight write-enable: the
sequencer derives it from the already-fetched activation chunk, so a skipped
lane keeps **both** multiplier inputs frozen. All numbers above are with this
fix.

## 4. Honest interpretation

1. **The biggest win is W4A8: 0.52–0.57× energy per inference** at 0–50 %
   sparsity, and 0.35× at 80 %.
   * Most of the gain comes from halving **weight-SRAM traffic**, not from
     cheaper multipliers. SRAM is ≈56 % of the energy in this small design.
   * The result holds across a 4× range of SRAM energy (0.51–0.53×).
   * At gate level, W4A8 is also 0.48–0.74× toggles per MAC.
   * It costs accuracy. That is why the confidence-gated escalation exists,
     and it only pays off below the ≈43 % escalation rate.
2. **Zero-skipping is a modest datapath win at the gate level.** It is
   ≈1.0× of the baseline at 50 % sparsity and 0.84× at 80 %, compared with
   1.31–1.33× for the adaptive core with zero-skip off.
   * A plain multiplier already toggles less when one operand is zero, so
     the per-MAC benefit over a simple baseline is smaller than counter
     models suggest. The counter-based table in §3.2 (0.90× at 50 %) assumes
     that a non-gated zero-operand MAC costs full energy, which is optimistic
     for zero-skip.
   * **Whole-tile skipping** (no weight reads at all for an all-zero chunk)
     is what produces the 0.59× at 80 %. It mainly saves SRAM energy and
     cycles.
3. **Adaptive width (half rows) is *not* an energy-per-inference saver.**
   It needs more passes and re-reads x, giving 1.06–1.15× at the system
   level. Its value lies elsewhere:
   * peak-power and current capping;
   * running small layers without waking the whole array;
   * enabling coarse power gating and leakage savings on an ASIC (not
     modelled);
   * clock-tree savings (not captured by the toggle counts);
   * combining with W4A8 so that a small exit layer uses fewer rows
     (`ROW_EN_A`).
4. **The price.**
   * Area: +21–33 % GE for the core (+25–44 % with counters).
   * Dense W8A8 switching: +32 % per MAC, because the bit-split multiplier
     and isolation registers cost energy when nothing can be skipped.
   * The adaptive core is only worth it if W4A8 and/or skipping is used a
     good fraction of the time. That is the trade-off a paper should
     quantify on real models; P2's compiler provides the INT4 models.
5. **What is not modelled:**
   * leakage;
   * wire and clock-tree energy (partly counted in `E_ctrl` as an
     assumption);
   * real SRAM macros;
   * voltage and frequency scaling;
   * accuracy of W4A8 versus W8A8.

   Next steps:
   * map to sky130 with OpenLane: real area, power and timing;
   * use OpenRAM macros for WMEM/XMEM;
   * get `p` from P2's models on a real dataset (e.g. keyword spotting,
     anomaly detection).

## 5. Reproduce

```sh
sim/npu_v2/run_all.sh            # lint + all testbenches, Icarus + Verilator (~15 min)
sim/npu_v2/run_all.sh --quick    # smaller vector sets (~2 min)
sim/npu_v2/synth/run_synth.sh    # area table -> build/synth/area.jsonl (~15 min)
python3 sim/npu_v2/energy.py     # energy + gate-level tables (needs the N=4 netlists from run_synth.sh)
```

**Scripts:**

| script | purpose |
|---|---|
| `golden.py` | bit-exact models |
| `gen_vectors.py` | requant / confidence / core vectors, plus the switching workloads |
| `gen_axil.py` | AXI scenarios + wrapper model |
| `gen_cfu.py` | CFU streams + model |
| `toggle.py` | VCD toggle counter |
| `lint.sh` | Verilator lint |
| `synth/` | yosys area flow |
| `tb/` | testbenches |
