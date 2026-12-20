# NeuralRV on VexRiscv + LiteX: the main platform (`litex/`)

NeuralRV now has two hosts for the same NPU:

* **Main platform (this folder): `nrv_soc`.** It is VexRiscv `full+cfu` + LiteX. It works like an Arduino:
  you write C, run `make`, and the program runs. It has a BIOS, serial boot, SDRAM, Zephyr support and printf.
* **Learning artefact: the student's own core.** This is `rtl/cpu_core_pipeline.v` + `rtl/soc_top_pipeline.v`, which stay in the repo.

The NPU is the student's own reusable IP, `rtl/npu_v2` (the confidence/energy-adaptive VMM).
`nrv_soc` connects it **twice at the same time** with the same RTL arithmetic:

| port | RTL | how it is attached | address / opcode |
|---|---|---|---|
| **loose** (bus) | `nrv_vmm_axil.v` | AXI4-Lite slave on the LiteX bus (LiteX inserts the Wishbone-to-AXI-Lite bridge). It has a level IRQ and a 4 KB WMEM / 1 KB XMEM | `0x8400_0000` (16 KB window), IRQ `vmm_irq` |
| **tight** (custom instruction) | `nrv_cfu_top.v` (`module Cfu`) + `nrv_vmm_cfu.v` | VexRiscv CfuPlugin | custom-0 (`0x0B`), `funct3`/`funct7` = op |

Comparing the two ports is the **Gap-4 research result**. See [`RESULTS_v2.md`](RESULTS_v2.md).
The earlier dot4 experiment is in [`RESULTS.md`](RESULTS.md).

---

## 0. Start here on Windows (one path, tested pieces)

LiteX itself (Python + Verilator + GCC) runs in **WSL2 Ubuntu**. Quartus runs on **Windows**.
You only need WSL2 to *generate* the SoC or to *simulate* it. To *write programs* for a
SoC that has already been generated, you only need the SDK (§3). The board headers are in
the repository.

```powershell
# 1. Windows PowerShell (admin), once:
wsl --install -d Ubuntu-24.04          # reboot, then open "Ubuntu" from the Start menu
```
```bash
# 2. Inside Ubuntu (WSL2), once (~15 min):
sudo apt update && sudo apt install -y git python3-pip python3-venv verilator libevent-dev \
     libjson-c-dev gcc-riscv64-unknown-elf picolibc-riscv64-unknown-elf build-essential \
     meson ninja-build yosys
python3 -m venv ~/litex-venv && source ~/litex-venv/bin/activate
mkdir ~/litex && cd ~/litex
wget https://raw.githubusercontent.com/enjoy-digital/litex/master/litex_setup.py
python3 litex_setup.py --init --install --config=standard
#   if git.m-labs.hk is blocked: git clone https://github.com/m-labs/migen && pip install -e migen
cd /mnt/c/<where you unzipped>/neuralrv          # the repo, on the Windows drive

# 3. Simulate the whole SoC + a program (no FPGA needed, ~2 min):
cd sdk && make TARGET=litex APP=examples/hello_printf litex-sim

# 4. Generate the DE2-115 Quartus project (no Quartus needed in WSL, ~10 s):
cd ../litex/boards && python3 de2_115_nrv.py --output-dir build/de2
#    The gateware/ folder is SELF-CONTAINED: every RTL file (npu_v2 both ports, VexRiscv) is
#    copied to gateware/src/ and the .qsf uses relative paths (boards/portable.py).
cp -r build/de2/gateware /mnt/c/nrv_de2        # -> C:\nrv_de2 on Windows
```
```text
# 5. Windows: Quartus Prime Lite (20.1 or newer) -> File > Open Project ->
#    C:\nrv_de2\terasic_de2_115.qpf  and click Compile (5-15 min)  - or double-click
#    build_quartus.bat from a "Quartus Prime Shell". Then
#    Tools > Programmer > USB-Blaster > Start (terasic_de2_115.sof).
#    Timing: check "Slow 1200mV 85C" Fmax >= 50 MHz. If it fails, regenerate with
#    --sys-clk-freq 40e6 (or 25e6) - the own-core SoC with npu_v2 v2.0 measured 42.6 MHz.
```
```bash
# 6. Run a program on the board (the DE2-115 RS-232 DB9 port, 115200 8N1):
#    In WSL2, use usbipd-win to attach the USB-serial adapter (or use the Windows COM port
#    with a Windows Python + pip install litex).
cd sdk && make TARGET=litex BOARD=de2_115 APP=examples/blink
make TARGET=litex BOARD=de2_115 APP=examples/blink litex-load PORT=/dev/ttyUSB0
#    = litex_term /dev/ttyUSB0 --kernel build/litex_de2_115/blink/blink.bin
#    press KEY0 or re-program the .sof: the BIOS serial-boots the program and jumps to it.
```

Troubleshooting

| symptom | fix |
|---|---|
| `litex_setup.py` hangs on `git.m-labs.hk` | clone `https://github.com/m-labs/migen` and run `pip install -e migen` |
| `make TARGET=litex`: "no generated/csr.h" | use `BOARD=sim`, `de2_115` or `arty`, or `LITEX_BUILD=<your LiteX build dir>` |
| program prints nothing on the board | The `.bin` was built for a different SoC. Rebuild with `LITEX_BUILD=` pointing at the build that produced the `.sof` (the CSR addresses differ between SoCs) |
| `litex_term` shows the BIOS but never uploads | Start `litex_term` **before** the reset. Check that the baud rate is 115200. On Windows, use `COMx` with a Windows Python |
| Quartus: VCCIO / I/O standard conflict | The extra DE2-115 pins use 2.5 V (LEDG/SW/KEY/HEX) and 3.3 V (GPIO header). Change `IOStandard` in `boards/de2_115_nrv.py` |
| Quartus: missing `nrv_*.v` | Copy the **whole** `gateware/` folder (including `gateware/src/`). Projects made with `--build` (vendor tool run directly) keep absolute paths; run `python3 boards/portable.py <dir>/gateware` to convert them |
| Quartus: timing fails at 50 MHz | Regenerate with `--sys-clk-freq 40e6` (or `25e6`); `make TARGET=litex` picks the clock up from the regenerated headers (`LITEX_BUILD=`) |
| first `litex-sim` takes minutes | Verilator compiles the SoC once per output dir; later runs of the same app are fast. `blink` never exits: stop it with Ctrl-C |
| WSL2 cannot see the USB-serial adapter | `usbipd list` / `usbipd attach --wsl --busid <id>` in an admin PowerShell (usbipd-win), or run `litex_term COM3 --kernel app.bin` from a Windows Python with `pip install litex` |
| Arduino IDE: `riscv-none-elf-gcc` not found | Install the xPack RISC-V toolchain, or compile with `--build-property compiler.prefix=riscv64-unknown-elf-` |
| Verilator `UNOPTFLAT` warning on `vmm_axil_ar_ready` | Harmless. The npu_v2 AXI-Lite `arready` depends combinationally on `arvalid`. Simulation results are bit-exact |
| `make TARGET=litex ... sim` runs the own-core simulator | For LiteX, use the goal **`litex-sim`** (the plain `sim` goal belongs to the own-core SoC) |

---

## 1. Why VexRiscv + LiteX is the main host

| need | own core (`rtl/cpu_core_pipeline.v`) | VexRiscv + LiteX |
|---|---|---|
| Timing on DE2-115 | runs at 12.5 to 25 MHz (Quartus 24.1 Fmax 52 MHz slow-85C after the RAM-inference fixes) | litex-boards default is 50 MHz. **Not yet confirmed with npu_v2 attached** (no Quartus run of nrv_soc yet); fall back to `--sys-clk-freq 40e6` |
| Verification | own testbenches | RISC-V compliance, used in products |
| SDRAM, BIOS, serial boot | written by hand / none | generated (LiteDRAM, BIOS, `litex_term --kernel`) |
| RTOS | none | Zephyr board `litex_vexriscv` (§6) |
| Custom-instruction port | none | **CFU bus** (CFU-Playground standard) |

VexRiscv vs VexiiRiscv vs NaxRiscv (checked 19 Dec 2026): VexRiscv is the only one of the
three with a plug-and-play CFU bus and a pre-built netlist in LiteX (`pythondata-cpu-vexriscv`
2026.08). Move to VexiiRiscv only for RV64/Linux. The CFU then becomes a SpinalHDL
execute plugin.

Versions used: litex `0795032`, litex-boards `51a4f95`, pythondata-cpu-vexriscv 2026.08,
Verilator 5.020, Yosys 0.33, riscv64-unknown-elf-gcc 13.2 + picolibc, Python 3.13,
Zephyr v4.3.0.

## 2. Layout

```
litex/
  nrv_soc.py              the platform: add_nrv_soc(soc, pads...) = VMM (bus) + CFU sources + DMA
                          + NrvGPIO + NrvSeg7 + I2C + SPI; NRV_NPU_V2_DIR env var selects the npu_v2 RTL
  sim/nrv_soc_sim.py      litex_sim (Verilator) of nrv_soc; prints [io] GPIO/7-seg changes
  sim/run_coupling.py     Gap-4 benchmark in one command (generate, build, simulate, CSV)
  sim/make_coupling_report.py   CSV -> tables (coupling_tables.md) + coupling_crossover.png
  sim/coupling_results.csv      measured data (final run, npu_v2 v2.1)
  sw/nrv_backend.h        CONTRACTS.md section 6 hooks + per-coupling API
  sw/backend_sw.c         portable reference (= nrv_nn weak default)
  sw/backend_cfu.c        TIGHT: CFU MAC4 / MAC4_BUF (WBUF residency) / MAC4_W4 (bit planes)
  sw/backend_vmm_bus.c    LOOSE: VMM over the bus, PIO / resident WMEM / LiteX DMA, W4A8 bit planes
  sw/backend_hybrid.c     HYBRID: per-layer coupling choice from the shape
  sw/coupling_bench/      the benchmark app (+ gen_layers.py: real weights from models/*/build/*.c)
  sw/cwru_bench/          WHOLE CWRU models (vibnet_cwru_s / _s_w4 / _s_bp) through the hooks, every coupling
                          (gen_golden.py: host golden logits; sim/run_cwru.py runs it)
  sim/make_results_v2.py  CSVs + *.md.in parts -> RESULTS_v2.md (+ cwru_models.png)
  boards/portable.py      makes gateware/ self-contained (RTL copied to src/, relative paths, .qpf, .bat)
  arduino_compile_check.py  compiles a sketch with the Arduino boards.txt/platform.txt recipes
  run_tests.sh            quick regression (< 10 min); FULL=1 adds the CWRU benchmark
  boards/de2_115_nrv.py   DE2-115 target (Quartus project generation; --build/--load need Quartus)
  boards/arty_nrv.py      Arty A7 target (Vivado or openXC7; openFPGALoader for JTAG)
  synth/yosys_nrv_soc.sh  yosys whole-SoC estimates (Cyclone IV LUT4 + Artix-7) -> yosys_nrv_soc.md
  zephyr/                 Zephyr hello_world for nrv_soc (build_hello.sh, DTS overlay)
  rtl/, sw/nrv_bench, sim/nrv_sim.py ...   the earlier dot4 loose/tight experiment (RESULTS.md)
```

## 3. Arduino-like programming (`sdk/targets/litex`)

The SDK's public API (`sdk/include`: GPIO, UART/printf, millis/delay/periodic timer, IRQ,
7-seg, I2C) is implemented on the LiteX CSRs. **The same `sdk/examples` build
unchanged.**

```bash
cd sdk
make TARGET=litex APP=examples/blink                      # BOARD=sim (default) | de2_115 | arty
make TARGET=litex APP=examples/blink litex-sim            # run it in Verilator
make TARGET=litex BOARD=de2_115 APP=examples/blink litex-load PORT=/dev/ttyUSB0
make TARGET=litex LITEX_BUILD=../litex/boards/build/de2 APP=...   # headers of your own build
```

* The pre-generated LiteX headers (`csr.h soc.h mem.h regions.ld`) for the three boards are in
  `sdk/targets/litex/boards/<BOARD>/generated/`. **Compiling programs does not need LiteX installed**:
  only the RISC-V GCC and make are needed (the xPack toolchain on Windows works too).
* Pin map: on the DE2-115, pin *n* as an output drives LED *n* (0..8 LEDG, 9..26 LEDR). As an
  input, pin *n* reads SW*n* (0..17) or KEY0..3 (28..31). On the Arty: LD4..7, SW0..3, BTN0..3.
* `NRV_IRQ_TIMER` is the LiteX `timer0` (VexRiscv has no CLINT in LiteX). `nrv_millis()` uses
  the 64-bit `mcycle`, so its meaning is unchanged. `NRV_IRQ_EXTERNAL` is UART RX, plus VMM done and
  GPIO edge through `nrv_irq_ext_enable(NRV_IRQ_SRC_NPU | NRV_IRQ_SRC_GPIO)`.
* Upload paths: **serial boot** (`litex_term --kernel app.bin`, BIOS) and **JTAG** (load the
  `.sof` with the Quartus Programmer or `python3 de2_115_nrv.py --load`. For the Arty, use
  `openFPGALoader -b arty digilent_arty.bit`). Then serial-boot the app. Putting the app into
  the bitstream's main RAM init is also possible (`--integrated-main-ram-size`, as in simulation).

**Arduino IDE / arduino-cli.** Boards *NeuralRV LiteX (DE2-115)*, *(Arty A7)*, and *(litex_sim)*
are in `arduino/hardware/neuralrv/rv32/boards.txt`. Run `python arduino/sync_litex.py` after
you change the SDK. Upload runs `litex_term <port> --kernel <sketch>.bin`.
```
arduino-cli compile --fqbn neuralrv:rv32:litex_de2_115:libc=picolibc \
  --build-property compiler.prefix=riscv64-unknown-elf- arduino/examples/Blink
python3 litex/arduino_compile_check.py --board litex_de2_115   # same recipes, no arduino-cli needed
```
`arduino_compile_check.py` expands `platform.txt` + `boards.txt` exactly like the IDE and
runs the compile/archive/link/objcopy recipes (used by `run_tests.sh` for DE2-115, Arty and sim).

## 4. Simulate the SoC

```bash
cd litex/sim
python3 nrv_soc_sim.py --no-compile-gateware --no-run --output-dir build/nrv_soc   # headers + BIOS
python3 nrv_soc_sim.py --ram-init app.bin --output-dir build/nrv_soc               # run an app
python3 run_coupling.py                                                            # Gap-4 benchmark (~25 min)
python3 make_coupling_report.py coupling_results.csv
python3 run_cwru.py                                                                # whole CWRU models, every coupling (~45 min)
python3 make_results_v2.py                                                         # -> ../RESULTS_v2.md
```
The simulation runs at 1 MHz nominal (`CONFIG_CLOCK_FREQUENCY`), so `delay_ms(250)` is 250 k cycles
(exactly: `nrv_delay_ms` computes one deadline; it used to recompute it every ms, +5% at 1 MHz).
GPIO stimulus: input pins 0..7 read `0xA5`, and pin 8 toggles every 2^17 cycles (a simulated
button). Every GPIO/7-seg change is printed as `[io] cycle=... gpio_out=...`.

## 5. Boards

```bash
cd litex/boards
python3 de2_115_nrv.py                 # Verilog + .qsf/.sdc + BIOS, self-contained gateware/ (no Quartus)
python3 de2_115_nrv.py --build --load  # Quartus in PATH
python3 arty_nrv.py                    # Verilog + Vivado tcl + .xdc, self-contained gateware/
#   Vivado on Windows: in the gateware folder,  vivado -mode batch -source digilent_arty.tcl
python3 arty_nrv.py --build --load     # Vivado, or --toolchain yosys+nextpnr (openXC7)
```
I2C/SPI pins: DE2-115 GPIO header JP5, GPIO[0..5] (`AB22 AC15 AB21 Y17 AC21 Y16`, 3.3 V).
**Check these against your DE2-115 manual before wiring.** Arty: PMOD JB (I2C) and JC (SPI).
I2C is the LiteX bit-bang master, used through the SDK's `nrv_i2c_*` API (INA226,
accelerometer). Add 4.7 kOhm pull-ups.

## 6. Zephyr

Zephyr v4.3.0 `samples/hello_world` for board `litex_vexriscv` was built with the stock
`riscv64-unknown-elf-gcc` (no Zephyr SDK download) in an earlier session; it is **not
re-verified** in the latest session (no Zephyr checkout available). It needs a SoC with the timer uptime counter
(`nrv_soc_sim.py --timer-uptime`) and a DTS overlay made from the SoC's `csr.json` (`litex_json2dts_zephyr`).
See `zephyr/build_hello.sh` for the steps and for the status of running it in simulation.

Zephyr notes:
* Board: `litex_vexriscv` (Zephyr's in-tree LiteX board). The VexRiscv in nrv_soc is the same
  core, so only the DTS addresses differ: regenerate the overlay whenever the SoC changes.
* The SoC needs `timer0` with the **uptime** counter (`--timer-uptime`); Zephyr's LiteX timer
  driver reads it. The SDK (`TARGET=litex`) does not need it.
* The npu_v2 ports are not in Zephyr's DTS: use the VMM through its MMIO base (`0x8400_0000`)
  and the CFU through the `custom-0` macros in `rtl/npu_v2/nrv_vmm_regs.h` (both work from Zephyr threads;
  the VMM IRQ is a LiteX EventManager source, add it to the overlay as a `litex,irq` user if needed).

## 7. Resource estimates

`synth/yosys_nrv_soc.sh` synthesises the whole generated SoC with yosys for Cyclone IV
(LUT4) and Artix-7, and each npu_v2 port on its own. The results are in `synth/yosys_nrv_soc.md` and
`RESULTS_v2.md` §5. They are **estimates**, not fitter results.

## 8. Tests

```bash
litex/run_tests.sh            # ~3-5 min: SDK builds (5 examples x 3 boards), Arduino Blink x 3 boards,
                              # litex_sim hello_printf (UART check) + blink (LED check), DE2-115/Arty project generation
FULL=1 litex/run_tests.sh     # + the whole-model CWRU coupling benchmark (~45 min)
```
