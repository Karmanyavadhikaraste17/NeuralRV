#!/usr/bin/env python3
#
# arty_nrv.py -- NeuralRV (VexRiscv full+cfu + nrv_dot4 MMIO [+ student NPU]) on Digilent Arty A7.
# Thin wrapper over litex-boards' digilent_arty target (100 MHz, DDR3 via LiteDRAM, USB-UART).
#
#   python3 arty_nrv.py                    # generate Verilog + Vivado project only
#   python3 arty_nrv.py --build --load     # needs Vivado in PATH (or --toolchain yosys+nextpnr / openxc7)
#
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))

from litex.soc.integration.builder import Builder
from litex_boards.platforms import digilent_arty
from litex_boards.targets.digilent_arty import BaseSoC as ArtyBaseSoC

import nrv_litex


def main():
    from litex.build.parser import LiteXArgumentParser
    if "--cpu-variant" not in " ".join(sys.argv):
        sys.argv += ["--cpu-variant", "full+cfu"]
    parser = LiteXArgumentParser(platform=digilent_arty.Platform, description="NeuralRV on Arty A7.")
    parser.add_target_argument("--variant",      default="a7-35", help="a7-35 or a7-100.")
    parser.add_target_argument("--sys-clk-freq", default=100e6, type=float)
    parser.add_target_argument("--with-nrv-npu", action="store_true")
    args = parser.parse_args()
    soc_args = parser.soc_argdict
    if "cfu" in (soc_args.get("cpu_variant") or "") and not soc_args.get("cpu_cfu"):
        soc_args["cpu_cfu"] = nrv_litex.nrv_cfu_path()

    soc = ArtyBaseSoC(variant=args.variant, toolchain=args.toolchain, sys_clk_freq=args.sys_clk_freq,
                      with_buttons=True, with_switches=True, **soc_args)
    if "cfu" in soc_args.get("cpu_variant", ""):
        nrv_litex.add_nrv_cfu_sources(soc.platform)
        soc.add_constant("NRV_HAS_CFU", 1)
    nrv_litex.add_nrv_dot4_mmio(soc)
    if args.with_nrv_npu:
        nrv_litex.add_nrv_npu_axi(soc)

    builder = Builder(soc, **parser.builder_argdict)
    builder.build(**parser.toolchain_argdict, run=args.build)
    if args.load:
        soc.platform.create_programmer().load_bitstream(builder.get_bitstream_filename(mode="sram"))


if __name__ == "__main__":
    main()
