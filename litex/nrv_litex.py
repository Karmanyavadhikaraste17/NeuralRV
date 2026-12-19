#
# nrv_litex.py -- NeuralRV helpers shared by the LiteX sim and board targets.
#
#   add_nrv_dot4_mmio(soc)   : loose-coupled INT8 dot-product peripheral (Wishbone)
#   nrv_cfu_path()           : path of the tight-coupled CFU (pass as cpu_cfu=...)
#   add_nrv_npu_axi(soc)     : the student's own rtl/axi4_npu_slave.v behind LiteX's
#                              Wishbone->AXI4 bridge (generated automatically by
#                              soc.bus.add_slave when given an AXIInterface).
#
# Both dot4 variants instantiate the SAME datapath rtl (litex/rtl/nrv_dot4_core.v).
#
import os

from migen import *

from litex.soc.interconnect import wishbone
from litex.soc.interconnect.axi import AXIInterface
from litex.soc.integration.soc import SoCRegion

LITEX_DIR = os.path.dirname(os.path.abspath(__file__))
REPO_DIR  = os.path.dirname(LITEX_DIR)
RTL_DIR   = os.path.join(LITEX_DIR, "rtl")

# Memory map (VexRiscv io_region is 0x8000_0000-0xFFFF_FFFF, i.e. uncached).
NRV_DOT4_BASE = 0x8200_0000
NRV_NPU_BASE  = 0x8300_0000


def nrv_cfu_path():
    return os.path.join(RTL_DIR, "cfu.v")


def add_nrv_cfu_sources(platform):
    # cfu.v itself is added by LiteX (cpu.add_cfu); add the shared core here.
    platform.add_source(os.path.join(RTL_DIR, "nrv_dot4_core.v"))


def add_nrv_dot4_mmio(soc, origin=NRV_DOT4_BASE, name="nrv_dot4"):
    platform = soc.platform
    platform.add_source(os.path.join(RTL_DIR, "nrv_dot4_core.v"))
    platform.add_source(os.path.join(RTL_DIR, "nrv_dot4_wb.v"))
    bus = wishbone.Interface(data_width=32, address_width=32, addressing="word")
    soc.bus.add_slave(name, bus, SoCRegion(origin=origin, size=0x1000, cached=False))
    soc.specials += Instance("nrv_dot4_wb",
        i_clk      = ClockSignal("sys"),
        i_rst      = ResetSignal("sys"),
        i_wb_adr   = bus.adr[0:30],
        i_wb_dat_w = bus.dat_w,
        o_wb_dat_r = bus.dat_r,
        i_wb_sel   = bus.sel,
        i_wb_cyc   = bus.cyc,
        i_wb_stb   = bus.stb,
        o_wb_ack   = bus.ack,
        i_wb_we    = bus.we,
        i_wb_cti   = bus.cti,
        i_wb_bte   = bus.bte,
        o_wb_err   = bus.err,
    )
    soc.add_constant("NRV_DOT4_BASE", origin)
    return bus


def add_nrv_npu_axi(soc, origin=NRV_NPU_BASE, name="nrv_npu"):
    """Student's own AXI4 NPU (rtl/axi4_npu_slave.v + its RAM/array) as a LiteX bus slave.

    LiteX sees an AXIInterface; soc.bus.add_slave() inserts the Wishbone->AXI4
    bridge. The NPU decodes addr[11:2], so it is given a 4 KiB window.
    """
    platform = soc.platform
    for f in ["axi4_npu_slave.v", "npu_systolic_array.v", "npu_local_ram.v"]:
        platform.add_source(os.path.join(REPO_DIR, "rtl", f))
    axi = AXIInterface(data_width=32, address_width=32, id_width=4)
    soc.bus.add_slave(name, axi, SoCRegion(origin=origin, size=0x1000, cached=False))
    irq = Signal()
    soc.specials += Instance("axi4_npu_slave",
        # RTL defaults are used (ARRAY_SIZE=4, DATA_WIDTH=8, ACCUM_WIDTH=32, ID_WIDTH=4).
        # Do NOT pass them as p_ params: migen emits sized literals (3'd4) and the RTL's
        # untyped parameters then truncate ARRAY_SIZE*DATA_WIDTH to 4 bits.
        i_clk       = ClockSignal("sys"),
        i_rst_n     = ~ResetSignal("sys"),
        # AW
        i_S_AWID    = axi.aw.id,
        i_S_AWADDR  = axi.aw.addr,  # NPU decodes addr[11:2] only
        i_S_AWLEN   = axi.aw.len,
        i_S_AWSIZE  = axi.aw.size,
        i_S_AWBURST = axi.aw.burst,
        i_S_AWLOCK  = axi.aw.lock,
        i_S_AWCACHE = axi.aw.cache,
        i_S_AWPROT  = axi.aw.prot,
        i_S_AWQOS   = axi.aw.qos,
        i_S_AWVALID = axi.aw.valid,
        o_S_AWREADY = axi.aw.ready,
        # W
        i_S_WDATA   = axi.w.data,
        i_S_WSTRB   = axi.w.strb,
        i_S_WLAST   = axi.w.last,
        i_S_WVALID  = axi.w.valid,
        o_S_WREADY  = axi.w.ready,
        # B
        o_S_BID     = axi.b.id,
        o_S_BRESP   = axi.b.resp,
        o_S_BVALID  = axi.b.valid,
        i_S_BREADY  = axi.b.ready,
        # AR
        i_S_ARID    = axi.ar.id,
        i_S_ARADDR  = axi.ar.addr,
        i_S_ARLEN   = axi.ar.len,
        i_S_ARSIZE  = axi.ar.size,
        i_S_ARBURST = axi.ar.burst,
        i_S_ARLOCK  = axi.ar.lock,
        i_S_ARCACHE = axi.ar.cache,
        i_S_ARPROT  = axi.ar.prot,
        i_S_ARQOS   = axi.ar.qos,
        i_S_ARVALID = axi.ar.valid,
        o_S_ARREADY = axi.ar.ready,
        # R
        o_S_RID     = axi.r.id,
        o_S_RDATA   = axi.r.data,
        o_S_RRESP   = axi.r.resp,
        o_S_RLAST   = axi.r.last,
        o_S_RVALID  = axi.r.valid,
        i_S_RREADY  = axi.r.ready,
        o_irq       = irq,
    )
    soc.add_constant("NRV_NPU_BASE", origin)
    # irq is returned unconnected: the benchmark polls STATUS (0x804). To use it,
    # wrap it in a LiteX EventManager (EventSourcePulse) and soc.irq.add() it.
    return axi, irq
