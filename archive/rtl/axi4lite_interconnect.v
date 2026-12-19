// -----------------------------------------------------------------------
// axi4lite_interconnect.v
//
// Minimal 1-master, 2-slave AXI4-Lite interconnect for the data bus.
// Routes by address bit 31 (0 = data RAM, 1 = GPIO) - the exact same
// address map soc_top.v used in Phase 1, just now expressed as a proper
// AXI4-Lite address-decoded router instead of an ad-hoc mux.
//
//   0x0000_0000 - 0x7FFF_FFFF : data RAM  (data_mem_axi_slave)
//   0x8000_0000 - 0xFFFF_FFFF : GPIO      (gpio_axi_slave)
//
// Because the write-response (B) and read-data (R) channels arrive one
// cycle AFTER the address handshake, this module latches which slave
// was selected at address-accept time so the correct slave's B/R
// signals get muxed back to the master once they appear.
// -----------------------------------------------------------------------
module axi4lite_interconnect (
    input  wire        clk,
    input  wire        rst_n,

    // ---- master (CPU) side ----
    input  wire [31:0] M_AWADDR,
    input  wire [7:0]  M_AWLEN,
    input  wire [2:0]  M_AWSIZE,
    input  wire [1:0]  M_AWBURST,
    input  wire        M_AWVALID,
    output wire         M_AWREADY,

    input  wire [31:0] M_WDATA,
    input  wire [3:0]  M_WSTRB,
    input  wire        M_WLAST,
    input  wire        M_WVALID,
    output wire         M_WREADY,

    output wire [1:0]  M_BRESP,
    output wire         M_BVALID,
    input  wire         M_BREADY,

    input  wire [31:0] M_ARADDR,
    input  wire [7:0]  M_ARLEN,
    input  wire [2:0]  M_ARSIZE,
    input  wire [1:0]  M_ARBURST,
    input  wire        M_ARVALID,
    output wire         M_ARREADY,

    output wire [31:0] M_RDATA,
    output wire [1:0]  M_RRESP,
    output wire         M_RLAST,
    output wire         M_RVALID,
    input  wire         M_RREADY,

    // ---- slave 0: data RAM (full burst-capable AXI4 port) ----
    output wire [31:0] S0_AWADDR, output wire [7:0] S0_AWLEN, output wire [2:0] S0_AWSIZE, output wire [1:0] S0_AWBURST,
    output wire S0_AWVALID, input wire S0_AWREADY,
    output wire [31:0] S0_WDATA,  output wire [3:0] S0_WSTRB, output wire S0_WLAST, output wire S0_WVALID, input wire S0_WREADY,
    input  wire [1:0]  S0_BRESP,  input  wire S0_BVALID, output wire S0_BREADY,
    output wire [31:0] S0_ARADDR, output wire [7:0] S0_ARLEN, output wire [2:0] S0_ARSIZE, output wire [1:0] S0_ARBURST,
    output wire S0_ARVALID, input wire S0_ARREADY,
    input  wire [31:0] S0_RDATA,  input  wire [1:0] S0_RRESP, input wire S0_RLAST, input wire S0_RVALID, output wire S0_RREADY,

    // ---- slave 1: GPIO ----
    output wire [31:0] S1_AWADDR, output wire S1_AWVALID, input wire S1_AWREADY,
    output wire [31:0] S1_WDATA,  output wire [3:0] S1_WSTRB, output wire S1_WVALID, input wire S1_WREADY,
    input  wire [1:0]  S1_BRESP,  input  wire S1_BVALID, output wire S1_BREADY,
    output wire [31:0] S1_ARADDR, output wire S1_ARVALID, input wire S1_ARREADY,
    input  wire [31:0] S1_RDATA,  input  wire [1:0] S1_RRESP, input wire S1_RVALID, output wire S1_RREADY
);
    wire sel_w_gpio = M_AWADDR[31];
    wire sel_r_gpio = M_ARADDR[31];

    // ---- write address/data: fan out to both, gate VALID by decode ----
    assign S0_AWADDR = M_AWADDR;  assign S1_AWADDR = M_AWADDR;
    assign S0_AWLEN  = M_AWLEN;   assign S0_AWSIZE = M_AWSIZE;  assign S0_AWBURST = M_AWBURST;
    assign S0_AWVALID = M_AWVALID & ~sel_w_gpio;
    assign S1_AWVALID = M_AWVALID &  sel_w_gpio;

    assign S0_WDATA = M_WDATA;    assign S1_WDATA = M_WDATA;
    assign S0_WSTRB = M_WSTRB;    assign S1_WSTRB = M_WSTRB;
    assign S0_WLAST = M_WLAST;
    assign S0_WVALID = M_WVALID & ~sel_w_gpio;
    assign S1_WVALID = M_WVALID &  sel_w_gpio;

    assign M_AWREADY = sel_w_gpio ? S1_AWREADY : S0_AWREADY;
    assign M_WREADY  = sel_w_gpio ? S1_WREADY  : S0_WREADY;

    // ---- read address: fan out, gate VALID by decode ----
    assign S0_ARADDR = M_ARADDR;  assign S1_ARADDR = M_ARADDR;
    assign S0_ARLEN  = M_ARLEN;   assign S0_ARSIZE = M_ARSIZE;  assign S0_ARBURST = M_ARBURST;
    assign S0_ARVALID = M_ARVALID & ~sel_r_gpio;
    assign S1_ARVALID = M_ARVALID &  sel_r_gpio;
    assign M_ARREADY  = sel_r_gpio ? S1_ARREADY : S0_ARREADY;

    // ---- B and R channel routing needs to remember which slave was
    //      addressed, since the response arrives a cycle later ----
    reg sel_w_gpio_pending, sel_r_gpio_pending;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sel_w_gpio_pending <= 1'b0;
            sel_r_gpio_pending <= 1'b0;
        end else begin
            if (M_AWVALID & M_AWREADY) sel_w_gpio_pending <= sel_w_gpio;
            if (M_ARVALID & M_ARREADY) sel_r_gpio_pending <= sel_r_gpio;
        end
    end

    assign M_BVALID = sel_w_gpio_pending ? S1_BVALID : S0_BVALID;
    assign M_BRESP  = sel_w_gpio_pending ? S1_BRESP  : S0_BRESP;
    assign S0_BREADY = ~sel_w_gpio_pending & M_BREADY;
    assign S1_BREADY =  sel_w_gpio_pending & M_BREADY;

    assign M_RVALID = sel_r_gpio_pending ? S1_RVALID : S0_RVALID;
    assign M_RDATA  = sel_r_gpio_pending ? S1_RDATA  : S0_RDATA;
    assign M_RRESP  = sel_r_gpio_pending ? S1_RRESP  : S0_RRESP;
    // GPIO (S1) never issues a multi-beat burst, so RLAST is simply S0's
    // whenever S0 is the selected responder, and tied high (trivially
    // "last") whenever GPIO is - there is no GPIO burst state to track.
    assign M_RLAST  = sel_r_gpio_pending ? 1'b1      : S0_RLAST;
    assign S0_RREADY = ~sel_r_gpio_pending & M_RREADY;
    assign S1_RREADY =  sel_r_gpio_pending & M_RREADY;

endmodule
