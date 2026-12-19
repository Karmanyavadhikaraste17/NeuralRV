// =============================================================================
// Module Name:   axi4_sdram_bridge
// Subsystem:     Memory Subsystem / External SDRAM Bridge
// Architecture:  AXI4-to-Native SDRAM Controller Protocol Converter
// Purpose:       Translates standardized AXI4 memory read and write burst requests
//                into the native request/response interface required by the physical
//                SDRAM memory controller (sdram_controller.v). Performs byte-to-word
//                address translation, controls burst transfer sizing, passes byte
//                write enables, and preserves AXI4 transaction IDs across operations.
// Clock/Reset:   - clk:   Bus and SDRAM clock
//                - rst_n: Asynchronous active-low reset
// Interfaces:    - Upstream: AXI4 Slave interface (AW, W, B, AR, R channels)
//                - Downstream: SDRAM controller user request/response port
// Parameters:    - ADDR_WIDTH: Address width (default 32)
//                - DATA_WIDTH: Data bus width (default 32)
//                - ID_WIDTH:   AXI transaction ID width (default 4)
// =============================================================================

`timescale 1ns / 1ps

module axi4_sdram_bridge #(
    parameter ADDR_WIDTH = 32, // System address bus width
    parameter DATA_WIDTH = 32, // Data payload width
    parameter ID_WIDTH   = 4   // AXI transaction ID bit width
)(
    input  wire                   clk,        // Core system clock
    input  wire                   rst_n,      // Asynchronous active-low reset

    // =========================================================================
    // Upstream AXI4 Slave Interface (from Interconnect Slave 7)
    // =========================================================================
    input  wire [ID_WIDTH-1:0]    S_AWID,     // Write address transaction ID
    input  wire [ADDR_WIDTH-1:0]  S_AWADDR,   // Write byte address
    input  wire [7:0]             S_AWLEN,    // Write burst beat count
    input  wire                   S_AWVALID,  // Write address valid handshake
    output wire                   S_AWREADY,  // Write address ready handshake

    input  wire [DATA_WIDTH-1:0]  S_WDATA,    // Write data payload
    input  wire [3:0]             S_WSTRB,    // Byte write enable mask
    input  wire                   S_WLAST,    // Write burst last indicator
    input  wire                   S_WVALID,   // Write data valid handshake
    output wire                   S_WREADY,   // Write data ready handshake

    output wire [ID_WIDTH-1:0]    S_BID,      // Write response ID (echoes S_AWID)
    output wire [1:0]             S_BRESP,    // Write response status (2'b00 = OKAY)
    output wire                   S_BVALID,   // Write response valid handshake
    input  wire                   S_BREADY,   // Write response ready handshake

    input  wire [ID_WIDTH-1:0]    S_ARID,     // Read address transaction ID
    input  wire [ADDR_WIDTH-1:0]  S_ARADDR,   // Read byte address
    input  wire [7:0]             S_ARLEN,    // Read burst beat count
    input  wire                   S_ARVALID,  // Read address valid handshake
    output wire                   S_ARREADY,  // Read address ready handshake

    output wire [ID_WIDTH-1:0]    S_RID,      // Read response ID (echoes S_ARID)
    output wire [DATA_WIDTH-1:0]  S_RDATA,    // Read data payload
    output wire [1:0]             S_RRESP,    // Read response status (2'b00 = OKAY)
    output wire                   S_RLAST,    // Read burst last indicator
    output wire                   S_RVALID,   // Read data valid handshake
    input  wire                   S_RREADY,   // Read data ready handshake

    // =========================================================================
    // Downstream SDRAM Controller User Interface (to sdram_controller.v)
    // =========================================================================
    output reg                    req_valid,     // Command request valid strobe
    output reg                    req_rw,        // Operation selector: 0=Read, 1=Write
    output reg  [24:0]            req_addr,      // 25-bit word address {Bank, Row, Column}
    output reg  [7:0]             req_burst_len, // Requested burst transfer word count
    output wire [31:0]            req_wdata,     // Write data payload to controller
    output wire [3:0]             req_wstrb,     // Byte write enable mask to controller
    input  wire                   req_ready,     // Command acceptance handshake from controller
    input  wire                   req_wready,    // Write data beat consumption handshake
    
    input  wire                   resp_valid,    // Read data valid handshake from controller
    input  wire [31:0]            resp_rdata,    // Read data word payload from controller
    input  wire                   resp_last      // Final beat indicator from controller
);

    // -------------------------------------------------------------------------
    // Address Translation: 32-Bit Byte Address to 25-Bit SDRAM Word Address
    // -------------------------------------------------------------------------
    // Maps memory window (e.g., 0x4000_0000 or 0x8000_0000) onto the SDRAM address space.
    // Address bits [26:2] form the 25-bit word address {Bank[1:0], Row[12:0], Column[9:0]}.
    wire [24:0] sdram_word_addr_ar = S_ARADDR[26:2];
    wire [24:0] sdram_word_addr_aw = S_AWADDR[26:2];

    // -------------------------------------------------------------------------
    // Bridge Protocol Finite State Machine
    // -------------------------------------------------------------------------
    localparam ST_IDLE     = 3'd0; // Idle state awaiting AXI4 read or write request
    localparam ST_READ     = 3'd1; // Streaming read burst data from SDRAM controller to AXI R channel
    localparam ST_WRITE    = 3'd2; // Streaming write burst data from AXI W channel to SDRAM controller
    localparam ST_RESP     = 3'd3; // Presenting write response on AXI B channel
    localparam ST_REQ_WAIT = 3'd4; // Awaiting command acceptance from SDRAM controller

    reg [2:0] state;
    reg [ID_WIDTH-1:0] id_r; // Latched transaction ID register
    
    // Slight priority given to read transactions to minimize CPU fetch latency
    assign S_AWREADY = (state == ST_IDLE) && !S_ARVALID;
    assign S_ARREADY = (state == ST_IDLE);
    
    // Write data channel pass-through
    assign S_WREADY  = req_wready && (state == ST_WRITE);
    assign req_wdata = S_WDATA;
    assign req_wstrb = S_WSTRB;
    
    // Read data channel pass-through
    assign S_RVALID  = resp_valid;
    assign S_RDATA   = resp_rdata;
    assign S_RID     = id_r;
    assign S_RLAST   = resp_last;
    assign S_RRESP   = 2'b00; // Return OKAY response
    
    // Write response channel
    assign S_BVALID  = (state == ST_RESP);
    assign S_BID     = id_r;
    assign S_BRESP   = 2'b00; // Return OKAY response

    // -------------------------------------------------------------------------
    // Sequential State Machine Process
    // -------------------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state         <= ST_IDLE;
            req_valid     <= 1'b0;
            req_rw        <= 1'b0;
            req_addr      <= 25'd0;
            req_burst_len <= 8'd0;
            id_r          <= {ID_WIDTH{1'b0}};
        end else begin
            case (state)
                // -------------------------------------------------------------
                // ST_IDLE: Sample Incoming AXI4 Read / Write Request
                // -------------------------------------------------------------
                ST_IDLE: begin
                    if (S_ARVALID && S_ARREADY) begin
                        // Latch read command parameters
                        req_valid     <= 1'b1;
                        req_rw        <= 1'b0; // Read operation
                        req_addr      <= sdram_word_addr_ar;
                        req_burst_len <= S_ARLEN + 8'd1;
                        id_r          <= S_ARID;
                        state         <= ST_REQ_WAIT;
                    end else if (S_AWVALID && S_AWREADY) begin
                        // Latch write command parameters
                        req_valid     <= 1'b1;
                        req_rw        <= 1'b1; // Write operation
                        req_addr      <= sdram_word_addr_aw;
                        req_burst_len <= S_AWLEN + 8'd1;
                        id_r          <= S_AWID;
                        state         <= ST_REQ_WAIT;
                    end
                end
                
                // -------------------------------------------------------------
                // ST_REQ_WAIT: Wait for SDRAM Controller Acceptance
                // -------------------------------------------------------------
                ST_REQ_WAIT: begin
                    req_valid <= 1'b1; // Maintain request strobe high until accepted
                    if (req_ready) begin
                        req_valid <= 1'b0;
                        state     <= req_rw ? ST_WRITE : ST_READ;
                    end
                end
                
                // -------------------------------------------------------------
                // ST_READ: Stream Read Data Beats onto AXI R Channel
                // -------------------------------------------------------------
                ST_READ: begin
                    // Read burst concludes once final beat is transferred
                    if (S_RVALID && S_RREADY && S_RLAST) begin
                        state <= ST_IDLE;
                    end
                end
                
                // -------------------------------------------------------------
                // ST_WRITE: Stream Write Data Beats from AXI W Channel
                // -------------------------------------------------------------
                ST_WRITE: begin
                    // Write burst concludes once WLAST beat is transferred
                    if (S_WVALID && S_WREADY && S_WLAST) begin
                        state <= ST_RESP;
                    end
                end
                
                // -------------------------------------------------------------
                // ST_RESP: Await B Channel Write Response Acknowledgment
                // -------------------------------------------------------------
                ST_RESP: begin
                    if (S_BVALID && S_BREADY) begin
                        state <= ST_IDLE;
                    end
                end

                default: state <= ST_IDLE;
            endcase
        end
    end

endmodule
