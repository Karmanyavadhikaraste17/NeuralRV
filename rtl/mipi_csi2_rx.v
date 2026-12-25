// =============================================================================
// Module Name: mipi_csi2_rx
// Subsystem:   Camera & Video Input Subsystem / AXI4 Interconnect Slave 12
//
// Architectural Purpose:
//   Provides the MIPI Camera Serial Interface 2 (CSI-2) Receiver controller
//   interface for high-resolution CMOS image sensors and video capture. In the
//   current system architecture, this module functions as an AXI4 memory-mapped
//   slave stub occupying the physical address space 0xD000_0000 - 0xD000_0FFF
//   (Slave Port 12 of axi4_interconnect). It implements compliant AXI4 protocol
//   handshaking to reliably process read and write transactions directed to
//   camera timing, lane configuration, packet decoding, and frame buffer
//   registers, returning standard OKAY responses with the signature 0xDEADBEEF
//   to prevent bus stalls during unpopulated hardware discovery.
//
// Clock & Reset Domains:
//   clk:   Synchronous system clock.
//   rst_n: Asynchronous active-low system reset.
//
// Bus Interface & Protocols:
//   - AXI4 Slave Control & Status Interface:
//     * Write Address (AW) Channel: S_AWID, S_AWADDR, S_AWLEN, S_AWSIZE, S_AWBURST,
//       S_AWLOCK, S_AWCACHE, S_AWPROT, S_AWQOS, S_AWVALID, S_AWREADY.
//     * Write Data (W) Channel: S_WDATA, S_WSTRB, S_WLAST, S_WVALID, S_WREADY.
//     * Write Response (B) Channel: S_BID, S_BRESP, S_BVALID, S_BREADY.
//     * Read Address (AR) Channel: S_ARID, S_ARADDR, S_ARLEN, S_ARSIZE, S_ARBURST,
//       S_ARLOCK, S_ARCACHE, S_ARPROT, S_ARQOS, S_ARVALID, S_ARREADY.
//     * Read Data (R) Channel: S_RID, S_RDATA, S_RRESP, S_RLAST, S_RVALID, S_RREADY.
//   - Interrupt Interface:
//     * irq: Video frame start / frame end / CRC error interrupt (tied to 1'b0).
//
// Parameters:
//   ID_WIDTH: Width of AXI4 transaction transaction identifiers (default 4).
// =============================================================================

module mipi_csi2_rx #(
    parameter ID_WIDTH = 4
) (
    input wire clk,
    input wire rst_n,

    // AXI4 Slave interface (Control & Status Registers)
    input  wire [ID_WIDTH-1:0] S_AWID,
    input  wire [31:0]         S_AWADDR,
    input  wire [7:0]          S_AWLEN,
    input  wire [2:0]          S_AWSIZE,
    input  wire [1:0]          S_AWBURST,
    input  wire                S_AWLOCK,
    input  wire [3:0]          S_AWCACHE,
    input  wire [2:0]          S_AWPROT,
    input  wire [3:0]          S_AWQOS,
    input  wire                S_AWVALID,
    output reg                 S_AWREADY,

    input  wire [31:0]         S_WDATA,
    input  wire [3:0]          S_WSTRB,
    input  wire                S_WLAST,
    input  wire                S_WVALID,
    output reg                 S_WREADY,

    output reg  [ID_WIDTH-1:0] S_BID,
    output wire [1:0]          S_BRESP,
    output reg                 S_BVALID,
    input  wire                S_BREADY,

    input  wire [ID_WIDTH-1:0] S_ARID,
    input  wire [31:0]         S_ARADDR,
    input  wire [7:0]          S_ARLEN,
    input  wire [2:0]          S_ARSIZE,
    input  wire [1:0]          S_ARBURST,
    input  wire                S_ARLOCK,
    input  wire [3:0]          S_ARCACHE,
    input  wire [2:0]          S_ARPROT,
    input  wire [3:0]          S_ARQOS,
    input  wire                S_ARVALID,
    output reg                 S_ARREADY,

    output reg  [ID_WIDTH-1:0] S_RID,
    output wire [31:0]         S_RDATA,
    output wire [1:0]          S_RRESP,
    output wire                S_RLAST,
    output reg                 S_RVALID,
    input  wire                S_RREADY,

    output wire                irq
);

    // -------------------------------------------------------------------------
    // AXI4 Slave Protocol Handshake Logic
    // Manages write and read address/data channel protocol assertions.
    // Confirms transactions cleanly, returning valid response handshakes.
    // -------------------------------------------------------------------------
    reg aw_got, w_got;   // write address / last write data accepted
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            aw_got    <= 1'b0;
            w_got     <= 1'b0;
            S_AWREADY <= 1'b0;
            S_WREADY  <= 1'b0;
            S_BVALID  <= 1'b0;
            S_BID     <= {ID_WIDTH{1'b0}};
            S_ARREADY <= 1'b0;
            S_RVALID  <= 1'b0;
            S_RID     <= {ID_WIDTH{1'b0}};
        end else begin
            // --- Write: address and data are taken in any order, then answered once ---
            // (FIX 25 Dec 2026: BVALID needed AWVALID and WVALID in the same cycle, which the interconnect
            // never produces, so every store to this slave hung the core.)
            S_AWREADY <= S_AWVALID && !S_AWREADY && !aw_got && !S_BVALID;
            S_WREADY  <= S_WVALID && !S_WREADY && !w_got && !S_BVALID;
            if (S_AWVALID && S_AWREADY) begin
                aw_got <= 1'b1;
                S_BID  <= S_AWID; // Capture transaction ID for write response
            end
            if (S_WVALID && S_WREADY && S_WLAST) w_got <= 1'b1;
            if (aw_got && w_got) begin
                S_BVALID <= 1'b1;
                aw_got   <= 1'b0;
                w_got    <= 1'b0;
            end else if (S_BVALID && S_BREADY) begin
                S_BVALID <= 1'b0;
            end

            // --- Read Address Channel Handshake ---
            if (S_ARVALID && !S_ARREADY) begin
                S_ARREADY <= 1'b1;
                S_RID     <= S_ARID; // Capture transaction ID for read response
            end else begin
                S_ARREADY <= 1'b0;
            end

            // --- Read Data Channel Handshake ---
            if (S_ARVALID && !S_RVALID) begin
                S_RVALID <= 1'b1;
            end else if (S_RREADY) begin
                S_RVALID <= 1'b0;
            end
        end
    end

    // Constant Response Drive:
    // BRESP: 2'b00 (OKAY response indicating successful write completion)
    // RRESP: 2'b00 (OKAY response indicating successful read transfer)
    // RLAST: 1'b1  (Single beat transfer assertion)
    // RDATA: 32'hDEADBEEF (Unpopulated MIPI CSI-2 receiver signature)
    // irq:   1'b0  (No pending interrupt)
    assign S_BRESP = 2'b00;
    assign S_RRESP = 2'b00;
    assign S_RLAST = 1'b1;
    assign S_RDATA = 32'hDEADBEEF;
    assign irq     = 1'b0;

endmodule
