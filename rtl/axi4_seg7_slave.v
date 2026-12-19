// =============================================================================
// Module Name:   axi4_seg7_slave
// Subsystem:     Peripheral Subsystem / 7-Segment Display AXI4 Slave Wrapper
// Architecture:  Full AXI4 Single-Beat Display Peripheral Bus Slave
// Purpose:       Adapts the 8-digit seven-segment LED display controller (seg7_driver.v)
//                to the AXI4 system crossbar interconnect (Slave 5 at 0x8000_4000).
//                Implements decoupled Write Address (AW) and Write Data (W) acceptance
//                to prevent bus stalls, decodes 5-bit register offsets, returns OKAY
//                responses, and exports active-low segment buses to the FPGA top.
// Clock/Reset:   - clk:   Bus system clock
//                - rst_n: Asynchronous active-low reset
// Interfaces:    - AXI4 Slave Write Channels (AW, W, B)
//                - AXI4 Slave Read Channels (AR, R)
//                - 8x 7-bit active-low segment outputs (hex0 through hex7)
// Parameters:    - ID_WIDTH: AXI transaction ID bit width (default 4)
// =============================================================================

`timescale 1ns/1ps

module axi4_seg7_slave #(
    parameter ID_WIDTH = 4 // AXI ID width
) (
    input  wire                   clk,        // System bus clock
    input  wire                   rst_n,      // Asynchronous active-low reset

    // =========================================================================
    // AXI4 Slave Write Channels
    // =========================================================================
    input  wire [ID_WIDTH-1:0]    S_AWID,     // Write address transaction ID
    input  wire [31:0]            S_AWADDR,   // Write byte address
    input  wire [7:0]             S_AWLEN,    // Write burst beat length
    input  wire [2:0]             S_AWSIZE,   // Write transfer size
    input  wire [1:0]             S_AWBURST,  // Write burst type
    input  wire                   S_AWLOCK,   // Atomic lock indicator
    input  wire [3:0]             S_AWCACHE,  // Cache attributes
    input  wire [2:0]             S_AWPROT,   // Protection level
    input  wire [3:0]             S_AWQOS,    // QoS attributes
    input  wire                   S_AWVALID,  // Write address valid handshake
    output wire                   S_AWREADY,  // Write address ready handshake

    input  wire [31:0]            S_WDATA,    // Write data payload
    input  wire [3:0]             S_WSTRB,    // Byte write enable mask
    input  wire                   S_WLAST,    // Write burst last indicator
    input  wire                   S_WVALID,   // Write data valid handshake
    output wire                   S_WREADY,   // Write data ready handshake

    output reg  [ID_WIDTH-1:0]    S_BID,      // Write response ID (echoes S_AWID)
    output wire [1:0]             S_BRESP,    // Write response status (2'b00 = OKAY)
    output reg                    S_BVALID,   // Write response valid handshake
    input  wire                   S_BREADY,   // Write response ready handshake

    // =========================================================================
    // AXI4 Slave Read Channels
    // =========================================================================
    input  wire [ID_WIDTH-1:0]    S_ARID,     // Read address transaction ID
    input  wire [31:0]            S_ARADDR,   // Read byte address
    input  wire [7:0]             S_ARLEN,    // Read burst beat length
    input  wire [2:0]             S_ARSIZE,   // Read transfer size
    input  wire [1:0]             S_ARBURST,  // Read burst type
    input  wire                   S_ARLOCK,   // Atomic lock indicator
    input  wire [3:0]             S_ARCACHE,  // Cache attributes
    input  wire [2:0]             S_ARPROT,   // Protection level
    input  wire [3:0]             S_ARQOS,    // QoS attributes
    input  wire                   S_ARVALID,  // Read address valid handshake
    output wire                   S_ARREADY,  // Read address ready handshake

    output reg  [ID_WIDTH-1:0]    S_RID,      // Read response ID (echoes S_ARID)
    output reg  [31:0]            S_RDATA,    // Read data payload
    output wire [1:0]             S_RRESP,    // Read response status (2'b00 = OKAY)
    output wire                   S_RLAST,    // Read burst last indicator
    output reg                    S_RVALID,   // Read data valid handshake
    input  wire                   S_RREADY,   // Read data ready handshake

    // =========================================================================
    // 7-Segment Active-Low Physical Outputs
    // =========================================================================
    output wire [6:0]             hex0, hex1, hex2, hex3,
    output wire [6:0]             hex4, hex5, hex6, hex7
);

    assign S_BRESP = 2'b00; // Always return OKAY on writes
    assign S_RRESP = 2'b00; // Always return OKAY on reads
    assign S_RLAST = 1'b1;  // Single-beat peripheral register access only

    // -------------------------------------------------------------------------
    // Decoupled Write Channel Handshake Tracking
    // -------------------------------------------------------------------------
    reg        aw_received, w_received;
    reg [31:0] aw_addr_r, w_data_r;
    reg [3:0]  w_strb_r;
    wire       do_write = aw_received && w_received;

    assign S_AWREADY = !S_BVALID && !aw_received;
    assign S_WREADY  = !S_BVALID && !w_received;

    // -------------------------------------------------------------------------
    // Register Address and Data Routing
    // -------------------------------------------------------------------------
    wire        seg7_we   = do_write;
    wire        seg7_re   = S_ARVALID && S_ARREADY;
    wire [4:0]  seg7_addr = seg7_we ? aw_addr_r[4:0] : S_ARADDR[4:0];
    wire [31:0] seg7_rdata;

    // Instantiate 7-Segment Display Controller Core
    seg7_driver u_seg7 (
        .clk(clk),
        .rst_n(rst_n),
        .we(seg7_we),
        .re(seg7_re),
        .addr(seg7_addr),
        .wdata(w_data_r),
        .wstrb(w_strb_r),
        .rdata(seg7_rdata),
        .hex0(hex0), .hex1(hex1), .hex2(hex2), .hex3(hex3),
        .hex4(hex4), .hex5(hex5), .hex6(hex6), .hex7(hex7)
    );

    // -------------------------------------------------------------------------
    // Write FSM (Independent AW and W Reception)
    // -------------------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            aw_received <= 1'b0;
            w_received  <= 1'b0;
            aw_addr_r   <= 32'd0;
            w_data_r    <= 32'd0;
            w_strb_r    <= 4'h0;
            S_BID       <= {ID_WIDTH{1'b0}};
            S_BVALID    <= 1'b0;
        end else begin
            if (S_AWVALID && S_AWREADY) begin
                aw_received <= 1'b1;
                aw_addr_r   <= S_AWADDR;
                S_BID       <= S_AWID;
            end
            if (S_WVALID && S_WREADY) begin
                w_received  <= 1'b1;
                w_data_r    <= S_WDATA;
                w_strb_r    <= S_WSTRB;
            end
            if (do_write) begin
                aw_received <= 1'b0;
                w_received  <= 1'b0;
                S_BVALID    <= 1'b1;
            end
            if (S_BVALID && S_BREADY) begin
                S_BVALID <= 1'b0;
            end
        end
    end

    // -------------------------------------------------------------------------
    // Read FSM (Single-Beat Register Read Handshake)
    // -------------------------------------------------------------------------
    assign S_ARREADY = !S_RVALID || S_RREADY;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            S_RVALID <= 1'b0;
            S_RID    <= {ID_WIDTH{1'b0}};
            S_RDATA  <= 32'd0;
        end else begin
            if (S_ARVALID && S_ARREADY) begin
                S_RVALID <= 1'b1;
                S_RID    <= S_ARID;
                S_RDATA  <= seg7_rdata; // Combinational register read
            end else if (S_RVALID && S_RREADY) begin
                S_RVALID <= 1'b0;
            end
        end
    end

endmodule
