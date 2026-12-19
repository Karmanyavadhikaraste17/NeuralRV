#!/usr/bin/env python3
#
# nrv_sim.py -- NeuralRV on VexRiscv + LiteX, cycle-accurate Verilator simulation.
#
# Builds a LiteX SoC (VexRiscv, 64 KiB integrated main RAM, UART on stdout) plus:
#   * nrv_dot4 Wishbone MMIO peripheral at 0x8200_0000   (loose coupling)
#   * nrv dot4 CFU custom instruction (only with --cpu-variant full+cfu) (tight coupling)
#   * optional: the student's own AXI4 NPU (rtl/axi4_npu_slave.v) at 0x8300_0000
#
# Usage:
#   python3 nrv_sim.py --cpu-variant full+cfu [--with-npu] [--ram-init app.bin]
#   python3 nrv_sim.py --cpu-variant full+cfu --no-compile-gateware  # only generate (for building app)
#
import os
import sys
import argparse

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))

from migen import *

from litex.build.sim import SimPlatform
from litex.build.sim.config import SimConfig
from litex.soc.integration.soc_core import soc_core_argdict, soc_core_args
from litex.soc.integration.builder import Builder, builder_args, builder_argdict
from litex.soc.integration.common import get_mem_data, get_boot_address
from litex.tools.litex_sim import SimSoC

import nrv_litex


def main():
    parser = argparse.ArgumentParser(description="NeuralRV VexRiscv/LiteX simulation")
    parser.add_argument("--cpu-variant",  default="full+cfu", help="VexRiscv variant (full, full+cfu, ...).")
    parser.add_argument("--with-npu",     action="store_true", help="Add the student's rtl/axi4_npu_slave.v via AXI.")
    parser.add_argument("--ram-init",     default=None,        help="App binary to preload in main RAM (BIOS boots it).")
    parser.add_argument("--output-dir",   default=None,        help="Build directory.")
    parser.add_argument("--no-run",       action="store_true", help="Generate/compile but do not run.")
    parser.add_argument("--no-compile-gateware", action="store_true", help="Only generate software headers/BIOS.")
    parser.add_argument("--cfu-comb",     action="store_true", help="CFU with combinational (0-latency) response (RSP_REG=0).")
    parser.add_argument("--trace",        action="store_true", help="Dump VCD/FST.")
    args = parser.parse_args()

    main_ram_size = 0x20000
    sys_clk_freq  = int(1e6)  # nominal for the sim clocker; cycle counts are what matter

    sim_config = SimConfig()
    sim_config.add_clocker("sys_clk", freq_hz=sys_clk_freq)
    sim_config.add_module("serial2console", "serial")

    variant = args.cpu_variant
    soc_kwargs = dict(
        cpu_type                 = "vexriscv",
        cpu_variant              = variant,
        uart_name                = "sim",
        integrated_rom_size      = 0x20000,
        integrated_sram_size     = 0x2000,
        integrated_main_ram_size = main_ram_size,
    )
    out = args.output_dir or os.path.join("build", "sim_" + variant.replace("+", "_")
        + ("_comb" if args.cfu_comb else "") + ("_npu" if args.with_npu else ""))
    if "cfu" in variant:
        cfu_file = nrv_litex.nrv_cfu_path()
        if args.cfu_comb:
            os.makedirs(out, exist_ok=True)
            cfu_file = os.path.join(os.path.abspath(out), "cfu_comb.v")
            src = open(nrv_litex.nrv_cfu_path()).read()
            open(cfu_file, "w").write(src.replace("parameter RSP_REG = 1", "parameter RSP_REG = 0"))
        soc_kwargs["cpu_cfu"] = cfu_file

    ram_boot_address = None
    if args.ram_init:
        soc_kwargs["integrated_main_ram_init"] = get_mem_data(args.ram_init,
            data_width=32, endianness="little", offset=0x4000_0000)
        ram_boot_address = get_boot_address(args.ram_init) or 0x4000_0000

    soc = SimSoC(sim_debug=True, **soc_kwargs)   # sim_debug -> sim_finish CSR (app ends the sim)
    if "cfu" in variant:
        nrv_litex.add_nrv_cfu_sources(soc.platform)
        soc.add_constant("NRV_HAS_CFU", 1)
    nrv_litex.add_nrv_dot4_mmio(soc)
    if args.with_npu:
        nrv_litex.add_nrv_npu_axi(soc)
    if ram_boot_address is not None:
        soc.add_constant("ROM_BOOT_ADDRESS", ram_boot_address)

    builder = Builder(soc, output_dir=out, compile_gateware=not args.no_compile_gateware)
    builder.build(sim_config=sim_config, run=not args.no_run, interactive=False, trace=args.trace)


if __name__ == "__main__":
    main()
