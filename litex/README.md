# NeuralRV on VexRiscv + LiteX (`litex/`)

This folder runs NeuralRV on a mature, verified RISC-V core (VexRiscv) inside the
LiteX SoC builder. The NPU / dot-product hardware stays the student's own IP. With
that platform it measures one research question:

> **Does it pay to couple an INT8 dot-product unit *tightly* (a custom instruction
> inside the CPU pipeline) rather than *loosely* (a memory-mapped bus peripheral),
> when the datapath is the same?**

Measured results are in [`RESULTS.md`](RESULTS.md).

---

## 1. Why VexRiscv + LiteX (and not only the hand-written core)

| need | own core (`rtl/cpu_core_pipeline.v`) | VexRiscv + LiteX |
|---|---|---|
| Timing on DE2-115 | fails timing, runs at **12.5 MHz** | VexRiscv is regularly closed at 50-100 MHz on Cyclone IV / Artix-7 (LiteX boards default to 50 MHz on DE2-115) |
| Verification | own testbenches | RISC-V compliance-tested, used in many products |
| SDRAM, UART, BIOS, boot over serial | written by hand | generated (LiteDRAM, LiteX BIOS, `litex_term --kernel`) |
| C toolchain, `printf`, GPIO API | own SDK (P3) | generated `csr.h` and libbase. Zephyr and Linux (VexRiscv `linux` variant) are also supported |
| Custom instruction port | none | **CFU bus** (CFU-Playground standard) |
| Bus to plug the NPU into | own AXI4 interconnect | Wishbone, with automatic AXI4 / AXI-Lite bridges |

The hand-written core is still the learning artefact and stays in the repo. LiteX is
the measurement and product platform, and you can switch between the two.

### VexRiscv vs VexiiRiscv vs NaxRiscv (checked 19 Dec 2026, upstream git + LiteX `0795032`)

| core | upstream activity | in LiteX | CFU / custom-instr hook | pre-built netlist | verdict for NeuralRV |
|---|---|---|---|---|---|
| **VexRiscv** (RV32, 5-stage in-order) | maintenance (last commit 2026-09-24) | `--cpu-type vexriscv`, 19 variants incl. `full+cfu` | **yes** (`add_cfu`, CFU-Playground bus) | **yes** (`pythondata-cpu-vexriscv` 2026.08), no sbt needed | **use now** |
| VexiiRiscv (RV32/64, dual-issue capable, successor) | very active (last commit 2026-12-16) | `--cpu-type vexiiriscv` | no CFU bus in the LiteX wrapper. Custom ops need a SpinalHDL plugin | no: LiteX runs `sbt` to generate the netlist | migrate later (Linux-class, RV64, better Fmax/IPC) |
| NaxRiscv (OoO, RV32/64) | slow (last commit 2026-01-23) | `--cpu-type naxriscv` | no | no (sbt) | too large for edge / low-power. Skip |

**Decision: VexRiscv `full+cfu` today.** It is the only one of the three with a
plug-and-play custom-instruction bus and a pre-built netlist. Move to VexiiRiscv
only if you need RV64/Linux or more IPC; the CFU would then become a VexiiRiscv
execute-plugin written in SpinalHDL.

---

## 2. Layout

```
litex/
  nrv_litex.py            helpers: add_nrv_dot4_mmio(), nrv_cfu_path(), add_nrv_npu_axi()
  rtl/nrv_dot4_core.v     the ONE INT8 datapath: 4x (int8+off)*int8 + int32 accumulator
  rtl/cfu.v               tight coupling: VexRiscv CFU wrapper (opcode custom-0, funct3 = op)
  rtl/nrv_dot4_wb.v       loose coupling: Wishbone MMIO wrapper (same core)
  sim/nrv_sim.py          Verilator SoC: VexRiscv + MMIO + CFU [+ student's NPU]
  sim/run_bench.py        generate -> build app -> simulate -> parse -> results.csv
  sim/make_table.py       results.csv -> markdown
  sim/tb/tb_nrv_dot4.v    iverilog self-check of all 6 dot4 ops (20000 random ops, PASSES)
  sim/results.csv         measured data (3 SoC configs x 4 workloads x 5-7 methods)
  sw/nrv_bench/           bare-metal benchmark (SW / MMIO / CFU / NPU kernels, mcycle+minstret)
  sw/de2_gpio_demo/       "Arduino-style" C: switches->LEDs, keys->7-seg, one CFU op
  boards/de2_115_nrv.py   DE2-115 target (litex-boards terasic_de2_115 + CFU + MMIO + GPIO/7-seg [+NPU])
  boards/arty_nrv.py      Arty A7 target (litex-boards digilent_arty + CFU + MMIO [+NPU])
  synth/yosys_compare.sh  generic yosys estimates: VexRiscv variants vs own core vs CFU/MMIO/NPU
  synth/yosys_compare.md  the resulting table
```

### The dot4 ISA (same op codes for CFU funct3 and MMIO registers)

| op | CFU (`.insn r 0x0B, op, 0, rd, rs1, rs2`) | MMIO (base 0x8200_0000) | meaning |
|---|---|---|---|
| 0 MAC | rd = acc += dot(rs1, rs2) | write `0x04` (X latched at `0x00`) | acc += Σ (x_i + off)·w_i |
| 1 CLRMAC | rd = acc = dot | write `0x08` | acc = Σ … |
| 2 READ | rd = acc | read `0x0C` | |
| 3 SETACC | acc = rs1 (bias) | write `0x0C` | |
| 4 SETOFF | off = rs1[8:0] (= -x_zp) | write `0x10` | input zero-point (CONTRACTS.md §1) |
| 5 DOT | rd = dot, acc unchanged | – | |

---

## 3. Install (on any Linux / WSL2 PC)

```bash
# Toolchain
sudo apt install verilator libevent-dev libjson-c-dev gcc-riscv64-unknown-elf build-essential python3-pip
pip3 install meson ninja

# LiteX (the official way)
wget https://raw.githubusercontent.com/enjoy-digital/litex/master/litex_setup.py
python3 litex_setup.py --init --install --config=standard   # add --user or --break-system-packages if pip asks
```
Versions used here (19 Dec 2026): litex `0795032` (2026-12-15), litex-boards
`51a4f95`, litedram `04a7bba`, liteeth `2530a2e`, migen `4c2ae8d`,
pythondata-cpu-vexriscv `642ecfe` (tag 2026.08), pythondata-software-picolibc
`6a13ccc` (2026.08), compiler_rt `6eb7660` (2026.04), pythondata-misc-tapcfg (HEAD).
Other tools: Verilator 5.020, Yosys 0.33, riscv64-unknown-elf-gcc 13.2.0, Python 3.13.
`litex_setup.py` clones migen from `git.m-labs.hk`. If that host is blocked, clone
`https://github.com/m-labs/migen` at the same SHA and `pip install -e` it. That
workaround was needed here.

## 4. Simulate (cycle-accurate, no FPGA needed)

```bash
cd litex/sim
python3 run_bench.py                          # ~6 min per config: full, full+cfu, full+cfu_comb
python3 make_table.py results.csv             # markdown tables
# or by hand:
python3 nrv_sim.py --cpu-variant full+cfu --with-npu --no-compile-gateware --no-run --output-dir build/x
make -C ../sw/nrv_bench BUILD_DIR=$PWD/build/x
python3 nrv_sim.py --cpu-variant full+cfu --with-npu --ram-init ../sw/nrv_bench/nrv_bench.bin --output-dir build/x
```
The LiteX BIOS boots, finds the app pre-loaded in main RAM ("Executing booted
program at 0x40000000"), and runs it. The app prints `RES,...` lines and ends the
simulation through the `sim_finish` CSR. Cycle counts come from the RTL in Verilator
(`mcycle`), so they are exact for this SoC: on-chip RAM, a 1-cycle-ack Wishbone
peripheral, and no SDRAM latency.

## 5. DE2-115 (Quartus on your PC)

```bash
cd litex/boards
python3 de2_115_nrv.py                       # generates Verilog + .qsf/.sdc + BIOS only (done here, OK)
python3 de2_115_nrv.py --build               # runs quartus_map/fit/asm/sta (Quartus Prime Lite 20.1+ in PATH)
python3 de2_115_nrv.py --build --with-nrv-npu  # + your own AXI4 NPU at 0x8300_0000
python3 de2_115_nrv.py --load                # JTAG (USB-Blaster, SRAM .sof) -- or Quartus Programmer GUI:
                                             #   build/terasic_de2_115/gateware/terasic_de2_115.sof
```
On Windows, use WSL2 for the Python and LiteX side. Then either install Quartus in
WSL, or open `build/terasic_de2_115/gateware/terasic_de2_115.qsf` in Windows Quartus
and press *Compile*. The `.qsf` uses absolute paths, so regenerate it on the machine
that runs Quartus.

Load and run a C program over the RS-232 port (the DB9 on the board, 115200 baud):
```bash
make -C ../sw/de2_gpio_demo BUILD_DIR=$PWD/build/terasic_de2_115
litex_term /dev/ttyUSB0 --kernel ../sw/de2_gpio_demo/de2_gpio_demo.bin   # press KEY/reset; BIOS serial-boots it
```
This gives you the "write C, flash it, it runs" flow your mentor described:
`leds_r_out_write()`, `switches_in_read()`, `keys_in_read()`, `seg7_out_write()`,
`printf()`, and the CFU through one inline-asm macro. Pins for LEDG, SW, KEY, and HEX
come from the DE2-115 manual and match `synth/NeuralRV_DE2_115.qsf`. The I/O
standard is 2.5 V; if Quartus reports a bank-VCCIO conflict, change the
`IOStandard` in `_extra_io`.

Arty A7: run `python3 arty_nrv.py --build --load`. It needs Vivado, or
`--toolchain yosys+nextpnr` with openXC7. Generation was checked here.

## 6. How the student's own NPU plugs in

- **Now:** `nrv_litex.add_nrv_npu_axi(soc)` instantiates
  `rtl/axi4_npu_slave.v` (with `npu_systolic_array.v` and `npu_local_ram.v`) as an
  `AXIInterface` slave. `soc.bus.add_slave()` then inserts LiteX's
  Wishbone→AXI-Lite→AXI4 bridge automatically. **Simulated and working:** the
  benchmark's `NPU` method tiles every GEMV into 4×4 commands on this exact RTL.
  Every result matches the software golden model.
  Gotcha: do not pass `p_ARRAY_SIZE=` and similar parameters through migen. Migen
  emits sized literals (`3'd4`), and the RTL's untyped `parameter` then truncates
  `ARRAY_SIZE*DATA_WIDTH` to 4 bits, which breaks Verilator. The RTL defaults are
  used instead.
- **Next (P4's `rtl/npu_v2/nrv_vmm_axil.v`):** it is AXI-Lite, so the hook is
  `axil = AXILiteInterface(); soc.bus.add_slave("vmm", axil, SoCRegion(0x8400_0000, 0x10000, cached=False))`
  plus an `Instance("nrv_vmm_axil", ...)` that maps `axil.aw/w/b/ar/r` in the same
  way as `add_nrv_npu_axi`. Its CFU wrapper can replace `rtl/cfu.v` through
  `--cpu-cfu path/to/cfu.v` (the module must be named `Cfu` and use the port names
  listed in `rtl/cfu.v`).
- **Interrupt:** `add_nrv_npu_axi` returns the NPU's `irq`. To use it, wrap it in an
  `EventManager` and call `soc.irq.add()`. The benchmark polls STATUS instead.

## 7. Zephyr

Zephyr has upstream support for LiteX/VexRiscv (board `litex_vexriscv`, with drivers
for the LiteX UART, timer, GPIO, and LiteEth). Build a LiteX SoC with the same
CSR layout, generate its devicetree overlay with `litex_json2dts_zephyr` (in
`litex/tools/`), and run `west build -b litex_vexriscv`. The CFU instructions work
unchanged from Zephyr C code because they are plain inline assembly. This gives an
RTOS on DE2-115 without porting anything to the hand-written core.
