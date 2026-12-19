// =============================================================================
// Module Name:   axi4_dmem_slave
// Subsystem:     Memory Subsystem / Data RAM AXI4 Slave Wrapper
// Architecture:  Full AXI4 Read/Write Burst-Capable On-Chip Memory Slave
// Purpose:       Wraps on-chip synchronous data RAM (data_mem.v) to provide full
//                AXI4 slave connectivity for the CPU L1 data cache and DMA engines.
//                Supports multi-beat incremental (INCR) write and read bursts,
//                passes through byte-write enable strobes (WSTRB), manages write
//                response handshakes (B channel), and echoes transaction IDs (AWID/ARID).
// Clock/Reset:   - clk:   Bus system clock
//                - rst_n: Asynchronous active-low reset
// Interfaces:    - AXI4 Slave Write Channels (AW, W, B)
//                - AXI4 Slave Read Channels (AR, R)
// Parameters:    - DEPTH_WORDS: Memory capacity in 32-bit words (default 1024)
//                - ID_WIDTH:    AXI transaction ID bus width (default 4)
// =============================================================================

`timescale 1ns/1ps

module axi4_dmem_slave #(
    parameter DEPTH_WORDS = 1024, // Data RAM size in 32-bit words
    parameter ID_WIDTH    = 4,    // AXI transaction ID bit width
    parameter INIT_HEX    = ""    // Optional $readmemh image (word per line); "" = no init
) (
    input  wire        clk,        // System clock
    input  wire        rst_n,      // Asynchronous active-low reset

    // =========================================================================
    // AXI4 Slave Write Channels
    // =========================================================================
    input  wire [ID_WIDTH-1:0] S_AWID,    // Write address transaction ID
    input  wire [31:0]         S_AWADDR,  // Write base address
    input  wire [7:0]          S_AWLEN,   // Write burst beat count
    input  wire [2:0]          S_AWSIZE,  // Write transfer size
    input  wire [1:0]          S_AWBURST, // Write burst type
    input  wire                S_AWLOCK,  // Atomic lock indicator
    input  wire [3:0]          S_AWCACHE, // Memory type attributes
    input  wire [2:0]          S_AWPROT,  // Protection level
    input  wire [3:0]          S_AWQOS,   // Quality of service
    input  wire                S_AWVALID, // Write address valid handshake
    output wire                S_AWREADY, // Write address ready handshake

    input  wire [31:0]         S_WDATA,   // Write beat data payload
    input  wire [3:0]          S_WSTRB,   // Byte write enable mask
    input  wire                S_WLAST,   // Final write beat indicator
    input  wire                S_WVALID,  // Write data valid handshake
    output wire                S_WREADY,  // Write data ready handshake

    output reg  [ID_WIDTH-1:0] S_BID,     // Write response ID (echoes S_AWID)
    output wire [1:0]          S_BRESP,   // Write response status (2'b00 = OKAY)
    output reg                 S_BVALID,  // Write response valid handshake
    input  wire                S_BREADY,  // Write response ready handshake

    // =========================================================================
    // AXI4 Slave Read Channels
    // =========================================================================
    input  wire [ID_WIDTH-1:0] S_ARID,    // Read address transaction ID
    input  wire [31:0]         S_ARADDR,  // Read base address
    input  wire [7:0]          S_ARLEN,   // Read burst beat count
    input  wire [2:0]          S_ARSIZE,  // Read transfer size
    input  wire [1:0]          S_ARBURST, // Read burst type
    input  wire                S_ARLOCK,  // Atomic lock indicator
    input  wire [3:0]          S_ARCACHE, // Memory type attributes
    input  wire [2:0]          S_ARPROT,  // Protection level
    input  wire [3:0]          S_ARQOS,   // Quality of service
    input  wire                S_ARVALID, // Read address valid handshake
    output wire                S_ARREADY, // Read address ready handshake

    output reg  [ID_WIDTH-1:0] S_RID,     // Read response ID (echoes S_ARID)
    output wire [31:0]         S_RDATA,   // Read data payload
    output wire [1:0]          S_RRESP,   // Read response status (2'b00 = OKAY)
    output reg                 S_RLAST,   // Final read beat indicator
    output reg                 S_RVALID,  // Read data valid handshake
    input  wire                S_RREADY   // Read data ready handshake
);

    assign S_BRESP = 2'b00; // Always return OKAY response on writes
    assign S_RRESP = 2'b00; // Always return OKAY response on reads

    // -------------------------------------------------------------------------
    // Write Burst State Machine
    // -------------------------------------------------------------------------
    localparam W_IDLE = 2'd0; // Awaiting new write address handshake
    localparam W_DATA = 2'd1; // Accepting write data beats on W channel
    localparam W_RESP = 2'd2; // Issuing write completion response on B channel

    reg [1:0]  w_state;
    reg [31:0] w_addr;
    reg [1:0]  r_state;                // read FSM state (declared early: used by S_WREADY)
    localparam R_ISSUE_EARLY = 2'd1;   // == R_ISSUE below

    // Accept new write address when idle and no unacknowledged B response is pending
    assign S_AWREADY = (w_state == W_IDLE) && (!S_BVALID || S_BREADY);
    // FIX (Dec 2026): the BRAM is single-ported. A write beat must not share the
    // cycle in which the read FSM re-issues its address (R_ISSUE), otherwise the
    // read returns the word at the *write* address. Hold WREADY low for that cycle.
    assign S_WREADY  = (w_state == W_DATA) && (r_state != R_ISSUE_EARLY);
    wire   w_beat    = S_WVALID && S_WREADY;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            w_state  <= W_IDLE;
            w_addr   <= 32'd0;
            S_BID    <= {ID_WIDTH{1'b0}};
            S_BVALID <= 1'b0;
        end else begin
            // Complete B channel handshake
            if (S_BVALID && S_BREADY)
                S_BVALID <= 1'b0;

            case (w_state)
                // -------------------------------------------------------------
                // W_IDLE: Sample Write Address and ID
                // -------------------------------------------------------------
                W_IDLE: begin
                    if (S_AWVALID && S_AWREADY) begin
                        w_addr  <= S_AWADDR;
                        S_BID   <= S_AWID;
                        w_state <= W_DATA;
                    end
                end

                // -------------------------------------------------------------
                // W_DATA: Accept Incremental Write Data Beats
                // -------------------------------------------------------------
                W_DATA: begin
                    if (w_beat) begin
                        w_addr <= w_addr + 32'd4;
                        if (S_WLAST) begin
                            S_BVALID <= 1'b1; // Trigger B channel write response
                            w_state  <= W_IDLE;
                        end
                    end
                end

                default: w_state <= W_IDLE;
            endcase
        end
    end

    // -------------------------------------------------------------------------
    // Read Burst State Machine
    // -------------------------------------------------------------------------
    localparam R_IDLE  = 2'd0; // Awaiting read address handshake
    localparam R_ISSUE = 2'd1; // Address issued to BRAM; awaiting 1-cycle latency
    localparam R_DATA  = 2'd2; // Presenting valid data on R channel

    reg [31:0] r_addr;
    reg [7:0]  r_beats_left;

    assign S_ARREADY = (r_state == R_IDLE);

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
                // R_IDLE: Latch Read Burst Parameters
                // -------------------------------------------------------------
                R_IDLE: begin
                    if (S_ARVALID && S_ARREADY) begin
                        S_RID        <= S_ARID;
                        r_addr       <= S_ARADDR;
                        r_beats_left <= S_ARLEN;
                        r_state      <= R_ISSUE;
                    end
                end

                // -------------------------------------------------------------
                // R_ISSUE: Wait for Synchronous RAM Read Output
                // -------------------------------------------------------------
                R_ISSUE: begin
                    S_RVALID <= 1'b1;
                    S_RLAST  <= (r_beats_left == 8'd0);
                    r_state  <= R_DATA;
                end

                // -------------------------------------------------------------
                // R_DATA: Handshake Beat on R Channel
                // -------------------------------------------------------------
                R_DATA: begin
                    if (S_RVALID && S_RREADY) begin
                        if (S_RLAST) begin
                            S_RVALID <= 1'b0;
                            S_RLAST  <= 1'b0;
                            r_state  <= R_IDLE;
                        end else begin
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

    // -------------------------------------------------------------------------
    // Embedded Data RAM Instantiation & Address Multiplexing
    // -------------------------------------------------------------------------
    wire mem_we = w_beat;
    wire mem_re = (r_state == R_IDLE && S_ARVALID) || (r_state == R_ISSUE);

    // On the initial cycle of a read request, route S_ARADDR directly to the BRAM
    // to absorb the 1-cycle latency; subsequent beats use registered r_addr.
    wire [31:0] mem_addr = w_beat ? w_addr :
                           ((r_state == R_IDLE) ? S_ARADDR : r_addr);
    wire [31:0] mem_rdata;

    // Instantiate On-Chip Data RAM
    data_mem #(
        .DEPTH_WORDS(DEPTH_WORDS),
        .INIT_HEX(INIT_HEX)
    ) u_mem (
        .clk(clk),
        .we(mem_we),
        .re(mem_re),
        .wstrb(S_WSTRB),
        .addr(mem_addr),
        .wdata(S_WDATA),
        .rdata(mem_rdata)
    );

    assign S_RDATA = mem_rdata;

endmodule
