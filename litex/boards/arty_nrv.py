#!/usr/bin/env python3
#
# arty_nrv.py -- "nrv_soc" on Digilent Arty A7 (litex-boards digilent_arty: 100 MHz, DDR3, USB-UART)
#   VexRiscv full+cfu + npu_v2 on both ports (bus VMM + CFU) + DMA, GPIO, I2C, SPI, timer0.
#   (No 7-segment display on the Arty: the nrv_seg7 CSRs exist but drive nothing.)
#
#   python3 arty_nrv.py                         # generate Verilog + Vivado project + BIOS only
#   python3 arty_nrv.py --build --load          # Vivado in PATH (or --toolchain yosys+nextpnr, openXC7)
#   openFPGALoader -b arty build/digilent_arty/gateware/digilent_arty.bit   # alternative JTAG load
#
# GPIO: out 0..3 -> LD4..LD7; in 0..3 <- SW0..3, in 28..31 <- BTN0..3.
# I2C on PMOD JB pins 1/2 (SCL/SDA), SPI on PMOD JC pins 1-4 (CS_n, MOSI, MISO, SCLK).
#
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))

from migen import *

from litex.build.generic_platform import Pins, IOStandard, Subsignal
from litex.soc.integration.builder import Builder
from litex_boards.platforms import digilent_arty
from litex_boards.targets.digilent_arty import BaseSoC as ArtyBaseSoC

import nrv_soc
from portable import make_portable

_pmod_io = [
    ("nrv_i2c", 0,
        Subsignal("scl", Pins("pmodb:0")),
        Subsignal("sda", Pins("pmodb:1")),
        IOStandard("LVCMOS33")),
    ("nrv_spi", 0,
        Subsignal("cs_n", Pins("pmodc:0")),
        Subsignal("mosi", Pins("pmodc:1")),
        Subsignal("miso", Pins("pmodc:2")),
        Subsignal("clk",  Pins("pmodc:3")),
        IOStandard("LVCMOS33")),
]


def main():
    from litex.build.parser import LiteXArgumentParser
    if "--cpu-variant" not in " ".join(sys.argv):
        sys.argv += ["--cpu-variant", "full+cfu"]
    parser = LiteXArgumentParser(platform=digilent_arty.Platform, description="NeuralRV nrv_soc on Arty A7.")
    parser.add_target_argument("--variant",      default="a7-35", help="a7-35 or a7-100.")
    parser.add_target_argument("--sys-clk-freq", default=100e6, type=float)
    args = parser.parse_args()
    soc_args = parser.soc_argdict
    if "cfu" in (soc_args.get("cpu_variant") or "") and not soc_args.get("cpu_cfu"):
        soc_args["cpu_cfu"] = nrv_soc.nrv_cfu_top_path()

    soc = ArtyBaseSoC(variant=args.variant, toolchain=args.toolchain, sys_clk_freq=args.sys_clk_freq,
                      with_led_chaser=False, **soc_args)
    p = soc.platform
    p.add_extension(_pmod_io)
    leds = Cat(*[p.request("user_led", i) for i in range(4)])
    sws  = Cat(*[p.request("user_sw", i) for i in range(4)])
    btns = Cat(*[p.request("user_btn", i) for i in range(4)])
    nrv_soc.add_nrv_soc(soc, gpio_out=leds, gpio_in=Cat(sws, Constant(0, 24), btns),
                        i2c_pads=p.request("nrv_i2c"), spi_pads=p.request("nrv_spi"))

    builder = Builder(soc, **parser.builder_argdict)
    builder.build(**parser.toolchain_argdict, run=args.build)
    if not args.build:
        # generation only: make gateware/ self-contained (relative RTL paths) so it can be
        # copied to / opened from Windows Quartus or Vivado (see litex/README.md section 0)
        files = make_portable(os.path.join(builder.output_dir, "gateware"))
        print(f"[nrv] portable project: {len(files)} RTL files copied to gateware/src/")
    if args.load:
        soc.platform.create_programmer().load_bitstream(builder.get_bitstream_filename(mode="sram"))


if __name__ == "__main__":
    main()
