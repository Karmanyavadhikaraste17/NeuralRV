#!/usr/bin/env python3
#
# de2_115_nrv.py -- NeuralRV on Terasic DE2-115 (Cyclone IV E EP4CE115F29C7)
#                   VexRiscv "full+cfu" + LiteX, built on litex-boards' terasic_de2_115.
#
# Adds to the stock litex-boards target (50 MHz, IS42S16320 SDRAM via GENSDRPHY,
# UART on the RS-232 DB9 port):
#   * CFU   : litex/rtl/cfu.v (tight-coupled INT8 dot4, custom-0 opcode)
#   * MMIO  : litex/rtl/nrv_dot4_wb.v at 0x8200_0000 (loose-coupled, same datapath)
#   * NPU   : (--with-nrv-npu) the student's rtl/axi4_npu_slave.v at 0x8300_0000
#   * GPIO  : 18 red LEDs, 9 green LEDs, 18 switches, 4 keys (irq), 8x 7-seg
#             -> C API generated in build/.../software/include/generated/csr.h:
#                leds_r_out_write(), leds_g_out_write(), switches_in_read(),
#                keys_in_read(), seg7_out_write()  (see litex/README.md)
#
# Examples:
#   python3 de2_115_nrv.py                       # generate gateware + software only
#   python3 de2_115_nrv.py --build               # + run Quartus (needs quartus_sh in PATH)
#   python3 de2_115_nrv.py --build --load        # + program over USB-Blaster (JTAG, SRAM)
#   python3 de2_115_nrv.py --cpu-variant full    # no CFU (loose-coupling only)
#   python3 de2_115_nrv.py --with-nrv-npu        # also add the student's AXI4 NPU
#
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))

from migen import *

from litex.build.generic_platform import Pins, IOStandard, Subsignal, Misc
from litex.soc.cores.gpio import GPIOOut, GPIOIn
from litex.soc.integration.builder import Builder

from litex_boards.platforms import terasic_de2_115
from litex_boards.targets.terasic_de2_115 import BaseSoC as DE2BaseSoC

import nrv_litex

# Extra IOs (not in litex-boards' platform). Pin numbers from the DE2-115 User
# Manual / Terasic System Builder and cross-checked with synth/NeuralRV_DE2_115.qsf
# (LEDG0-3, KEY0, HEX0-7 match). I/O standard: Terasic golden-top uses 2.5 V for
# these banks; Quartus will flag any bank-VCCIO conflict at fit time.
_extra_io = [
    ("user_led_g", 0, Pins("E21"), IOStandard("2.5 V")),
    ("user_led_g", 1, Pins("E22"), IOStandard("2.5 V")),
    ("user_led_g", 2, Pins("E25"), IOStandard("2.5 V")),
    ("user_led_g", 3, Pins("E24"), IOStandard("2.5 V")),
    ("user_led_g", 4, Pins("H21"), IOStandard("2.5 V")),
    ("user_led_g", 5, Pins("G20"), IOStandard("2.5 V")),
    ("user_led_g", 6, Pins("G22"), IOStandard("2.5 V")),
    ("user_led_g", 7, Pins("G21"), IOStandard("2.5 V")),
    ("user_led_g", 8, Pins("F17"), IOStandard("2.5 V")),

    ("user_sw", 0, Pins("AB28 AC28 AC27 AD27 AB27 AC26 AD26 AB26 AC25 "
                        "AB25 AC24 AB24 AB23 AA24 AA23 AA22 Y24 Y23"), IOStandard("2.5 V")),
    # KEY[0] is used here as a user key; the SoC reset comes from the PLL lock / CRG.
    ("user_key", 0, Pins("M23 M21 N21 R24"), IOStandard("2.5 V")),

    # 7-segment, active-low, segment order a..g = bit 0..6 (same as rtl/seg7_driver.v)
    ("seg7", 0, Pins("G18 F22 E17 L26 L25 J22 H22"),  IOStandard("2.5 V")),
    ("seg7", 1, Pins("M24 Y22 W21 W22 W25 U23 U24"),  IOStandard("2.5 V")),
    ("seg7", 2, Pins("AA25 AA26 Y25 W26 Y26 W27 W28"), IOStandard("2.5 V")),
    ("seg7", 3, Pins("V21 U21 AB20 AA21 AD24 AF23 Y19"), IOStandard("2.5 V")),
    ("seg7", 4, Pins("AB19 AA19 AG21 AH21 AE19 AF19 AE18"), IOStandard("2.5 V")),
    ("seg7", 5, Pins("AD18 AC18 AB18 AH19 AG19 AF18 AH18"), IOStandard("2.5 V")),
    ("seg7", 6, Pins("AA17 AB16 AA16 AB17 AB15 AA15 AC17"), IOStandard("2.5 V")),
    ("seg7", 7, Pins("AD17 AE17 AG17 AH17 AF17 AG18 AA14"), IOStandard("2.5 V")),
]


class NrvDE2SoC(DE2BaseSoC):
    def __init__(self, with_nrv_mmio=True, with_nrv_npu=False, **kwargs):
        kwargs["with_led_chaser"] = False
        DE2BaseSoC.__init__(self, **kwargs)
        platform = self.platform
        platform.add_extension(_extra_io)

        # CFU (tight coupling) ---------------------------------------------------------------
        if "cfu" in (self.cpu_variant or ""):
            nrv_litex.add_nrv_cfu_sources(platform)
            self.add_constant("NRV_HAS_CFU", 1)

        # MMIO dot4 (loose coupling) -----------------------------------------------------------
        if with_nrv_mmio:
            nrv_litex.add_nrv_dot4_mmio(self)

        # Student's own NPU over AXI4 ----------------------------------------------------------
        if with_nrv_npu:
            nrv_litex.add_nrv_npu_axi(self)

        # GPIO -> "Arduino-like" C API via generated csr.h -------------------------------------
        self.leds_r   = GPIOOut(platform.request_all("user_led"))
        self.leds_g   = GPIOOut(platform.request_all("user_led_g"))
        self.switches = GPIOIn(platform.request("user_sw"))
        self.keys     = GPIOIn(platform.request("user_key"), with_irq=True)
        if self.irq.enabled:
            self.irq.add("keys", use_loc_if_exists=True)
        seg = Cat(*[platform.request("seg7", i) for i in range(8)])
        self.seg7 = GPIOOut(seg, reset=(1 << 56) - 1)   # all segments off (active-low)


def main():
    from litex.build.parser import LiteXArgumentParser
    if "--cpu-variant" not in " ".join(sys.argv):
        sys.argv += ["--cpu-variant", "full+cfu"]
    parser = LiteXArgumentParser(platform=terasic_de2_115.Platform, description="NeuralRV (VexRiscv+LiteX) on DE2-115.")
    parser.add_target_argument("--sys-clk-freq",  default=50e6, type=float, help="System clock frequency.")
    parser.add_target_argument("--with-sdcard",   action="store_true",      help="Enable SD card.")
    parser.add_target_argument("--no-nrv-mmio",   action="store_true",      help="Do not add the nrv_dot4 MMIO peripheral.")
    parser.add_target_argument("--with-nrv-npu",  action="store_true",      help="Add the student's rtl/axi4_npu_slave.v (AXI4).")
    args = parser.parse_args()

    soc_args = parser.soc_argdict
    if "cfu" in (soc_args.get("cpu_variant") or "") and not soc_args.get("cpu_cfu"):
        soc_args["cpu_cfu"] = nrv_litex.nrv_cfu_path()

    soc = NrvDE2SoC(
        sys_clk_freq  = args.sys_clk_freq,
        with_sdcard   = args.with_sdcard,
        with_nrv_mmio = not args.no_nrv_mmio,
        with_nrv_npu  = args.with_nrv_npu,
        **soc_args,
    )
    builder = Builder(soc, **parser.builder_argdict)
    if args.build:
        builder.build(**parser.toolchain_argdict)
    else:
        # Generate Verilog + Quartus project files + BIOS without running Quartus.
        builder.build(**parser.toolchain_argdict, run=False)

    if args.load:
        prog = soc.platform.create_programmer()
        prog.load_bitstream(builder.get_bitstream_filename(mode="sram"))


if __name__ == "__main__":
    main()
