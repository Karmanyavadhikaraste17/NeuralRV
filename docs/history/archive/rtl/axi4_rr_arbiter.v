`timescale 1ns/1ps

module axi4_rr_arbiter #(
    parameter ID_WIDTH = 4
) (
    input  wire clk,
    input  wire rst_n,

    // Master 0
    input  wire [ID_WIDTH-1:0] M0_AWID, input  wire [31:0] M0_AWADDR, input  wire [7:0] M0_AWLEN, input  wire [2:0] M0_AWSIZE, input  wire [1:0] M0_AWBURST, input  wire M0_AWLOCK, input  wire [3:0] M0_AWCACHE, input  wire [2:0] M0_AWPROT, input  wire [3:0] M0_AWQOS, input  wire M0_AWVALID, output wire M0_AWREADY,
    input  wire [31:0] M0_WDATA, input  wire [3:0] M0_WSTRB, input  wire M0_WLAST, input  wire M0_WVALID, output wire M0_WREADY,
    output wire [ID_WIDTH-1:0] M0_BID, output wire [1:0] M0_BRESP, output wire M0_BVALID, input  wire M0_BREADY,
    input  wire [ID_WIDTH-1:0] M0_ARID, input  wire [31:0] M0_ARADDR, input  wire [7:0] M0_ARLEN, input  wire [2:0] M0_ARSIZE, input  wire [1:0] M0_ARBURST, input  wire M0_ARLOCK, input  wire [3:0] M0_ARCACHE, input  wire [2:0] M0_ARPROT, input  wire [3:0] M0_ARQOS, input  wire M0_ARVALID, output wire M0_ARREADY,
    output wire [ID_WIDTH-1:0] M0_RID, output wire [31:0] M0_RDATA, output wire [1:0] M0_RRESP, output wire M0_RLAST, output wire M0_RVALID, input  wire M0_RREADY,

    // Master 1
    input  wire [ID_WIDTH-1:0] M1_AWID, input  wire [31:0] M1_AWADDR, input  wire [7:0] M1_AWLEN, input  wire [2:0] M1_AWSIZE, input  wire [1:0] M1_AWBURST, input  wire M1_AWLOCK, input  wire [3:0] M1_AWCACHE, input  wire [2:0] M1_AWPROT, input  wire [3:0] M1_AWQOS, input  wire M1_AWVALID, output wire M1_AWREADY,
    input  wire [31:0] M1_WDATA, input  wire [3:0] M1_WSTRB, input  wire M1_WLAST, input  wire M1_WVALID, output wire M1_WREADY,
    output wire [ID_WIDTH-1:0] M1_BID, output wire [1:0] M1_BRESP, output wire M1_BVALID, input  wire M1_BREADY,
    input  wire [ID_WIDTH-1:0] M1_ARID, input  wire [31:0] M1_ARADDR, input  wire [7:0] M1_ARLEN, input  wire [2:0] M1_ARSIZE, input  wire [1:0] M1_ARBURST, input  wire M1_ARLOCK, input  wire [3:0] M1_ARCACHE, input  wire [2:0] M1_ARPROT, input  wire [3:0] M1_ARQOS, input  wire M1_ARVALID, output wire M1_ARREADY,
    output wire [ID_WIDTH-1:0] M1_RID, output wire [31:0] M1_RDATA, output wire [1:0] M1_RRESP, output wire M1_RLAST, output wire M1_RVALID, input  wire M1_RREADY,

    // Master Out
    output wire [ID_WIDTH-1:0] M_AWID, output wire [31:0] M_AWADDR, output wire [7:0] M_AWLEN, output wire [2:0] M_AWSIZE, output wire [1:0] M_AWBURST, output wire M_AWLOCK, output wire [3:0] M_AWCACHE, output wire [2:0] M_AWPROT, output wire [3:0] M_AWQOS, output wire M_AWVALID, input  wire M_AWREADY,
    output wire [31:0] M_WDATA, output wire [3:0] M_WSTRB, output wire M_WLAST, output wire M_WVALID, input  wire M_WREADY,
    input  wire [ID_WIDTH-1:0] M_BID, input  wire [1:0] M_BRESP, input  wire M_BVALID, output wire M_BREADY,
    output wire [ID_WIDTH-1:0] M_ARID, output wire [31:0] M_ARADDR, output wire [7:0] M_ARLEN, output wire [2:0] M_ARSIZE, output wire [1:0] M_ARBURST, output wire M_ARLOCK, output wire [3:0] M_ARCACHE, output wire [2:0] M_ARPROT, output wire [3:0] M_ARQOS, output wire M_ARVALID, input  wire M_ARREADY,
    input  wire [ID_WIDTH-1:0] M_RID, input  wire [31:0] M_RDATA, input  wire [1:0] M_RRESP, input  wire M_RLAST, input  wire M_RVALID, output wire M_RREADY
);

    // AR Channel (Fixed priority: M0 > M1)
    wire ar_sel = (M0_ARVALID) ? 1'b0 : 1'b1;
    assign M_ARVALID = ar_sel ? M1_ARVALID : M0_ARVALID;
    assign M_ARID    = ar_sel ? M1_ARID    : M0_ARID;
    assign M_ARADDR  = ar_sel ? M1_ARADDR  : M0_ARADDR;
    assign M_ARLEN   = ar_sel ? M1_ARLEN   : M0_ARLEN;
    assign M_ARSIZE  = ar_sel ? M1_ARSIZE  : M0_ARSIZE;
    assign M_ARBURST = ar_sel ? M1_ARBURST : M0_ARBURST;
    assign M_ARLOCK  = ar_sel ? M1_ARLOCK  : M0_ARLOCK;
    assign M_ARCACHE = ar_sel ? M1_ARCACHE : M0_ARCACHE;
    assign M_ARPROT  = ar_sel ? M1_ARPROT  : M0_ARPROT;
    assign M_ARQOS   = ar_sel ? M1_ARQOS   : M0_ARQOS;
    
    assign M0_ARREADY = (ar_sel == 1'b0) ? M_ARREADY : 1'b0;
    assign M1_ARREADY = (ar_sel == 1'b1) ? M_ARREADY : 1'b0;

    // R Channel (Route by ID)
    wire m0_r_match = (M_RID == M0_ARID);
    assign M0_RVALID = m0_r_match ? M_RVALID : 1'b0;
    assign M1_RVALID = (!m0_r_match) ? M_RVALID : 1'b0;
    
    assign M0_RID = M_RID; assign M0_RDATA = M_RDATA; assign M0_RRESP = M_RRESP; assign M0_RLAST = M_RLAST;
    assign M1_RID = M_RID; assign M1_RDATA = M_RDATA; assign M1_RRESP = M_RRESP; assign M1_RLAST = M_RLAST;
    
    assign M_RREADY = m0_r_match ? M0_RREADY : M1_RREADY;

    // AW Channel (Fixed priority: M0 > M1)
    wire aw_sel = (M0_AWVALID) ? 1'b0 : 1'b1;
    assign M_AWVALID = aw_sel ? M1_AWVALID : M0_AWVALID;
    assign M_AWID    = aw_sel ? M1_AWID    : M0_AWID;
    assign M_AWADDR  = aw_sel ? M1_AWADDR  : M0_AWADDR;
    assign M_AWLEN   = aw_sel ? M1_AWLEN   : M0_AWLEN;
    assign M_AWSIZE  = aw_sel ? M1_AWSIZE  : M0_AWSIZE;
    assign M_AWBURST = aw_sel ? M1_AWBURST : M0_AWBURST;
    assign M_AWLOCK  = aw_sel ? M1_AWLOCK  : M0_AWLOCK;
    assign M_AWCACHE = aw_sel ? M1_AWCACHE : M0_AWCACHE;
    assign M_AWPROT  = aw_sel ? M1_AWPROT  : M0_AWPROT;
    assign M_AWQOS   = aw_sel ? M1_AWQOS   : M0_AWQOS;
    
    assign M0_AWREADY = (aw_sel == 1'b0) ? M_AWREADY : 1'b0;
    assign M1_AWREADY = (aw_sel == 1'b1) ? M_AWREADY : 1'b0;

    // State machine to remember AW winner for W channel
    reg w_sel;
    reg w_active;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            w_sel <= 1'b0;
            w_active <= 1'b0;
        end else begin
            if (!w_active) begin
                if (M_AWVALID && M_AWREADY) begin
                    w_sel <= aw_sel;
                    w_active <= 1'b1;
                end
            end else begin
                if (M_WVALID && M_WREADY && M_WLAST) begin
                    w_active <= 1'b0;
                end
            end
        end
    end
    
    wire current_w_sel = w_active ? w_sel : aw_sel;
    
    assign M_WVALID = current_w_sel ? M1_WVALID : M0_WVALID;
    assign M_WDATA  = current_w_sel ? M1_WDATA  : M0_WDATA;
    assign M_WSTRB  = current_w_sel ? M1_WSTRB  : M0_WSTRB;
    assign M_WLAST  = current_w_sel ? M1_WLAST  : M0_WLAST;
    
    assign M0_WREADY = (current_w_sel == 1'b0) ? M_WREADY : 1'b0;
    assign M1_WREADY = (current_w_sel == 1'b1) ? M_WREADY : 1'b0;

    // B Channel (Route by ID)
    wire m0_b_match = (M_BID == M0_AWID);
    assign M0_BVALID = m0_b_match ? M_BVALID : 1'b0;
    assign M1_BVALID = (!m0_b_match) ? M_BVALID : 1'b0;
    
    assign M0_BID = M_BID; assign M0_BRESP = M_BRESP;
    assign M1_BID = M_BID; assign M1_BRESP = M_BRESP;
    
    assign M_BREADY = m0_b_match ? M0_BREADY : M1_BREADY;

endmodule
