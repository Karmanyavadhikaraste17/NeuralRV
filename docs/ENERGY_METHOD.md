# Energy measurement method (µJ per inference, duty-cycled average power)

Status 20 Dec 2026: the tools, firmware and models below are implemented and verified
**in simulation**. No board energy number exists yet; the FPGA power numbers in this
repository are Quartus **PowerPlay vectorless estimates** (19 Dec 2026), and the ASIC
numbers cover the NPU tile only. Every reported number must carry its level (1, 2 or 3).

## 1. What is measured

For the always-on application (`sdk/examples/always_on_vibration`) one *window* is:
acquire 1024 accelerometer samples (WFI between samples) -> front end -> CNN inference
(cascade: cheap pass, then maybe escalation) -> decision. Reported quantities:

| Quantity | Definition |
|---|---|
| E_inf (net) | energy of one inference above the idle floor: (P_active - P_idle) * t_inf |
| E_inf (gross) | P_active * t_inf (what the supply delivers during the inference) |
| E_window | energy of the whole window incl. sampling and sleep |
| duty cycle | active / (active + sleep) CPU0 cycles (PMU counters) |
| P_avg(r) | average power with one window every 1/r s: P_floor + r * (E_window - P_floor * T_window) |

Always state the clock, the build (legacy NPU / NPU v2 / cascade on CPU or VMM), the model
(`vibnet_cwru_s_w4`, `vibnet_cwru_s_bp`, ...), the energy level schedule and the level.

## 2. Three levels

### Level 1 - tool estimate with real activity (`tools/energy/estimate.py`)
1. Run the application in full-SoC simulation; the firmware prints the PMU counters
   (CPU0 active / sleep / clock-gated cycles, NPU clock-on cycles) and the inference cycles
   in a machine-readable `ENERGY_CSV,...` line.
2. Per-component power comes from a YAML file:
   * `tools/energy/power_fpga_de2115.yaml` - Quartus PowerPlay (vectorless, 19 Dec 2026):
     static 103.27 mW, I/O 66.64 mW, core dynamic 83.61 mW @25 MHz, NPU v2 increment
     11.68 mW. The WFI sleep power on FPGA is an **assumption** (the clock tree keeps
     running in the fabric; 40 % of dynamic). Better: give PowerPlay a VCD of the real
     workload (`$dumpvars` in a Questa run of the same firmware) - level 1b.
   * `tools/energy/power_asic_sky130.yaml` - post-layout NPU tile numbers from
     `asic/README.md` §5 (VCD-based, tt 1.8 V, 50 MHz); the CPU values are placeholders.
3. `python tools/energy/estimate.py --power <yaml> --from-log <sim.log>` prints the
   per-component energy per window, per inference and the P_avg(r) table.

Limits: vectorless power ignores the real toggle rates; per-block FPGA "clock gating" in
the PMU only changes the accounting (no gated clocks on FPGA); the YAML assumptions
propagate 1:1.

### Level 2 - board measurement (INA226 + `power_monitor` + `ina226_logger.py`)
Hardware (about 5 EUR): an INA226 breakout (0x40, 100 mΩ shunt typical; choose
R so that I_max * R < 81.9 mV), I2C on the DE2-115 GPIO header (build with
`NRV_BOARD_I2C`, see `synth/NeuralRV_DE2_115.qsf`, verify the pins in the board manual).

Wiring options:
```
 (a) whole board                       (b) external target / core rail
 12 V DC jack                           lab supply / LDO 3.3 V
   |                                      |
 [IN+]--R_shunt--[IN-] -> board 12 V     [IN+]--R_shunt--[IN-] -> target VDD
   INA226 VBUS = IN-  (<= 36 V)            (e.g. a second FPGA board, an MCU, a
   GND common with the board               Tiny Tapeout / C2S chip)
   SDA/SCL -> GPIO header (3.3 V, pull-ups)
```
* (a) measures the whole DE2-115 (12 V input, ~1-3 W): the inference is a small delta on
  a large board floor - use long averaging (INA226 AVG = 64-1024) and many repetitions.
* The DE2-115 has no accessible shunt on VCCINT (1.2 V); cutting into the core rail is
  not recommended. For chip-level numbers use (b) with the ASIC/other target.

Procedure:
1. `make -C sdk APP=examples/power_monitor flash-jtag` (MODE 1: NEVENTS x [IDLE_MS of WFI,
   then the workload], samples buffered in RAM, printed after the run).
   Replace `work()` by the model call to measure a real inference.
2. `python tools/energy/ina226_logger.py --port COM5 --out run1.csv` (or `--file`).
3. The logger drops the first sample after each phase change (the INA226 averages over
   the previous conversion window), averages P_idle and P_active, computes per-event
   E = (P_event - P_idle) * t_event and gives a 95 % Student-t confidence interval.

**Recommended for C against array: a separate meter** (added 25 Dec 2026). `sdk/examples/energy_bench` repeats
one job between sleep gaps and raises a marker pin while it works. `tools/energy/ina226_meter` (an Arduino sketch
for a second, **3.3 V** microcontroller such as an ESP32) reads the INA226 and the marker, so the measured
CPU never does I2C. Wiring is in the sketch's header.
1. In `synth/NeuralRV_DE2_115.qsf` enable `NRV_NPU_V2=1` and the `NRV_BOARD_I2C` lines (check the pins in the board
   manual), compile. PIN_AB22 is then the marker.
2. Upload the sketch (it waits for the start pulses of the program, so the order of the next two steps does not matter), then `python tools/energy/ina226_logger.py --port COM7 --reps 40 --out job1_c.csv`.
3. Start the program. Set `NRV_NPU_V2=1` in the environment for both builds:
   `make -C sdk APP=examples/energy_bench NRVCC=0 APP_CFLAGS=-DJOB=1 flash-jtag` (plain C), later the same with `NRVCC=1` (array).
4. Repeat for `JOB=2` and `JOB=3`. Compare **E/job**. The same bitstream must be used for both builds.

The array version finishes sooner, so its saving above idle and its shorter time at the board's floor power are two
different results: report E/job net and gross.

What these numbers mean, and what they do not:
* On the FPGA no clock is gated while the CPU sleeps, so "idle" still contains the clock tree. Net energy is a difference in
  switching activity on a board of 1 to 3 W, seen through its regulators. It ranks plain C against the array **on this board**.
* It gives no pJ/MAC and must not be compared with the SKY130 figures.
* PIN_AB22/AC15 share an I/O bank with some 7-segment pins. The first compile with `NRV_BOARD_I2C` must show whether the
  3.3 V standard fits there; that compile has not been run yet.

**Observer effect (seen in simulation):** if the board measures *itself*, the sampling
ISR (two soft-I2C register reads, ~12 k cycles each sample at 25 MHz) keeps the CPU
awake ~50 % of the idle phase. In the simulated run the "idle" power was 170 mW instead
of the 66 mW of a truly sleeping core, and the net E_inf is therefore under-estimated
(123 µJ measured vs 579 µJ true). Mitigations: sample less often with long INA226
averaging, read the INA226 from a *second* MCU/PC (the logger accepts any source of the
same CSV), or use hardware I2C. Report which one was used.

### Level 3 - post-layout (ASIC)
`asic/` (SKY130 / GF180 flows): gate-level simulation of the final netlist with the real
workload -> VCD -> OpenROAD `report_power` (see `asic/README.md` §5). Gives pJ/MAC of the
NPU tile; the CPU/SoC has not been through the flow yet. Fill `power_asic_sky130.yaml`.

## 3. Results template

| Date | Level | Platform / build | Clock | Model / policy | t_inf | E_inf net | E_inf gross | P_idle | E_window | duty | P_avg @ 1 window/s | Source |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| 20 Dec 2026 | 1 (sim activity + PowerPlay vectorless) | DE2-115 legacy | 25 MHz | `vibnet_cwru_s_bp` cascade on CPU, levels 100/100/20/5 | 285 ms avg (EXIT/ACCEPT 215 ms, ESCALATE 426 ms) | - | 23.8 mJ (core dynamic only) | 204.9 mW floor (assumed WFI power) | 64.8 mJ | 95.5 % (short test windows) | 217 mW | `estimate.py` on `tools/energy/examples/sim_always_on_cascade.log` |
| | 2 (INA226) | | | | | | | | | | | |
| | 3 (post-layout) | | | | | | | | | | | |

The level-1 row is dominated by FPGA static and I/O power (170 mW of the 205 mW floor):
on this FPGA, duty cycling saves little; the same activity on an ASIC (level 3) is where
the WFI/PMU and the cascade pay off. That is the argument for the tape-out step.

## 4. Reproduce (simulation)
```bash
bash sdk/sim/run_all.sh          # includes power_monitor + logger, always_on_vibration (3 builds)
python tools/energy/estimate.py --power tools/energy/power_fpga_de2115.yaml \
       --from-log sdk/build/simapps/logs/always_on_vibration-cascade.log
python tools/energy/estimate.py --power tools/energy/power_asic_sky130.yaml \
       --from-log sdk/build/simapps/logs/always_on_vibration-cascade-vmm.log
```
