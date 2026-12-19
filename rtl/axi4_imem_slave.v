// =============================================================================
// Module Name:   axi4_imem_slave
// Subsystem:     Memory Subsystem / Instruction Memory AXI4 Slave Wrapper
// Architecture:  Full AXI4 Read-Only Multi-Beat Burst Memory Slave
// Purpose:       Wraps the synchronous single-port instruction memory (imem.v)
//                to provide standard AXI4 burst read capability for CPU L1
//                instruction cache line refills. Echoes transaction IDs, manages
//                multi-beat INCR burst progressions, and asserts RLAST upon
//                transfer completion. Permanently deasserts write channel ready
//                handshakes to enforce read-only ROM behavior.
// Clock/Reset:   - clk:   Bus system clock
//                - rst_n: Asynchronous active-low reset
// Interfaces:    - AXI4 Slave Read Address (AR) Channel
//                - AXI4 Slave Read Data (R) Channel
//                - Tied-off AXI4 Slave Write Channels (AW, W, B)
// Parameters:    - DEPTH_WORDS: Memory capacity in 32-bit words (default 1024)
//                - HEXFILE:     Firmware binary hex image filename (default "program.hex")
//                - ID_WIDTH:    AXI transaction ID bus width (default 4)
// =============================================================================

`timescale 1ns/1ps

module axi4_imem_slave #(
    parameter DEPTH_WORDS = 1024,         // Instruction storage capacity in 32-bit words
    parameter HEXFILE     = "program.hex", // Firmware binary hex image path
    parameter ID_WIDTH    = 4              // AXI transaction ID bit width
) (
    input  wire        clk,        // System clock
    input  wire        rst_n,      // Asynchronous active-low reset

    // =========================================================================
    // AXI4 Slave Write Channels (Read-Only Device: Write Handshakes Rejected)
    // =========================================================================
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
    output wire                S_AWREADY,

    input  wire [31:0]         S_WDATA,
    input  wire [3:0]          S_WSTRB,
    input  wire                S_WLAST,
    input  wire                S_WVALID,
    output wire                S_WREADY,

    output wire [ID_WIDTH-1:0] S_BID,
    output wire [1:0]          S_BRESP,
    output wire                S_BVALID,
    input  wire                S_BREADY,

    // =========================================================================
    // AXI4 Slave Read Channels
    // =========================================================================
    input  wire [ID_WIDTH-1:0] S_ARID,    // Read transaction ID
    input  wire [31:0]         S_ARADDR,  // Read base address
    input  wire [7:0]          S_ARLEN,   // Burst beat length
    input  wire [2:0]          S_ARSIZE,  // Transfer size
    input  wire [1:0]          S_ARBURST, // Burst type
    input  wire                S_ARLOCK,  // Atomic lock indicator
    input  wire [3:0]          S_ARCACHE, // Memory type attributes
    input  wire [2:0]          S_ARPROT,  // Protection level
    input  wire [3:0]          S_ARQOS,   // Quality of service
    input  wire                S_ARVALID, // Read address valid handshake
    output wire                S_ARREADY, // Read address ready handshake

    output reg  [ID_WIDTH-1:0] S_RID,     // Read response ID (echoes S_ARID)
    output wire [31:0]         S_RDATA,   // Read instruction payload
    output wire [1:0]          S_RRESP,   // Read response status (2'b00 = OKAY)
    output reg                 S_RLAST,   // Final beat indicator of the read burst
    output reg                 S_RVALID,  // Read data valid handshake
    input  wire                S_RREADY   // Read data ready handshake
);

    // -------------------------------------------------------------------------
    // Read-Only Status & Permanent Write Channel Tie-Offs
    // -------------------------------------------------------------------------
    assign S_AWREADY = 1'b0;
    assign S_WREADY  = 1'b0;
    assign S_BVALID  = 1'b0;
    assign S_BID     = {ID_WIDTH{1'b0}};
    assign S_BRESP   = 2'b00;
    assign S_RRESP   = 2'b00; // Always return OKAY on reads

    // -------------------------------------------------------------------------
    // Read Burst Engine Finite State Machine
    // -------------------------------------------------------------------------
    localparam R_IDLE  = 2'd0; // Idle state awaiting read address handshake
    localparam R_ISSUE = 2'd1; // Address issued to BRAM; awaiting 1-cycle RAM latency
    localparam R_DATA  = 2'd2; // Presenting valid data to AXI master on R channel

    reg [1:0]  r_state;
    reg [31:0] r_addr;
    reg [7:0]  r_beats_left;

    // Accept read address request only when idle
    assign S_ARREADY = (r_state == R_IDLE);

    // -------------------------------------------------------------------------
    // Embedded BRAM Address and Enable Drive
    // -------------------------------------------------------------------------
    wire        mem_en   = (r_state == R_IDLE && S_ARVALID) || (r_state == R_ISSUE);
    wire [31:0] mem_addr = (r_state == R_IDLE) ? S_ARADDR : r_addr;
    wire [31:0] mem_rdata;

    // Instantiate Synchronous Instruction Memory
    imem #(
        .DEPTH_WORDS(DEPTH_WORDS),
        .HEXFILE(HEXFILE)
    ) u_mem (
        .clk(clk),
        .en(mem_en),
        .addr(mem_addr),
        .rdata(mem_rdata)
    );

    assign S_RDATA = mem_rdata;

    // -------------------------------------------------------------------------
    // Sequential Read State Machine Process
    // -------------------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            r_state      <= R_IDLE;
            r_addr       <= 32'd0;
            r_beats_left <= 8'd0;
            S_RID        <= {ID_WIDTH{1'b0}};
            S_RVALID     <= 1'b0;
            S_RLAST      <= 1'b0;
        end else begin
            case (r_state)
                // -------------------------------------------------------------
                // R_IDLE: Sample New Burst Request on AR Channel
                // -------------------------------------------------------------
                R_IDLE: begin
                    if (S_ARVALID) begin
                        S_RID        <= S_ARID;
                        r_addr       <= S_ARADDR;
                        r_beats_left <= S_ARLEN;
                        r_state      <= R_ISSUE;
                    end
                end

                // -------------------------------------------------------------
                // R_ISSUE: Account for 1-Cycle Synchronous BRAM Read Latency
                // -------------------------------------------------------------
                R_ISSUE: begin
                    // BRAM sampled address on previous rising edge; output is valid now
                    S_RVALID <= 1'b1;
                    S_RLAST  <= (r_beats_left == 8'd0);
                    r_state  <= R_DATA;
                end

                // -------------------------------------------------------------
                // R_DATA: Handshake Beat with Master on R Channel
                // -------------------------------------------------------------
                R_DATA: begin
                    if (S_RVALID && S_RREADY) begin
                        if (S_RLAST) begin
                            // Burst completed
                            S_RVALID <= 1'b0;
                            S_RLAST  <= 1'b0;
                            r_state  <= R_IDLE;
                        end else begin
                            // Advance to next word in burst transfer
                            r_beats_left <= r_beats_left - 8'd1;
                            r_addr       <= r_addr + 32'd4;
                            S_RVALID     <= 1'b0;
                            r_state      <= R_ISSUE;
                        end
                    end
                end

                default: r_state <= R_IDLE;
            endcase
        end
    end

endmodule
