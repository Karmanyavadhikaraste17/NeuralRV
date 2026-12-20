// -----------------------------------------------------------------------
// soc_top.v - PHASE 2 (single-cycle CPU) SoC, data path upgraded to
// true AXI4 to match soc_top_pipeline.v. Everything now sits behind a
// REAL, handshake-driven bus - AXI4-Lite for instruction fetch and
// GPIO (neither ever needs to burst), true AXI4 (burst-capable) for
// the data RAM path:
//
//   cpu_core --(request/response, waits on imem_valid & dmem_done)-->
//       axi4lite_master_bridge (genuine AXI4 master FSM)
//           --(AXI4-Lite, instruction, read-only)--> imem_axi_slave
//           --(true AXI4, data, read/write)--> axi4lite_interconnect
//                                                  --> data_mem_axi_slave (burst-capable)
//                                                  --> gpio_axi_slave (AXI4-Lite)
//
// Address map (bit 31 selects GPIO vs RAM), enforced by the interconnect:
//   0x0000_0000 - 0x7FFF_FFFF : data RAM
//   0x8000_0000 - 0xFFFF_FFFF : GPIO
//
// cpu_core (single-cycle) still only ever issues one single-beat
// transaction at a time, so behavior is unchanged from the AXI4-Lite
// version - the data RAM slave and interconnect can now also accept a
// genuine multi-beat burst from a future DMA/accelerator master without
// further rework, exactly like the pipelined SoC.
// -----------------------------------------------------------------------
module soc_top #(
    parameter IMEM_WORDS = 1024,
    parameter DMEM_WORDS = 1024,
    parameter GPIO_WIDTH = 32,
    parameter ID_WIDTH   = 4,
    parameter FIRMWARE_HEX = "program.hex"
) (
    input  wire clk,
    input  wire rst_n,
    output wire [GPIO_WIDTH-1:0] gpio_oe,
    output wire [GPIO_WIDTH-1:0] gpio_out,
    input  wire [GPIO_WIDTH-1:0] gpio_in
);
    // ---- cpu_core <-> bridge ----
    wire [31:0] imem_addr, imem_rdata;
    wire        imem_valid;
    wire [31:0] dmem_addr, dmem_wdata, dmem_rdata;
    wire        dmem_we, dmem_re, dmem_done;

    cpu_core u_cpu (
        .clk(clk), .rst_n(rst_n),
        .imem_addr(imem_addr), .imem_rdata(imem_rdata), .imem_valid(imem_valid),
        .dmem_addr(dmem_addr), .dmem_wdata(dmem_wdata),
        .dmem_we(dmem_we), .dmem_re(dmem_re),
        .dmem_rdata(dmem_rdata), .dmem_done(dmem_done)
    );

    // ================= AXI4-Lite instruction port (unchanged) =================
    wire [31:0] AXI_I_ARADDR;  wire AXI_I_ARVALID, AXI_I_ARREADY;
    wire [31:0] AXI_I_RDATA;   wire [1:0] AXI_I_RRESP; wire AXI_I_RVALID, AXI_I_RREADY;

    // ================= true AXI4 data port =================
    wire [31:0] AXI_D_AWADDR;  wire [ID_WIDTH-1:0] AXI_D_AWID; wire [7:0] AXI_D_AWLEN;
    wire [2:0]  AXI_D_AWSIZE;  wire [1:0] AXI_D_AWBURST; wire AXI_D_AWVALID, AXI_D_AWREADY;
    wire [31:0] AXI_D_WDATA;   wire [3:0] AXI_D_WSTRB; wire AXI_D_WLAST; wire AXI_D_WVALID, AXI_D_WREADY;
    wire [ID_WIDTH-1:0] AXI_D_BID; wire [1:0] AXI_D_BRESP; wire AXI_D_BVALID, AXI_D_BREADY;
    wire [31:0] AXI_D_ARADDR;  wire [ID_WIDTH-1:0] AXI_D_ARID; wire [7:0] AXI_D_ARLEN;
    wire [2:0]  AXI_D_ARSIZE;  wire [1:0] AXI_D_ARBURST; wire AXI_D_ARVALID, AXI_D_ARREADY;
    wire [31:0] AXI_D_RDATA;   wire [ID_WIDTH-1:0] AXI_D_RID; wire [1:0] AXI_D_RRESP;
    wire        AXI_D_RLAST;   wire AXI_D_RVALID, AXI_D_RREADY;

    axi4lite_master_bridge #(.ID_WIDTH(ID_WIDTH)) u_bridge (
        .clk(clk), .rst_n(rst_n),
        .imem_addr(imem_addr), .imem_rdata(imem_rdata), .imem_valid(imem_valid),
        .dmem_addr(dmem_addr), .dmem_wdata(dmem_wdata),
        .dmem_we(dmem_we), .dmem_re(dmem_re),
        .dmem_rdata(dmem_rdata), .dmem_done(dmem_done),

        .M_I_ARADDR(AXI_I_ARADDR), .M_I_ARVALID(AXI_I_ARVALID), .M_I_ARREADY(AXI_I_ARREADY),
        .M_I_RDATA(AXI_I_RDATA),   .M_I_RRESP(AXI_I_RRESP), .M_I_RVALID(AXI_I_RVALID), .M_I_RREADY(AXI_I_RREADY),

        .M_D_AWADDR(AXI_D_AWADDR), .M_D_AWID(AXI_D_AWID), .M_D_AWLEN(AXI_D_AWLEN),
        .M_D_AWSIZE(AXI_D_AWSIZE), .M_D_AWBURST(AXI_D_AWBURST),
        .M_D_AWVALID(AXI_D_AWVALID), .M_D_AWREADY(AXI_D_AWREADY),
        .M_D_WDATA(AXI_D_WDATA),   .M_D_WSTRB(AXI_D_WSTRB), .M_D_WLAST(AXI_D_WLAST),
        .M_D_WVALID(AXI_D_WVALID), .M_D_WREADY(AXI_D_WREADY),
        .M_D_BID(AXI_D_BID), .M_D_BRESP(AXI_D_BRESP), .M_D_BVALID(AXI_D_BVALID), .M_D_BREADY(AXI_D_BREADY),
        .M_D_ARADDR(AXI_D_ARADDR), .M_D_ARID(AXI_D_ARID), .M_D_ARLEN(AXI_D_ARLEN),
        .M_D_ARSIZE(AXI_D_ARSIZE), .M_D_ARBURST(AXI_D_ARBURST),
        .M_D_ARVALID(AXI_D_ARVALID), .M_D_ARREADY(AXI_D_ARREADY),
        .M_D_RDATA(AXI_D_RDATA), .M_D_RID(AXI_D_RID), .M_D_RRESP(AXI_D_RRESP), .M_D_RLAST(AXI_D_RLAST),
        .M_D_RVALID(AXI_D_RVALID), .M_D_RREADY(AXI_D_RREADY)
    );

    // ---- instruction memory, AXI4-Lite slave (unchanged) ----
    imem_axi_slave #(
        .DEPTH_WORDS(IMEM_WORDS), .HEXFILE(FIRMWARE_HEX)
    ) u_imem (
        .clk(clk), .rst_n(rst_n),
        .S_ARADDR(AXI_I_ARADDR), .S_ARVALID(AXI_I_ARVALID), .S_ARREADY(AXI_I_ARREADY),
        .S_RDATA(AXI_I_RDATA),   .S_RRESP(AXI_I_RRESP), .S_RVALID(AXI_I_RVALID), .S_RREADY(AXI_I_RREADY)
    );

    // ================= slave 0: data RAM (true AXI4, burst-capable) =================
    wire [31:0] S0_AWADDR; wire [ID_WIDTH-1:0] S0_AWID; wire [7:0] S0_AWLEN;
    wire [2:0]  S0_AWSIZE; wire [1:0] S0_AWBURST; wire S0_AWVALID, S0_AWREADY;
    wire [31:0] S0_WDATA;  wire [3:0] S0_WSTRB; wire S0_WLAST; wire S0_WVALID, S0_WREADY;
    wire [ID_WIDTH-1:0] S0_BID; wire [1:0] S0_BRESP; wire S0_BVALID, S0_BREADY;
    wire [31:0] S0_ARADDR; wire [ID_WIDTH-1:0] S0_ARID; wire [7:0] S0_ARLEN;
    wire [2:0]  S0_ARSIZE; wire [1:0] S0_ARBURST; wire S0_ARVALID, S0_ARREADY;
    wire [31:0] S0_RDATA;  wire [ID_WIDTH-1:0] S0_RID; wire [1:0] S0_RRESP;
    wire        S0_RLAST;  wire S0_RVALID, S0_RREADY;

    // ================= slave 1: GPIO (unchanged AXI4-Lite) =================
    wire [31:0] S1_AWADDR; wire S1_AWVALID, S1_AWREADY;
    wire [31:0] S1_WDATA;  wire [3:0] S1_WSTRB; wire S1_WVALID, S1_WREADY;
    wire [1:0]  S1_BRESP;  wire S1_BVALID, S1_BREADY;
    wire [31:0] S1_ARADDR; wire S1_ARVALID, S1_ARREADY;
    wire [31:0] S1_RDATA;  wire [1:0] S1_RRESP; wire S1_RVALID, S1_RREADY;

    axi4lite_interconnect #(.ID_WIDTH(ID_WIDTH)) u_ic (
        .clk(clk), .rst_n(rst_n),

        .M_AWADDR(AXI_D_AWADDR), .M_AWID(AXI_D_AWID), .M_AWLEN(AXI_D_AWLEN),
        .M_AWSIZE(AXI_D_AWSIZE), .M_AWBURST(AXI_D_AWBURST),
        .M_AWVALID(AXI_D_AWVALID), .M_AWREADY(AXI_D_AWREADY),
        .M_WDATA(AXI_D_WDATA),   .M_WSTRB(AXI_D_WSTRB), .M_WLAST(AXI_D_WLAST),
        .M_WVALID(AXI_D_WVALID), .M_WREADY(AXI_D_WREADY),
        .M_BID(AXI_D_BID), .M_BRESP(AXI_D_BRESP), .M_BVALID(AXI_D_BVALID), .M_BREADY(AXI_D_BREADY),
        .M_ARADDR(AXI_D_ARADDR), .M_ARID(AXI_D_ARID), .M_ARLEN(AXI_D_ARLEN),
        .M_ARSIZE(AXI_D_ARSIZE), .M_ARBURST(AXI_D_ARBURST),
        .M_ARVALID(AXI_D_ARVALID), .M_ARREADY(AXI_D_ARREADY),
        .M_RDATA(AXI_D_RDATA), .M_RID(AXI_D_RID), .M_RRESP(AXI_D_RRESP), .M_RLAST(AXI_D_RLAST),
        .M_RVALID(AXI_D_RVALID), .M_RREADY(AXI_D_RREADY),

        .S0_AWADDR(S0_AWADDR), .S0_AWID(S0_AWID), .S0_AWLEN(S0_AWLEN),
        .S0_AWSIZE(S0_AWSIZE), .S0_AWBURST(S0_AWBURST),
        .S0_AWVALID(S0_AWVALID), .S0_AWREADY(S0_AWREADY),
        .S0_WDATA(S0_WDATA),   .S0_WSTRB(S0_WSTRB), .S0_WLAST(S0_WLAST),
        .S0_WVALID(S0_WVALID), .S0_WREADY(S0_WREADY),
        .S0_BID(S0_BID), .S0_BRESP(S0_BRESP), .S0_BVALID(S0_BVALID), .S0_BREADY(S0_BREADY),
        .S0_ARADDR(S0_ARADDR), .S0_ARID(S0_ARID), .S0_ARLEN(S0_ARLEN),
        .S0_ARSIZE(S0_ARSIZE), .S0_ARBURST(S0_ARBURST),
        .S0_ARVALID(S0_ARVALID), .S0_ARREADY(S0_ARREADY),
        .S0_RDATA(S0_RDATA), .S0_RID(S0_RID), .S0_RRESP(S0_RRESP), .S0_RLAST(S0_RLAST),
        .S0_RVALID(S0_RVALID), .S0_RREADY(S0_RREADY),

        .S1_AWADDR(S1_AWADDR), .S1_AWVALID(S1_AWVALID), .S1_AWREADY(S1_AWREADY),
        .S1_WDATA(S1_WDATA),   .S1_WSTRB(S1_WSTRB), .S1_WVALID(S1_WVALID), .S1_WREADY(S1_WREADY),
        .S1_BRESP(S1_BRESP),   .S1_BVALID(S1_BVALID), .S1_BREADY(S1_BREADY),
        .S1_ARADDR(S1_ARADDR), .S1_ARVALID(S1_ARVALID), .S1_ARREADY(S1_ARREADY),
        .S1_RDATA(S1_RDATA),   .S1_RRESP(S1_RRESP), .S1_RVALID(S1_RVALID), .S1_RREADY(S1_RREADY)
    );

    data_mem_axi_slave #(.DEPTH_WORDS(DMEM_WORDS), .ID_WIDTH(ID_WIDTH)) u_dmem (
        .clk(clk), .rst_n(rst_n),
        .S_AWADDR(S0_AWADDR), .S_AWID(S0_AWID), .S_AWLEN(S0_AWLEN),
        .S_AWSIZE(S0_AWSIZE), .S_AWBURST(S0_AWBURST),
        .S_AWVALID(S0_AWVALID), .S_AWREADY(S0_AWREADY),
        .S_WDATA(S0_WDATA),   .S_WSTRB(S0_WSTRB), .S_WLAST(S0_WLAST),
        .S_WVALID(S0_WVALID), .S_WREADY(S0_WREADY),
        .S_BID(S0_BID), .S_BRESP(S0_BRESP), .S_BVALID(S0_BVALID), .S_BREADY(S0_BREADY),
        .S_ARADDR(S0_ARADDR), .S_ARID(S0_ARID), .S_ARLEN(S0_ARLEN),
        .S_ARSIZE(S0_ARSIZE), .S_ARBURST(S0_ARBURST),
        .S_ARVALID(S0_ARVALID), .S_ARREADY(S0_ARREADY),
        .S_RDATA(S0_RDATA), .S_RID(S0_RID), .S_RRESP(S0_RRESP), .S_RLAST(S0_RLAST),
        .S_RVALID(S0_RVALID), .S_RREADY(S0_RREADY)
    );

    gpio_axi_slave #(.WIDTH(GPIO_WIDTH)) u_gpio (
        .clk(clk), .rst_n(rst_n),
        .S_AWADDR(S1_AWADDR), .S_AWVALID(S1_AWVALID), .S_AWREADY(S1_AWREADY),
        .S_WDATA(S1_WDATA),   .S_WSTRB(S1_WSTRB), .S_WVALID(S1_WVALID), .S_WREADY(S1_WREADY),
        .S_BRESP(S1_BRESP),   .S_BVALID(S1_BVALID), .S_BREADY(S1_BREADY),
        .S_ARADDR(S1_ARADDR), .S_ARVALID(S1_ARVALID), .S_ARREADY(S1_ARREADY),
        .S_RDATA(S1_RDATA),   .S_RRESP(S1_RRESP), .S_RVALID(S1_RVALID), .S_RREADY(S1_RREADY),
        .gpio_oe(gpio_oe),
        .gpio_out(gpio_out),
        .gpio_in(gpio_in)
    );

endmodule
