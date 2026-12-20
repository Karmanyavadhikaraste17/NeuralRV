#!/usr/bin/env python3
#
# de2_115_nrv.py -- "nrv_soc" on Terasic DE2-115 (Cyclone IV E EP4CE115F29C7):
#   VexRiscv full+cfu + LiteX (litex-boards terasic_de2_115: 50 MHz, 128 MB SDRAM, RS-232 UART)
#   + the student's npu_v2 on BOTH ports (litex/nrv_soc.py):
#       loose : nrv_vmm_axil at 0x8400_0000 (AXI-Lite behind LiteX's Wishbone bridge), IRQ
#       tight : nrv_cfu_top.v ('module Cfu') as the VexRiscv CFU
#   + DMA, Arduino-style GPIO (pin n: LED n out / switch n in), 8x 7-seg, I2C, SPI, timer0.
#
#   python3 de2_115_nrv.py                     # generate Verilog + Quartus .qsf/.sdc + BIOS (no Quartus)
#   python3 de2_115_nrv.py --build             # + Quartus compile (quartus_sh in PATH)
#   python3 de2_115_nrv.py --load              # JTAG-program the .sof (USB-Blaster)
#   python3 de2_115_nrv.py --with-dot4         # also the older nrv_dot4 MMIO experiment (litex/rtl)
#
# GPIO pin map (sdk/targets/litex/include/nrv_config.h):
#   out 0..8 -> LEDG0..8, out 9..26 -> LEDR0..17
#   in  0..17 <- SW0..17, in 28..31 <- KEY0..3 (pressed = 1)
# I2C (INA226 / accelerometer) and SPI on the 40-pin GPIO header JP5 (3.3 V):
#   GPIO[0]=SCL AB22, GPIO[1]=SDA AC15, GPIO[2]=SCLK AB21, GPIO[3]=MOSI Y17, GPIO[4]=MISO AC21,
#   GPIO[5]=CS_n Y16.  Pin numbers from the DE2-115 user manual table "GPIO pin assignments";
#   CHECK them against your manual revision before wiring a sensor. Add 4.7 k pull-ups on SCL/SDA.
#
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))

from migen import *

from litex.build.generic_platform import Pins, IOStandard, Subsignal
from litex.soc.integration.builder import Builder

from litex_boards.platforms import terasic_de2_115
from litex_boards.targets.terasic_de2_115 import BaseSoC as DE2BaseSoC

import nrv_soc
from portable import make_portable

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
    ("user_key", 0, Pins("M23 M21 N21 R24"), IOStandard("2.5 V")),
    ("seg7", 0, Pins("G18 F22 E17 L26 L25 J22 H22"),  IOStandard("2.5 V")),
    ("seg7", 1, Pins("M24 Y22 W21 W22 W25 U23 U24"),  IOStandard("2.5 V")),
    ("seg7", 2, Pins("AA25 AA26 Y25 W26 Y26 W27 W28"), IOStandard("2.5 V")),
    ("seg7", 3, Pins("V21 U21 AB20 AA21 AD24 AF23 Y19"), IOStandard("2.5 V")),
    ("seg7", 4, Pins("AB19 AA19 AG21 AH21 AE19 AF19 AE18"), IOStandard("2.5 V")),
    ("seg7", 5, Pins("AD18 AC18 AB18 AH19 AG19 AF18 AH18"), IOStandard("2.5 V")),
    ("seg7", 6, Pins("AA17 AB16 AA16 AB17 AB15 AA15 AC17"), IOStandard("2.5 V")),
    ("seg7", 7, Pins("AD17 AE17 AG17 AH17 AF17 AG18 AA14"), IOStandard("2.5 V")),
    ("nrv_i2c", 0,
        Subsignal("scl", Pins("AB22")),
        Subsignal("sda", Pins("AC15")),
        IOStandard("3.3-V LVTTL")),
    ("nrv_spi", 0,
        Subsignal("clk",  Pins("AB21")),
        Subsignal("mosi", Pins("Y17")),
        Subsignal("miso", Pins("AC21")),
        Subsignal("cs_n", Pins("Y16")),
        IOStandard("3.3-V LVTTL")),
]


class NrvDE2SoC(DE2BaseSoC):
    def __init__(self, with_dot4=False, **kwargs):
        kwargs["with_led_chaser"] = False
        DE2BaseSoC.__init__(self, **kwargs)
        platform = self.platform
        platform.add_extension(_extra_io)

        ledg = Cat(*[platform.request("user_led_g", i) for i in range(9)])
        ledr = Cat(*[platform.request("user_led", i) for i in range(18)])
        sw   = platform.request("user_sw")
        key  = platform.request("user_key")
        gpio_out = Cat(ledg, ledr)                                    # 27 bits
        gpio_in  = Cat(sw, Constant(0, 10), ~key)                     # 0..17 SW, 28..31 KEY
        seg = Cat(*[platform.request("seg7", i) for i in range(8)])
        nrv_soc.add_nrv_soc(self, gpio_out=gpio_out, gpio_in=gpio_in, seg7_pads=seg,
                            seg7_active_low=True,
                            i2c_pads=platform.request("nrv_i2c"),
                            spi_pads=platform.request("nrv_spi"))
        if with_dot4:
            import nrv_litex
            nrv_litex.add_nrv_dot4_mmio(self)


def main():
    from litex.build.parser import LiteXArgumentParser
    if "--cpu-variant" not in " ".join(sys.argv):
        sys.argv += ["--cpu-variant", "full+cfu"]
    parser = LiteXArgumentParser(platform=terasic_de2_115.Platform,
                                 description="NeuralRV nrv_soc (VexRiscv+LiteX+npu_v2) on DE2-115.")
    parser.add_target_argument("--sys-clk-freq", default=50e6, type=float, help="System clock frequency.")
    parser.add_target_argument("--with-sdcard",  action="store_true", help="Enable SD card.")
    parser.add_target_argument("--with-dot4",    action="store_true", help="Also add the nrv_dot4 MMIO experiment.")
    args = parser.parse_args()

    soc_args = parser.soc_argdict
    if "cfu" in (soc_args.get("cpu_variant") or "") and not soc_args.get("cpu_cfu"):
        soc_args["cpu_cfu"] = nrv_soc.nrv_cfu_top_path()

    soc = NrvDE2SoC(sys_clk_freq=args.sys_clk_freq, with_sdcard=args.with_sdcard,
                    with_dot4=args.with_dot4, **soc_args)
    builder = Builder(soc, **parser.builder_argdict)
    builder.build(**parser.toolchain_argdict, run=args.build)
    if not args.build:
        # generation only: make gateware/ self-contained (relative RTL paths) so it can be
        # copied to / opened from Windows Quartus or Vivado (see litex/README.md section 0)
        files = make_portable(os.path.join(builder.output_dir, "gateware"))
        print(f"[nrv] portable project: {len(files)} RTL files copied to gateware/src/")
    if args.load:
        prog = soc.platform.create_programmer()
        prog.load_bitstream(builder.get_bitstream_filename(mode="sram"))


if __name__ == "__main__":
    main()
