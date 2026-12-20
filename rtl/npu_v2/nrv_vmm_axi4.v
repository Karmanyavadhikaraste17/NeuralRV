// =============================================================================
// Module Name:   nrv_vmm_axi4
// Subsystem:     NeuralRV NPU v2 - SoC integration
// Purpose:       Drop-in AXI4 slave for the NeuralRV crossbar: identical port
//                list to rtl/axi4_npu_slave.v (S_AW*, S_W*, S_B*, S_AR*, S_R*,
//                irq) so it can replace u_npu in soc_top_pipeline.v (slot 4,
//                0x8000_3000 - 0x8000_3FFF) or be attached to a new slot.
//                = nrv_axi4_to_axil bridge + nrv_vmm_axil (default N=4,
//                1 KB WMEM + 1 KB XMEM -> 4 KB window).
//                v2.1: the port list is kept identical (drop-in), so the
//                accelerator's energy_level_in port is tied to 0 here: use the
//                ENERGY_LEVEL register (CTRL.LVL_SRC = 0). An SoC that wants a
//                hardware comparator input instantiates nrv_axi4_to_axil +
//                nrv_vmm_axil directly (as below) and connects energy_level_in.
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module nrv_vmm_axi4 #(
    parameter integer ID_WIDTH   = 4,
    parameter integer N          = 4,
    parameter integer WMEM_BYTES = 1024,
    parameter integer XMEM_BYTES = 1024,
    parameter integer MAXOUT     = 16,
    parameter integer COUNTERS   = 1,
    parameter integer PIPE_RECOMB = 1,
    parameter integer DP_RESET   = 0
) (
    input  wire                 clk,
    input  wire                 rst_n,
    input  wire [ID_WIDTH-1:0]  S_AWID,
    input  wire [31:0]          S_AWADDR,
    input  wire [7:0]           S_AWLEN,
    input  wire [2:0]           S_AWSIZE,
    input  wire [1:0]           S_AWBURST,
    input  wire                 S_AWLOCK,
    input  wire [3:0]           S_AWCACHE,
    input  wire [2:0]           S_AWPROT,
    input  wire [3:0]           S_AWQOS,
    input  wire                 S_AWVALID,
    output wire                 S_AWREADY,
    input  wire [31:0]          S_WDATA,
    input  wire [3:0]           S_WSTRB,
    input  wire                 S_WLAST,
    input  wire                 S_WVALID,
    output wire                 S_WREADY,
    output wire [ID_WIDTH-1:0]  S_BID,
    output wire [1:0]           S_BRESP,
    output wire                 S_BVALID,
    input  wire                 S_BREADY,
    input  wire [ID_WIDTH-1:0]  S_ARID,
    input  wire [31:0]          S_ARADDR,
    input  wire [7:0]           S_ARLEN,
    input  wire [2:0]           S_ARSIZE,
    input  wire [1:0]           S_ARBURST,
    input  wire                 S_ARLOCK,
    input  wire [3:0]           S_ARCACHE,
    input  wire [2:0]           S_ARPROT,
    input  wire [3:0]           S_ARQOS,
    input  wire                 S_ARVALID,
    output wire                 S_ARREADY,
    output wire [ID_WIDTH-1:0]  S_RID,
    output wire [31:0]          S_RDATA,
    output wire [1:0]           S_RRESP,
    output wire                 S_RLAST,
    output wire                 S_RVALID,
    input  wire                 S_RREADY,
    output wire                 irq
);
    wire [31:0] awaddr, wdata, araddr, rdata;
    wire [3:0]  wstrb;
    wire        awvalid, awready, wvalid, wready, bvalid, bready, arvalid, arready, rvalid, rready;
    wire [1:0]  bresp, rresp;

    nrv_axi4_to_axil #(.ID_WIDTH(ID_WIDTH)) u_bridge (
        .clk(clk), .rst_n(rst_n),
        .S_AWID(S_AWID), .S_AWADDR(S_AWADDR), .S_AWLEN(S_AWLEN), .S_AWBURST(S_AWBURST),
        .S_AWVALID(S_AWVALID), .S_AWREADY(S_AWREADY),
        .S_WDATA(S_WDATA), .S_WSTRB(S_WSTRB), .S_WVALID(S_WVALID), .S_WREADY(S_WREADY),
        .S_BID(S_BID), .S_BRESP(S_BRESP), .S_BVALID(S_BVALID), .S_BREADY(S_BREADY),
        .S_ARID(S_ARID), .S_ARADDR(S_ARADDR), .S_ARLEN(S_ARLEN), .S_ARBURST(S_ARBURST),
        .S_ARVALID(S_ARVALID), .S_ARREADY(S_ARREADY),
        .S_RID(S_RID), .S_RDATA(S_RDATA), .S_RRESP(S_RRESP), .S_RLAST(S_RLAST),
        .S_RVALID(S_RVALID), .S_RREADY(S_RREADY),
        .m_awaddr(awaddr), .m_awvalid(awvalid), .m_awready(awready),
        .m_wdata(wdata), .m_wstrb(wstrb), .m_wvalid(wvalid), .m_wready(wready),
        .m_bresp(bresp), .m_bvalid(bvalid), .m_bready(bready),
        .m_araddr(araddr), .m_arvalid(arvalid), .m_arready(arready),
        .m_rdata(rdata), .m_rresp(rresp), .m_rvalid(rvalid), .m_rready(rready));

    nrv_vmm_axil #(.N(N), .WMEM_BYTES(WMEM_BYTES), .XMEM_BYTES(XMEM_BYTES), .MAXOUT(MAXOUT),
                   .COUNTERS(COUNTERS), .PIPE_RECOMB(PIPE_RECOMB), .DP_RESET(DP_RESET)) u_vmm (
        .clk(clk), .rst_n(rst_n),
        .s_axil_awaddr(awaddr), .s_axil_awvalid(awvalid), .s_axil_awready(awready),
        .s_axil_wdata(wdata), .s_axil_wstrb(wstrb), .s_axil_wvalid(wvalid), .s_axil_wready(wready),
        .s_axil_bresp(bresp), .s_axil_bvalid(bvalid), .s_axil_bready(bready),
        .s_axil_araddr(araddr), .s_axil_arvalid(arvalid), .s_axil_arready(arready),
        .s_axil_rdata(rdata), .s_axil_rresp(rresp), .s_axil_rvalid(rvalid), .s_axil_rready(rready),
        .irq(irq), .energy_level_in(16'd0));

    // AXI4 side-band signals not needed by a register/SRAM slave
    /* verilator lint_off UNUSEDSIGNAL */
    wire unused_ok = &{1'b0, S_AWSIZE, S_AWLOCK, S_AWCACHE, S_AWPROT, S_AWQOS, S_WLAST,
                       S_ARSIZE, S_ARLOCK, S_ARCACHE, S_ARPROT, S_ARQOS};
    /* verilator lint_on UNUSEDSIGNAL */
endmodule

`default_nettype wire
