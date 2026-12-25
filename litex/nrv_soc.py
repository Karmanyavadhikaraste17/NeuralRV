#
# nrv_soc.py -- "nrv_soc": the NeuralRV main platform on VexRiscv + LiteX.
#
#   CPU   : VexRiscv full+cfu (RV32IM, I$/D$ 4 KiB, CfuPlugin)
#   NPU   : the student's rtl/npu_v2 adaptive VMM, attached TWICE (same RTL, same arithmetic):
#             loose : nrv_vmm_axil  (AXI4-Lite slave on the LiteX bus, Wishbone->AXI-Lite bridge
#                     inserted by LiteX)      at NRV_VMM_BASE = 0x8400_0000, IRQ "vmm_irq"
#             tight : nrv_cfu_top.v ('module Cfu') + nrv_vmm_cfu as the VexRiscv CFU
#   DMA   : optional LiteX WishboneDMAReader -> WishboneDMAWriter mem-to-mem copier ("nrv_dma"),
#           used to move weights/activations into the VMM SRAMs without the CPU.
#   I/O   : nrv_gpio  (32-bit DIR/OUT/IN, "pin n output drives LED n, input reads switch/key n")
#           nrv_seg7  (8 x 7-seg raw segments, active-high in software, inverted for DE2-115)
#           i2c0      (LiteX bit-bang I2C master: INA226 power monitor, accelerometer)
#           spi0      (LiteX SPIMaster, 8-bit, mode 0)
#           timer0, uart (LiteX defaults), ctrl, identifier
#
# Used by litex/sim/nrv_soc_sim.py (Verilator), litex/boards/de2_115_nrv.py and
# litex/boards/arty_nrv.py. The NPU RTL directory can be overridden with the environment
# variable NRV_NPU_V2_DIR (default: <repo>/rtl/npu_v2).
#
import os

from migen import *
from migen.genlib.cdc import MultiReg

from litex.gen import LiteXModule
from litex.soc.interconnect import wishbone
from litex.soc.interconnect.axi import AXILiteInterface
from litex.soc.interconnect.csr import CSRStorage, CSRStatus, CSRField
from litex.soc.interconnect.csr_eventmanager import EventManager, EventSourceLevel, EventSourceProcess
from litex.soc.integration.soc import SoCRegion
from litex.soc.cores.bitbang import I2CMaster, I2CMasterSim
from litex.soc.cores.spi.spi_master import SPIMaster
from litex.soc.cores.dma import WishboneDMAReader, WishboneDMAWriter

LITEX_DIR = os.path.dirname(os.path.abspath(__file__))
REPO_DIR  = os.path.dirname(LITEX_DIR)

NRV_VMM_BASE = 0x8400_0000
NRV_VMM_N          = 4        # 4 rows x 4 lanes = 16 multipliers; the CFU has 4 lanes = 4 multipliers
NRV_VMM_WMEM_BYTES = 4096     # holds every vibration-CNN conv layer resident (max 3 KB)
NRV_VMM_XMEM_BYTES = 1024


def npu_v2_dir():
    return os.path.abspath(os.environ.get("NRV_NPU_V2_DIR", os.path.join(REPO_DIR, "rtl", "npu_v2")))


def nrv_cfu_top_path():
    """File for cpu_cfu= (contains 'module Cfu')."""
    return os.path.join(npu_v2_dir(), "nrv_cfu_top.v")


def add_nrv_cfu_sources(platform):
    d = npu_v2_dir()
    for f in ["nrv_vmm_cfu.v", "nrv_requant.v", "nrv_confidence.v"]:
        platform.add_source(os.path.join(d, f))


# ---------------------------------------------------------------------------------------------
# Loose port: nrv_vmm_axil on the LiteX bus
# ---------------------------------------------------------------------------------------------
class NrvVMMIrq(LiteXModule):
    """EventManager around the VMM's level IRQ (STATUS.DONE & CTRL.IRQ_EN).
    Clear the source in the VMM (STATUS W1C), the EventSourceLevel follows.
    Also holds 'energy_level' (16 bit) -> the VMM's energy_level_in port (npu_v2 v2.1,
    used when CTRL.LVL_SRC = 1): firmware writes the INA226 / battery reading here, so the
    level reaches the accelerator without a bus write into the VMM itself."""
    def __init__(self, irq):
        self._energy_level = CSRStorage(16, description="Energy level for npu_v2 energy_level_in (CTRL.LVL_SRC=1).")
        self.energy_level = self._energy_level.storage
        self.ev = EventManager()
        self.ev.done = EventSourceLevel()
        self.ev.finalize()
        self.comb += self.ev.done.trigger.eq(irq)


def add_nrv_vmm_axil(soc, origin=NRV_VMM_BASE, n=NRV_VMM_N,
                     wmem_bytes=NRV_VMM_WMEM_BYTES, xmem_bytes=NRV_VMM_XMEM_BYTES, with_irq=True):
    platform = soc.platform
    d = npu_v2_dir()
    for f in ["nrv_vmm_axil.v", "nrv_vmm_core.v", "nrv_vmm_row.v", "nrv_icg.v",
              "nrv_requant.v", "nrv_confidence.v", "nrv_sram_bw.v"]:
        platform.add_source(os.path.join(d, f))
    memwin = max(1024, wmem_bytes, xmem_bytes)
    size   = 4 * memwin
    axil = AXILiteInterface(data_width=32, address_width=32)
    soc.bus.add_slave("vmm", axil, SoCRegion(origin=origin, size=size, cached=False))
    irq = Signal()
    ctl = NrvVMMIrq(irq)
    # v2.1 added the energy_level_in port; older npu_v2 (v2.0) has none -> detect from the RTL.
    has_level = "energy_level_in" in open(os.path.join(d, "nrv_vmm_axil.v")).read()
    extra = dict(i_energy_level_in=ctl.energy_level) if has_level else {}
    soc.specials += Instance("nrv_vmm_axil",
        **extra,
        # 'parameter integer' in the RTL, so migen's sized literals are safe here.
        p_N              = n,
        p_WMEM_BYTES     = wmem_bytes,
        p_XMEM_BYTES     = xmem_bytes,
        i_clk            = ClockSignal("sys"),
        i_rst_n          = ~ResetSignal("sys"),
        i_s_axil_awaddr  = axil.aw.addr,
        i_s_axil_awvalid = axil.aw.valid,
        o_s_axil_awready = axil.aw.ready,
        i_s_axil_wdata   = axil.w.data,
        i_s_axil_wstrb   = axil.w.strb,
        i_s_axil_wvalid  = axil.w.valid,
        o_s_axil_wready  = axil.w.ready,
        o_s_axil_bresp   = axil.b.resp,
        o_s_axil_bvalid  = axil.b.valid,
        i_s_axil_bready  = axil.b.ready,
        i_s_axil_araddr  = axil.ar.addr,
        i_s_axil_arvalid = axil.ar.valid,
        o_s_axil_arready = axil.ar.ready,
        o_s_axil_rdata   = axil.r.data,
        o_s_axil_rresp   = axil.r.resp,
        o_s_axil_rvalid  = axil.r.valid,
        i_s_axil_rready  = axil.r.ready,
        o_irq            = irq,
    )
    # mem.h gets VMM_BASE / VMM_SIZE from the region. Constants use an NRV_SOC_ prefix so they
    # never collide with rtl/npu_v2/nrv_vmm_regs.h (which has a fixed 1 KB MEMWIN default).
    soc.add_constant("NRV_SOC_VMM_MEMWIN", memwin)
    soc.add_constant("NRV_SOC_VMM_N", n)
    soc.add_constant("NRV_SOC_VMM_WMEM_BYTES", wmem_bytes)
    soc.add_constant("NRV_SOC_VMM_XMEM_BYTES", xmem_bytes)
    soc.vmm_irq = ctl
    if with_irq:
        if soc.irq.enabled:
            soc.irq.add("vmm_irq", use_loc_if_exists=True)
    return axil, irq


# ---------------------------------------------------------------------------------------------
# Optional mem-to-mem DMA (LiteX WishboneDMAReader -> WishboneDMAWriter)
# ---------------------------------------------------------------------------------------------
class NrvDMA(LiteXModule):
    """Copies <length> bytes from reader.base to writer.base (word aligned).
    Program: writer base/length/enable=1, then reader base/length/enable=1, poll reader done &
    writer done, then disable both. Both directions go through the SoC crossbar, so the
    target can be main RAM or the VMM WMEM/XMEM windows."""
    def __init__(self, soc):
        rd_bus = wishbone.Interface(data_width=32, address_width=32, addressing="word")
        wr_bus = wishbone.Interface(data_width=32, address_width=32, addressing="word")
        self.reader = WishboneDMAReader(rd_bus, with_csr=True)
        self.writer = WishboneDMAWriter(wr_bus, with_csr=True)
        self.comb += self.reader.source.connect(self.writer.sink)
        soc.bus.add_master(name="nrv_dma_rd", master=rd_bus)
        soc.bus.add_master(name="nrv_dma_wr", master=wr_bus)


# ---------------------------------------------------------------------------------------------
# GPIO with Arduino-style per-pin direction
# ---------------------------------------------------------------------------------------------
class NrvGPIO(LiteXModule):
    """32 pins. dir=1: output, the pin drives out_pads[n] (LED). dir=0: input, in reads
    in_pads[n] (switch / key / header). Reading 'in' of an output pin returns its out value.
    'in' is synchronised (2 FF). An optional rising-edge IRQ on any input pin (ev.change)."""
    def __init__(self, out_pads=None, in_pads=None, with_irq=True):
        self._oe  = CSRStorage(32, description="Pin direction (1 = output).")
        self._out = CSRStorage(32, description="Output value.")
        self._in  = CSRStatus(32,  description="Pin value (output pins read back their out value).")
        self._irq_mask = CSRStorage(32, description="Rising-edge IRQ enable per input pin.")

        ext = Signal(32)
        if in_pads is not None:
            ext_raw = Signal(32)
            self.comb += ext_raw.eq(in_pads)
            self.specials += MultiReg(ext_raw, ext)
        self.ext_in = ext   # sim stimulus can drive this when no pads are given
        val = Signal(32)
        self.comb += val.eq((self._oe.storage & self._out.storage) | (~self._oe.storage & ext))
        self.comb += self._in.status.eq(val)
        if out_pads is not None:
            n = len(out_pads)
            self.comb += out_pads.eq(self._out.storage[:n] & self._oe.storage[:n])
        if with_irq:
            prev = Signal(32)
            self.sync += prev.eq(val)
            rise = Signal()
            self.comb += rise.eq(((val & ~prev) & self._irq_mask.storage & ~self._oe.storage) != 0)
            self.ev = EventManager()
            self.ev.change = EventSourceProcess(edge="rising")
            self.ev.finalize()
            self.comb += self.ev.change.trigger.eq(rise)


class NrvSeg7(LiteXModule):
    """8 digits x 7 segments, raw. lo = HEX3..HEX0, hi = HEX7..HEX4, 8 bits per digit,
    bit0..6 = segments a..g, 1 = lit. active_low inverts at the pads (DE2-115)."""
    def __init__(self, pads=None, active_low=True):
        self._lo = CSRStorage(32, description="HEX3..HEX0 (byte i = digit i, bit0=a .. bit6=g).")
        self._hi = CSRStorage(32, description="HEX7..HEX4.")
        if pads is not None:
            segs = []
            for d in range(8):
                src = self._lo.storage if d < 4 else self._hi.storage
                byte = src[8 * (d % 4): 8 * (d % 4) + 7]
                segs.append(~byte if active_low else byte)
            self.comb += pads.eq(Cat(*segs))


# ---------------------------------------------------------------------------------------------
# Everything at once
# ---------------------------------------------------------------------------------------------
def add_nrv_soc(soc, gpio_out=None, gpio_in=None, seg7_pads=None, seg7_active_low=True,
                i2c_pads=None, spi_pads=None, sim=False, with_vmm=True, with_dma=True,
                with_i2c=True, with_spi=True):
    """Adds the NeuralRV blocks to a LiteX SoC. The CPU's CFU (tight port) is selected with
    cpu_type='vexriscv', cpu_variant='full+cfu', cpu_cfu=nrv_cfu_top_path() when the SoC is
    constructed; this function adds the CFU's helper sources."""
    platform = soc.platform
    if "cfu" in (getattr(soc, "cpu_variant", "") or ""):
        add_nrv_cfu_sources(platform)
        soc.add_constant("NRV_HAS_CFU", 1)
    if with_vmm:
        add_nrv_vmm_axil(soc)
    if with_dma:
        soc.nrv_dma = NrvDMA(soc)
        soc.add_constant("NRV_HAS_DMA", 1)

    soc.nrv_gpio = NrvGPIO(out_pads=gpio_out, in_pads=gpio_in)
    if soc.irq.enabled:
        soc.irq.add("nrv_gpio", use_loc_if_exists=True)
    soc.nrv_seg7 = NrvSeg7(pads=seg7_pads, active_low=seg7_active_low)

    if with_i2c:
        if sim:
            pads = i2c_pads or Record(I2CMasterSim.pads_layout)
            soc.i2c0 = I2CMasterSim(pads)
            # No device on the simulated bus: open-drain line with pull-up.
            soc.comb += pads.sda_in.eq(pads.sda_out)
        else:
            soc.i2c0 = I2CMaster(i2c_pads)
        soc.add_constant("NRV_HAS_I2C", 1)
    if with_spi:
        if spi_pads is None:
            spi_pads = Record([("clk", 1), ("cs_n", 1), ("mosi", 1), ("miso", 1)])
            soc.comb += spi_pads.miso.eq(spi_pads.mosi)   # loopback (sim / unconnected)
            soc.add_constant("NRV_SPI_LOOPBACK", 1)
        soc.spi0 = SPIMaster(spi_pads, data_width=8, sys_clk_freq=soc.sys_clk_freq,
                             spi_clk_freq=min(1e6, soc.sys_clk_freq / 4), mode="raw")
        soc.add_constant("NRV_HAS_SPI", 1)
    soc.add_constant("NRV_SOC", 1)
    return soc
