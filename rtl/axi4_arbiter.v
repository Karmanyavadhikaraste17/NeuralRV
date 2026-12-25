// =============================================================================
// Module Name:   axi4_arbiter
// Subsystem:     Bus Infrastructure / AXI4 Multi-Master Arbitration
// Architecture:  Transaction-Aware Fixed-Priority 4-to-1 AXI4 Bus Arbiter
// Purpose:       Arbitrates concurrent read and write transactions from four AXI4
//                masters onto a single downstream AXI4 slave port connected to the
//                system interconnect. Enforces a fixed-priority hierarchy:
//                  - Master 3: USB Host Controller (Highest Priority)
//                  - Master 2: Secondary Accelerator / Auxiliary Master
//                  - Master 1: AXI4 DMA Controller (NPU Coprocessor Engine)
//                  - Master 0: CPU Core Pipeline Data Master (Lowest Priority)
//                Maintains separate, independent state tracking for write and read
//                channels to ensure maximum bus throughput and protocol compliance.
// Clock/Reset:   - clk:   System bus clock
//                - rst_n: Asynchronous active-low reset
// Interfaces:    - 4x Upstream AXI4 Master Ports (M0, M1, M2, M3)
//                - 1x Downstream AXI4 Slave Port (S) to Interconnect
// Parameters:    - ID_WIDTH: AXI transaction ID bus width (default 4)
// =============================================================================

`timescale 1ns/1ps

module axi4_arbiter #(
    parameter ID_WIDTH = 4 // AXI ID width
) (
    input wire clk,   // Bus system clock
    input wire rst_n, // Asynchronous active-low reset
    
    // =========================================================================
    // Master 0 Interface (CPU Core Data Cache Master)
    // =========================================================================
    input  wire [ID_WIDTH-1:0] M0_AWID,
    input  wire [31:0]         M0_AWADDR,
    input  wire [7:0]          M0_AWLEN,
    input  wire [2:0]          M0_AWSIZE,
    input  wire [1:0]          M0_AWBURST,
    input  wire                M0_AWVALID,
    output wire                M0_AWREADY,
    input  wire [31:0]         M0_WDATA,
    input  wire [3:0]          M0_WSTRB,
    input  wire                M0_WLAST,
    input  wire                M0_WVALID,
    output wire                M0_WREADY,
    output wire [ID_WIDTH-1:0] M0_BID,
    output wire [1:0]          M0_BRESP,
    output wire                M0_BVALID,
    input  wire                M0_BREADY,
    input  wire [ID_WIDTH-1:0] M0_ARID,
    input  wire [31:0]         M0_ARADDR,
    input  wire [7:0]          M0_ARLEN,
    input  wire [2:0]          M0_ARSIZE,
    input  wire [1:0]          M0_ARBURST,
    input  wire                M0_ARVALID,
    output wire                M0_ARREADY,
    output wire [ID_WIDTH-1:0] M0_RID,
    output wire [31:0]         M0_RDATA,
    output wire [1:0]          M0_RRESP,
    output wire                M0_RLAST,
    output wire                M0_RVALID,
    input  wire                M0_RREADY,

    // =========================================================================
    // Master 1 Interface (AXI4 DMA Controller)
    // =========================================================================
    input  wire [ID_WIDTH-1:0] M1_AWID,
    input  wire [31:0]         M1_AWADDR,
    input  wire [7:0]          M1_AWLEN,
    input  wire [2:0]          M1_AWSIZE,
    input  wire [1:0]          M1_AWBURST,
    input  wire                M1_AWVALID,
    output wire                M1_AWREADY,
    input  wire [31:0]         M1_WDATA,
    input  wire [3:0]          M1_WSTRB,
    input  wire                M1_WLAST,
    input  wire                M1_WVALID,
    output wire                M1_WREADY,
    output wire [ID_WIDTH-1:0] M1_BID,
    output wire [1:0]          M1_BRESP,
    output wire                M1_BVALID,
    input  wire                M1_BREADY,
    input  wire [ID_WIDTH-1:0] M1_ARID,
    input  wire [31:0]         M1_ARADDR,
    input  wire [7:0]          M1_ARLEN,
    input  wire [2:0]          M1_ARSIZE,
    input  wire [1:0]          M1_ARBURST,
    input  wire                M1_ARVALID,
    output wire                M1_ARREADY,
    output wire [ID_WIDTH-1:0] M1_RID,
    output wire [31:0]         M1_RDATA,
    output wire [1:0]          M1_RRESP,
    output wire                M1_RLAST,
    output wire                M1_RVALID,
    input  wire                M1_RREADY,

    // =========================================================================
    // Master 2 Interface (Auxiliary Accelerator Master)
    // =========================================================================
    input  wire [ID_WIDTH-1:0] M2_AWID,
    input  wire [31:0]         M2_AWADDR,
    input  wire [7:0]          M2_AWLEN,
    input  wire [2:0]          M2_AWSIZE,
    input  wire [1:0]          M2_AWBURST,
    input  wire                M2_AWVALID,
    output wire                M2_AWREADY,
    input  wire [31:0]         M2_WDATA,
    input  wire [3:0]          M2_WSTRB,
    input  wire                M2_WLAST,
    input  wire                M2_WVALID,
    output wire                M2_WREADY,
    output wire [ID_WIDTH-1:0] M2_BID,
    output wire [1:0]          M2_BRESP,
    output wire                M2_BVALID,
    input  wire                M2_BREADY,
    input  wire [ID_WIDTH-1:0] M2_ARID,
    input  wire [31:0]         M2_ARADDR,
    input  wire [7:0]          M2_ARLEN,
    input  wire [2:0]          M2_ARSIZE,
    input  wire [1:0]          M2_ARBURST,
    input  wire                M2_ARVALID,
    output wire                M2_ARREADY,
    output wire [ID_WIDTH-1:0] M2_RID,
    output wire [31:0]         M2_RDATA,
    output wire [1:0]          M2_RRESP,
    output wire                M2_RLAST,
    output wire                M2_RVALID,
    input  wire                M2_RREADY,

    // =========================================================================
    // Master 3 Interface (USB Host Controller - Highest Priority)
    // =========================================================================
    input  wire [ID_WIDTH-1:0] M3_AWID,
    input  wire [31:0]         M3_AWADDR,
    input  wire [7:0]          M3_AWLEN,
    input  wire [2:0]          M3_AWSIZE,
    input  wire [1:0]          M3_AWBURST,
    input  wire                M3_AWVALID,
    output wire                M3_AWREADY,
    input  wire [31:0]         M3_WDATA,
    input  wire [3:0]          M3_WSTRB,
    input  wire                M3_WLAST,
    input  wire                M3_WVALID,
    output wire                M3_WREADY,
    output wire [ID_WIDTH-1:0] M3_BID,
    output wire [1:0]          M3_BRESP,
    output wire                M3_BVALID,
    input  wire                M3_BREADY,
    input  wire [ID_WIDTH-1:0] M3_ARID,
    input  wire [31:0]         M3_ARADDR,
    input  wire [7:0]          M3_ARLEN,
    input  wire [2:0]          M3_ARSIZE,
    input  wire [1:0]          M3_ARBURST,
    input  wire                M3_ARVALID,
    output wire                M3_ARREADY,
    output wire [ID_WIDTH-1:0] M3_RID,
    output wire [31:0]         M3_RDATA,
    output wire [1:0]          M3_RRESP,
    output wire                M3_RLAST,
    output wire                M3_RVALID,
    input  wire                M3_RREADY,

    // =========================================================================
    // Downstream Slave Interface (Connects to AXI4 System Interconnect)
    // =========================================================================
    output wire [ID_WIDTH-1:0] S_AWID,
    output wire [31:0]         S_AWADDR,
    output wire [7:0]          S_AWLEN,
    output wire [2:0]          S_AWSIZE,
    output wire [1:0]          S_AWBURST,
    output wire                S_AWVALID,
    input  wire                S_AWREADY,
    output wire [31:0]         S_WDATA,
    output wire [3:0]          S_WSTRB,
    output wire                S_WLAST,
    output wire                S_WVALID,
    input  wire                S_WREADY,
    input  wire [ID_WIDTH-1:0] S_BID,
    input  wire [1:0]          S_BRESP,
    input  wire                S_BVALID,
    output wire                S_BREADY,
    output wire [ID_WIDTH-1:0] S_ARID,
    output wire [31:0]         S_ARADDR,
    output wire [7:0]          S_ARLEN,
    output wire [2:0]          S_ARSIZE,
    output wire [1:0]          S_ARBURST,
    output wire                S_ARVALID,
    input  wire                S_ARREADY,
    input  wire [ID_WIDTH-1:0] S_RID,
    input  wire [31:0]         S_RDATA,
    input  wire [1:0]          S_RRESP,
    input  wire                S_RLAST,
    input  wire                S_RVALID,
    output wire                S_RREADY
);

    // -------------------------------------------------------------------------
    // WRITE CHANNEL ARBITRATION & STATE TRACKING
    // -------------------------------------------------------------------------
    reg       wr_busy;    // Locked write burst currently active
    reg [1:0] wr_owner;   // Master granted ownership of current write transaction
    reg       wr_aw_done; // Address write handshake (AWVALID & AWREADY) completed
    reg       wr_w_done;  // Data write burst completed with WLAST

    // Fixed-priority write arbiter combinational grant: M3 > M2 > M1 > M0
    wire [1:0] wr_grant = M3_AWVALID ? 2'd3 :
                          M2_AWVALID ? 2'd2 :
                          M1_AWVALID ? 2'd1 : 2'd0;

    // FIX (25 Dec 2026): an address that the slave has not accepted yet belongs to its master until it is
    // accepted (AXI4 A3.2.1). The grant used to follow the priorities in every cycle: when the DMA raised
    // AWVALID/ARVALID one cycle after the CPU, the CPU's address was withdrawn, and slaves that had already
    // latched it (timer, UART, PMU) never answered. The CPU then hung for ever, for example with a timer tick
    // during a libnrv DMA. Test: sim/soc_directed (access_during_dma), sdk/examples/irq_stress.
    reg        wr_pend;    // address offered, READY still outstanding: keep wr_owner

    // Active write master selector: hold granted owner during transaction
    wire [1:0] sel_wr = (wr_busy || wr_pend) ? wr_owner : wr_grant;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wr_busy    <= 1'b0;
            wr_pend    <= 1'b0;
            wr_owner   <= 2'b00;
            wr_aw_done <= 1'b0;
            wr_w_done  <= 1'b0;
        end else begin
            if (!wr_busy) begin
                // Lock ownership when any master asserts AWVALID and downstream slave accepts
                if (S_AWVALID) begin
                    wr_owner   <= sel_wr;
                    wr_pend    <= !S_AWREADY;
                    wr_busy    <= S_AWREADY;
                    wr_aw_done <= S_AWREADY;
                    wr_w_done  <= 1'b0;
                end
            end else begin
                // Track address and data transfer handshakes
                if (!wr_aw_done && S_AWVALID && S_AWREADY)
                    wr_aw_done <= 1'b1;
                if (!wr_w_done && S_WVALID && S_WREADY && S_WLAST)
                    wr_w_done  <= 1'b1;
                // Release lock upon receiving the final write response handshake (B channel)
                if (S_BVALID && S_BREADY) begin
                    wr_busy    <= 1'b0;
                    wr_aw_done <= 1'b0;
                    wr_w_done  <= 1'b0;
                end
            end
        end
    end

    // Write Address (AW) Channel Multiplexers
    assign S_AWID    = (sel_wr == 2'd3) ? M3_AWID    : (sel_wr == 2'd2) ? M2_AWID    : (sel_wr == 2'd1) ? M1_AWID    : M0_AWID;
    assign S_AWADDR  = (sel_wr == 2'd3) ? M3_AWADDR  : (sel_wr == 2'd2) ? M2_AWADDR  : (sel_wr == 2'd1) ? M1_AWADDR  : M0_AWADDR;
    assign S_AWLEN   = (sel_wr == 2'd3) ? M3_AWLEN   : (sel_wr == 2'd2) ? M2_AWLEN   : (sel_wr == 2'd1) ? M1_AWLEN   : M0_AWLEN;
    assign S_AWSIZE  = (sel_wr == 2'd3) ? M3_AWSIZE  : (sel_wr == 2'd2) ? M2_AWSIZE  : (sel_wr == 2'd1) ? M1_AWSIZE  : M0_AWSIZE;
    assign S_AWBURST = (sel_wr == 2'd3) ? M3_AWBURST : (sel_wr == 2'd2) ? M2_AWBURST : (sel_wr == 2'd1) ? M1_AWBURST : M0_AWBURST;
    assign S_AWVALID = (sel_wr == 2'd3) ? M3_AWVALID : (sel_wr == 2'd2) ? M2_AWVALID : (sel_wr == 2'd1) ? M1_AWVALID : M0_AWVALID;
    
    // Gated AWREADY feedback: only routes to granted master
    assign M3_AWREADY = (sel_wr == 2'd3 && (!wr_busy || !wr_aw_done)) ? S_AWREADY : 1'b0;
    assign M2_AWREADY = (sel_wr == 2'd2 && (!wr_busy || !wr_aw_done)) ? S_AWREADY : 1'b0;
    assign M1_AWREADY = (sel_wr == 2'd1 && (!wr_busy || !wr_aw_done)) ? S_AWREADY : 1'b0;
    assign M0_AWREADY = (sel_wr == 2'd0 && (!wr_busy || !wr_aw_done)) ? S_AWREADY : 1'b0;

    // Write Data (W) Channel Multiplexers
    assign S_WDATA  = (sel_wr == 2'd3) ? M3_WDATA  : (sel_wr == 2'd2) ? M2_WDATA  : (sel_wr == 2'd1) ? M1_WDATA  : M0_WDATA;
    assign S_WSTRB  = (sel_wr == 2'd3) ? M3_WSTRB  : (sel_wr == 2'd2) ? M2_WSTRB  : (sel_wr == 2'd1) ? M1_WSTRB  : M0_WSTRB;
    assign S_WLAST  = (sel_wr == 2'd3) ? M3_WLAST  : (sel_wr == 2'd2) ? M2_WLAST  : (sel_wr == 2'd1) ? M1_WLAST  : M0_WLAST;
    assign S_WVALID = (sel_wr == 2'd3) ? M3_WVALID : (sel_wr == 2'd2) ? M2_WVALID : (sel_wr == 2'd1) ? M1_WVALID : M0_WVALID;

    // Gated WREADY feedback
    assign M3_WREADY = (sel_wr == 2'd3) ? S_WREADY : 1'b0;
    assign M2_WREADY = (sel_wr == 2'd2) ? S_WREADY : 1'b0;
    assign M1_WREADY = (sel_wr == 2'd1) ? S_WREADY : 1'b0;
    assign M0_WREADY = (sel_wr == 2'd0) ? S_WREADY : 1'b0;

    // Write Response (B) Channel Routing
    assign M3_BID    = S_BID;
    assign M3_BRESP  = S_BRESP;
    assign M3_BVALID = (sel_wr == 2'd3) ? S_BVALID : 1'b0;

    assign M2_BID    = S_BID;
    assign M2_BRESP  = S_BRESP;
    assign M2_BVALID = (sel_wr == 2'd2) ? S_BVALID : 1'b0;

    assign M1_BID    = S_BID;
    assign M1_BRESP  = S_BRESP;
    assign M1_BVALID = (sel_wr == 2'd1) ? S_BVALID : 1'b0;

    assign M0_BID    = S_BID;
    assign M0_BRESP  = S_BRESP;
    assign M0_BVALID = (sel_wr == 2'd0) ? S_BVALID : 1'b0;
    
    assign S_BREADY  = (sel_wr == 2'd3) ? M3_BREADY : (sel_wr == 2'd2) ? M2_BREADY : (sel_wr == 2'd1) ? M1_BREADY : M0_BREADY;

    // -------------------------------------------------------------------------
    // READ CHANNEL ARBITRATION & STATE TRACKING
    // -------------------------------------------------------------------------
    reg       rd_busy;  // Locked read burst currently active
    reg [1:0] rd_owner; // Master granted ownership of current read transaction

    // Fixed-priority read arbiter combinational grant: M3 > M2 > M1 > M0
    wire [1:0] rd_grant = M3_ARVALID ? 2'd3 :
                          M2_ARVALID ? 2'd2 :
                          M1_ARVALID ? 2'd1 : 2'd0;

    reg        rd_pend;    // address offered, READY still outstanding: keep rd_owner (see wr_pend)

    // Active read master selector: hold granted owner during transaction
    wire [1:0] sel_rd = (rd_busy || rd_pend) ? rd_owner : rd_grant;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rd_busy  <= 1'b0;
            rd_pend  <= 1'b0;
            rd_owner <= 2'b00;
        end else begin
            if (!rd_busy) begin
                // Lock ownership when any master asserts ARVALID and downstream slave accepts
                if (S_ARVALID) begin
                    rd_owner <= sel_rd;
                    rd_pend  <= !S_ARREADY;
                    rd_busy  <= S_ARREADY;
                end
            end else begin
                // Release lock when final read burst beat (RLAST & RVALID & RREADY) completes
                if (S_RVALID && S_RREADY && S_RLAST) begin
                    rd_busy <= 1'b0;
                end
            end
        end
    end

    // Read Address (AR) Channel Multiplexers
    assign S_ARID    = (sel_rd == 2'd3) ? M3_ARID    : (sel_rd == 2'd2) ? M2_ARID    : (sel_rd == 2'd1) ? M1_ARID    : M0_ARID;
    assign S_ARADDR  = (sel_rd == 2'd3) ? M3_ARADDR  : (sel_rd == 2'd2) ? M2_ARADDR  : (sel_rd == 2'd1) ? M1_ARADDR  : M0_ARADDR;
    assign S_ARLEN   = (sel_rd == 2'd3) ? M3_ARLEN   : (sel_rd == 2'd2) ? M2_ARLEN   : (sel_rd == 2'd1) ? M1_ARLEN   : M0_ARLEN;
    assign S_ARSIZE  = (sel_rd == 2'd3) ? M3_ARSIZE  : (sel_rd == 2'd2) ? M2_ARSIZE  : (sel_rd == 2'd1) ? M1_ARSIZE  : M0_ARSIZE;
    assign S_ARBURST = (sel_rd == 2'd3) ? M3_ARBURST : (sel_rd == 2'd2) ? M2_ARBURST : (sel_rd == 2'd1) ? M1_ARBURST : M0_ARBURST;
    assign S_ARVALID = (sel_rd == 2'd3) ? M3_ARVALID : (sel_rd == 2'd2) ? M2_ARVALID : (sel_rd == 2'd1) ? M1_ARVALID : M0_ARVALID;

    // Gated ARREADY feedback
    assign M3_ARREADY = (sel_rd == 2'd3 && !rd_busy) ? S_ARREADY : 1'b0;
    assign M2_ARREADY = (sel_rd == 2'd2 && !rd_busy) ? S_ARREADY : 1'b0;
    assign M1_ARREADY = (sel_rd == 2'd1 && !rd_busy) ? S_ARREADY : 1'b0;
    assign M0_ARREADY = (sel_rd == 2'd0 && !rd_busy) ? S_ARREADY : 1'b0;

    // Read Data (R) Channel Routing
    assign M3_RID    = S_RID;
    assign M3_RDATA  = S_RDATA;
    assign M3_RRESP  = S_RRESP;
    assign M3_RLAST  = S_RLAST;
    assign M3_RVALID = (sel_rd == 2'd3) ? S_RVALID : 1'b0;
    
    assign M2_RID    = S_RID;
    assign M2_RDATA  = S_RDATA;
    assign M2_RRESP  = S_RRESP;
    assign M2_RLAST  = S_RLAST;
    assign M2_RVALID = (sel_rd == 2'd2) ? S_RVALID : 1'b0;

    assign M1_RID    = S_RID;
    assign M1_RDATA  = S_RDATA;
    assign M1_RRESP  = S_RRESP;
    assign M1_RLAST  = S_RLAST;
    assign M1_RVALID = (sel_rd == 2'd1) ? S_RVALID : 1'b0;

    assign M0_RID    = S_RID;
    assign M0_RDATA  = S_RDATA;
    assign M0_RRESP  = S_RRESP;
    assign M0_RLAST  = S_RLAST;
    assign M0_RVALID = (sel_rd == 2'd0) ? S_RVALID : 1'b0;

    assign S_RREADY  = (sel_rd == 2'd3) ? M3_RREADY : (sel_rd == 2'd2) ? M2_RREADY : (sel_rd == 2'd1) ? M1_RREADY : M0_RREADY;

endmodule
