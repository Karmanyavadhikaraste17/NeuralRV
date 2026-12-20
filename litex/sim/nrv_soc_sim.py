#!/usr/bin/env python3
#
# nrv_soc_sim.py -- cycle-accurate Verilator simulation of "nrv_soc" (litex/nrv_soc.py):
#   VexRiscv full+cfu, npu_v2 VMM on the bus (loose) AND as the CFU (tight), DMA, GPIO,
#   7-seg, I2C, SPI, timer0, UART (stdout), sim_finish CSR.
#
#   python3 nrv_soc_sim.py --no-compile-gateware --output-dir build/nrv_soc   # headers + BIOS only
#   python3 nrv_soc_sim.py --ram-init app.bin --output-dir build/nrv_soc      # build + run app
#
# The BIOS boots the app pre-loaded in main RAM (0x4000_0000). The app ends the simulation
# with sim_finish (exit()). In simulation sys_clk = 1 MHz nominal (CONFIG_CLOCK_FREQUENCY),
# so delay_ms(250) = 250k cycles.
#
# GPIO stimulus (no pads in simulation): input pin 8 ("button") toggles every 2^17 cycles,
# pins 0..7 read 0xA5 (as if switches were set), so button_led / seg7_counter do something.
#
import os
import sys
import argparse

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))

from migen import *

from litex.build.sim.config import SimConfig
from litex.soc.integration.builder import Builder
from litex.soc.integration.common import get_mem_data, get_boot_address
from litex.tools.litex_sim import SimSoC

import nrv_soc


def main():
    p = argparse.ArgumentParser(description="NeuralRV nrv_soc (VexRiscv + LiteX + npu_v2) Verilator sim")
    p.add_argument("--cpu-variant", default="full+cfu")
    p.add_argument("--ram-init",    default=None, help="App binary preloaded in main RAM (BIOS boots it).")
    p.add_argument("--output-dir",  default="build/nrv_soc")
    p.add_argument("--main-ram-size", default=0x80000, type=lambda x: int(x, 0))
    p.add_argument("--no-run",      action="store_true")
    p.add_argument("--no-compile-gateware", action="store_true")
    p.add_argument("--no-dma",      action="store_true")
    p.add_argument("--trace",       action="store_true")
    p.add_argument("--timer-uptime", action="store_true", help="timer0 uptime counter (needed by Zephyr).")
    p.add_argument("--no-io-trace", action="store_true", help="Do not print GPIO/7-seg changes.")
    args = p.parse_args()

    sim_config = SimConfig()
    sim_config.add_clocker("sys_clk", freq_hz=int(1e6))
    sim_config.add_module("serial2console", "serial")

    kw = dict(
        cpu_type                 = "vexriscv",
        cpu_variant              = args.cpu_variant,
        uart_name                = "sim",
        integrated_rom_size      = 0x20000,
        integrated_sram_size     = 0x2000,
        integrated_main_ram_size = args.main_ram_size,
    )
    if args.timer_uptime:
        kw["timer_uptime"] = True
    if "cfu" in args.cpu_variant:
        kw["cpu_cfu"] = nrv_soc.nrv_cfu_top_path()
    boot = None
    if args.ram_init:
        kw["integrated_main_ram_init"] = get_mem_data(args.ram_init, data_width=32,
                                                       endianness="little", offset=0x4000_0000)
        boot = get_boot_address(args.ram_init) or 0x4000_0000

    soc = SimSoC(sim_debug=True, **kw)
    nrv_soc.add_nrv_soc(soc, sim=True, with_dma=not args.no_dma)
    # GPIO stimulus
    cnt = Signal(32)
    soc.sync += cnt.eq(cnt + 1)
    soc.comb += soc.nrv_gpio.ext_in.eq(Cat(Constant(0xA5, 8), cnt[17]))
    # I/O trace: every change of the GPIO output pins / 7-seg registers is printed with the
    # cycle number ("[io] ..."), so LED blinking is visible in the console log.
    if not args.no_io_trace:
        g = soc.nrv_gpio
        pins = Signal(32); pins_d = Signal(32); lo_d = Signal(32); hi_d = Signal(32)
        soc.comb += pins.eq(g._oe.storage & g._out.storage)
        s7 = soc.nrv_seg7
        soc.sync += [
            pins_d.eq(pins), lo_d.eq(s7._lo.storage), hi_d.eq(s7._hi.storage),
            If(pins != pins_d, Display("[io] cycle=%d gpio_out=0x%08x", cnt, pins)),
            If((s7._lo.storage != lo_d) | (s7._hi.storage != hi_d),
               Display("[io] cycle=%d seg7=0x%08x%08x", cnt, s7._hi.storage, s7._lo.storage)),
        ]
    if boot is not None:
        soc.add_constant("ROM_BOOT_ADDRESS", boot)

    builder = Builder(soc, output_dir=os.path.abspath(args.output_dir),
                      compile_gateware=not args.no_compile_gateware)
    builder.build(sim_config=sim_config, run=not args.no_run, interactive=False, trace=args.trace)


if __name__ == "__main__":
    main()
