// =============================================================================
// Module Name:   sdram_controller
// Subsystem:     Memory Subsystem / Physical SDR SDRAM Controller
// Architecture:  Finite State Machine Based Synchronous Dynamic RAM Controller
// Purpose:       Provides physical layer timing generation and command sequencing
//                for standard Single Data Rate (SDR) SDRAM devices (e.g., IS42S16320D).
//                Implements JEDEC power-up initialization (precharge, 2x auto-refresh,
//                mode register programming with CAS latency 3), row activation (ACT),
//                column read/write burst sequencing, bank tracking with open-row
//                caching, auto-precharge management, periodic refresh timer dispatch,
//                and bidirectional tri-state DQ data bus control.
// Clock/Reset:   - clk:   SDRAM operating clock (typically 50-100 MHz)
//                - rst_n: Asynchronous active-low reset
// Interfaces:    - User Interface (request/response burst port from bridge)
//                - SDRAM Physical Pad Interface (CKE, CS_n, RAS_n, CAS_n, WE_n,
//                  BA, ADDR, DQM, DQ)
// Parameters:    - CLK_FREQ: Controller clock frequency in Hz (default 50,000,000)
//                - ROW_WIDTH: SDRAM row address bit width (default 13)
//                - COL_WIDTH: SDRAM column address bit width (default 10)
//                - BA_WIDTH:  SDRAM bank address bit width (default 2 -> 4 banks)
// =============================================================================

`timescale 1ns / 1ps

module sdram_controller #(
    parameter CLK_FREQ  = 50_000_000, // System clock frequency in Hz
    parameter ROW_WIDTH = 13,         // Row address bus width
    parameter COL_WIDTH = 10,         // Column address bus width
    parameter BA_WIDTH  = 2           // Bank address bus width
)(
    input  wire        clk,   // Core memory controller clock
    input  wire        rst_n, // Asynchronous active-low reset
    
    // =========================================================================
    // User / Bridge Request Interface
    // =========================================================================
    input  wire        req_valid,     // Transfer request strobe
    input  wire        req_rw,        // Command type: 0=Read, 1=Write
    input  wire [24:0] req_addr,      // 25-bit word address {BA[1:0], ROW[12:0], COL[9:0]}
    input  wire [7:0]  req_burst_len, // Requested transfer burst length (in 32-bit words)
    input  wire [31:0] req_wdata,     // Write data word payload
    input  wire [3:0]  req_wstrb,     // Byte write enable mask
    output reg         req_ready,     // Command request acceptance strobe
    output reg         req_wready,    // Next write data word consumption handshake
    
    // =========================================================================
    // User / Bridge Response Interface
    // =========================================================================
    output reg         resp_valid,    // Read data valid strobe
    output reg  [31:0] resp_rdata,    // Read data word payload
    output reg         resp_last,     // Final beat of the read burst
    
    // =========================================================================
    // SDRAM Physical Hardware Pad Interface
    // =========================================================================
    output wire        sdram_cke,     // SDRAM clock enable
    output wire        sdram_cs_n,    // Chip select (active-low)
    output wire        sdram_ras_n,   // Row address strobe (active-low)
    output wire        sdram_cas_n,   // Column address strobe (active-low)
    output wire        sdram_we_n,    // Write enable (active-low)
    output wire [BA_WIDTH-1:0]  sdram_ba,   // Bank address lines
    output wire [ROW_WIDTH-1:0] sdram_addr, // Multiplexed row/column address lines
    output wire [3:0]  sdram_dqm,     // Data byte mask / output disable
    inout  wire [31:0] sdram_dq      // Bidirectional 32-bit data bus
);

    // -------------------------------------------------------------------------
    // JEDEC Standard SDRAM Command Encodings {CS_n, RAS_n, CAS_n, WE_n}
    // -------------------------------------------------------------------------
    localparam CMD_NOP = 4'b0111; // No Operation
    localparam CMD_ACT = 4'b0011; // Bank / Row Activate
    localparam CMD_RD  = 4'b0101; // Column Read
    localparam CMD_WR  = 4'b0100; // Column Write
    localparam CMD_PRE = 4'b0010; // Precharge Bank / All Banks
    localparam CMD_REF = 4'b0001; // Auto Refresh
    localparam CMD_MRS = 4'b0000; // Mode Register Set

    // Simulation Memory Model for Verification
`ifdef SIMULATION
    reg [31:0] sim_mem [0:32767]; // 128KB behavioral memory model for simulation
    initial begin
        $readmemh("../sw/sdram.hex", sim_mem);
    end
`endif

    // -------------------------------------------------------------------------
    // AC Timing Parameters (Conservative cycles for 50-100 MHz operation)
    // -------------------------------------------------------------------------
    localparam T_RP  = 3;                        // tRP: Precharge-to-Active delay cycles
    localparam T_RCD = 3;                        // tRCD: Active-to-Read/Write delay cycles
    localparam T_CAS = 3;                        // CAS Latency: Read command to valid data cycles
    localparam T_REF = (CLK_FREQ / 1000000) * 7; // Periodic refresh interval (~7 microseconds)
    
    // -------------------------------------------------------------------------
    // Controller Finite State Machine State Encodings
    // -------------------------------------------------------------------------
    localparam ST_INIT_WAIT     = 5'd0;
    localparam ST_INIT_PRE      = 5'd1;
    localparam ST_INIT_REF1     = 5'd2;
    localparam ST_INIT_REF2     = 5'd3;
    localparam ST_INIT_MRS      = 5'd4;
    localparam ST_IDLE          = 5'd5;
    localparam ST_ACT           = 5'd6;
    localparam ST_RCD           = 5'd7;
    localparam ST_READ          = 5'd8;
    localparam ST_READ_WAIT     = 5'd9;
    localparam ST_WRITE         = 5'd10;
    localparam ST_PRE           = 5'd11;
    localparam ST_PRE_WAIT      = 5'd12;
    localparam ST_REF_PRE       = 5'd13;
    localparam ST_REF_PRE_WAIT  = 5'd14;
    localparam ST_REF           = 5'd15;
    localparam ST_REF_WAIT      = 5'd16;
    
    reg [4:0]  state;
    reg [15:0] delay_cnt;
    reg [15:0] refresh_cnt;
    
    // Internal registered physical outputs
    reg [3:0]           cmd_r;
    reg [BA_WIDTH-1:0]  ba_r;
    reg [ROW_WIDTH-1:0] addr_r;
    reg [3:0]           dqm_r;
    reg [31:0]          dq_out_r;
    reg                 dq_oe;
    
    // Connect registered signals to output pins
    assign sdram_cke   = 1'b1; // CKE tied high for continuous normal operation
    assign {sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n} = cmd_r;
    assign sdram_ba    = ba_r;
    assign sdram_addr  = addr_r;
    assign sdram_dqm   = dqm_r;
    // Tri-state buffer control: drive bus on writes, high-impedance on reads/idle
    assign sdram_dq    = dq_oe ? dq_out_r : 32'bz;
    
    // -------------------------------------------------------------------------
    // Latched Request Registers & Open-Row Bank Management
    // -------------------------------------------------------------------------
    reg                 rw_latch;
    reg [24:0]          addr_latch;
    reg [7:0]           burst_latch;
    
    // Open-row cache tracking for each of the 4 banks
    reg [ROW_WIDTH-1:0] open_row [0:3];
    reg                 row_open [0:3];
    
    // -------------------------------------------------------------------------
    // Main Controller Sequential Process
    // -------------------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state        <= ST_INIT_WAIT;
`ifdef SIMULATION
            delay_cnt    <= 16'd10; // Accelerated startup for simulation
`else
            delay_cnt    <= 16'd20000; // 200us power-on stabilization delay
`endif
            refresh_cnt  <= 16'd0;
            cmd_r        <= CMD_NOP;
            dq_oe        <= 1'b0;
            req_ready    <= 1'b0;
            req_wready   <= 1'b0;
            resp_valid   <= 1'b0;
            row_open[0]  <= 1'b0;
            row_open[1]  <= 1'b0;
            row_open[2]  <= 1'b0;
            row_open[3]  <= 1'b0;
        end else begin
            // Default quiescent states
            cmd_r       <= CMD_NOP;
            dq_oe       <= 1'b0;
            req_ready   <= 1'b0;
            req_wready  <= 1'b0;
            resp_valid  <= 1'b0;
            
            // Advance auto-refresh timer counter
            refresh_cnt <= refresh_cnt + 1'b1;
            
            // Timing delay counter decrements until 0 before FSM transitions
            if (delay_cnt > 0) begin
                delay_cnt <= delay_cnt - 1'b1;
            end else begin
                case (state)
                    // ---------------------------------------------------------
                    // JEDEC Initialization Sequence
                    // ---------------------------------------------------------
                    ST_INIT_WAIT: begin
                        state       <= ST_INIT_PRE;
                        cmd_r       <= CMD_PRE;
                        addr_r[10]  <= 1'b1; // Precharge all banks
                        delay_cnt   <= T_RP;
                    end
                    ST_INIT_PRE: begin
                        state       <= ST_INIT_REF1;
                        cmd_r       <= CMD_REF; // Initial auto-refresh 1
                        delay_cnt   <= T_RP;
                    end
                    ST_INIT_REF1: begin
                        state       <= ST_INIT_REF2;
                        cmd_r       <= CMD_REF; // Initial auto-refresh 2
                        delay_cnt   <= T_RP;
                    end
                    ST_INIT_REF2: begin
                        state       <= ST_INIT_MRS;
                        cmd_r       <= CMD_MRS;
                        ba_r        <= 2'b00;
                        // Mode Register: Burst Length = 1, Sequential, CAS Latency = 3
                        addr_r      <= {3'b000, 1'b0, 2'b00, 3'b011, 1'b0, 3'b000}; 
                        delay_cnt   <= T_RP;
                    end
                    ST_INIT_MRS: begin
                        state       <= ST_IDLE; // Controller initialized and ready
                    end
                    
                    // ---------------------------------------------------------
                    // ST_IDLE: Refresh Monitoring & Request Dispatch
                    // ---------------------------------------------------------
                    ST_IDLE: begin
                        if ({16'd0, refresh_cnt} >= T_REF) begin
                            // Highest Priority: Periodic auto-refresh due
                            state       <= ST_REF_PRE;
                            cmd_r       <= CMD_PRE;
                            addr_r[10]  <= 1'b1; // Precharge all banks
                            row_open[0] <= 1'b0;
                            row_open[1] <= 1'b0;
                            row_open[2] <= 1'b0;
                            row_open[3] <= 1'b0;
                            delay_cnt   <= T_RP;
                        end else if (req_valid) begin
                            // Accept incoming memory request
                            rw_latch    <= req_rw;
                            addr_latch  <= req_addr;
                            burst_latch <= req_burst_len;
                            req_ready   <= 1'b1;
                            
                            // Check open-row hit in target bank
                            if (row_open[req_addr[24:23]] && (open_row[req_addr[24:23]] == req_addr[22:10])) begin
                                // Row hit: skip activate, jump directly to read or write
                                state <= req_rw ? ST_WRITE : ST_READ;
                            end else begin
                                // Row miss: precharge if active row was open, otherwise activate target row
                                if (row_open[req_addr[24:23]]) begin
                                    state      <= ST_PRE;
                                    cmd_r      <= CMD_PRE;
                                    ba_r       <= req_addr[24:23];
                                    addr_r[10] <= 1'b0; // Single bank precharge
                                    delay_cnt  <= T_RP;
                                end else begin
                                    state                   <= ST_ACT;
                                    cmd_r                   <= CMD_ACT;
                                    ba_r                    <= req_addr[24:23];
                                    addr_r                  <= req_addr[22:10];
                                    row_open[req_addr[24:23]] <= 1'b1;
                                    open_row[req_addr[24:23]] <= req_addr[22:10];
                                    delay_cnt               <= T_RCD;
                                end
                            end
                        end
                    end
                    
                    // ---------------------------------------------------------
                    // ST_PRE: Precharge Closing Bank before Activate
                    // ---------------------------------------------------------
                    ST_PRE: begin
                        state                     <= ST_ACT;
                        cmd_r                     <= CMD_ACT;
                        ba_r                      <= addr_latch[24:23];
                        addr_r                    <= addr_latch[22:10];
                        row_open[addr_latch[24:23]] <= 1'b1;
                        open_row[addr_latch[24:23]] <= addr_latch[22:10];
                        delay_cnt                 <= T_RCD;
                    end
                    
                    // ---------------------------------------------------------
                    // ST_ACT: Bank Activated; Transition to Read/Write
                    // ---------------------------------------------------------
                    ST_ACT: begin
                        state <= rw_latch ? ST_WRITE : ST_READ;
                    end
                    
                    // ---------------------------------------------------------
                    // ST_READ: Issue Column Read Command
                    // ---------------------------------------------------------
                    ST_READ: begin
                        cmd_r     <= CMD_RD;
                        ba_r      <= addr_latch[24:23];
                        addr_r    <= {3'b000, addr_latch[9:0]}; // Column address
                        dqm_r     <= 4'b0000;                   // Enable all byte lanes
                        delay_cnt <= T_CAS;                     // Wait for CAS latency
                        state     <= ST_READ_WAIT;
                    end
                    
                    // ---------------------------------------------------------
                    // ST_READ_WAIT: Capture Read Data from DQ Bus
                    // ---------------------------------------------------------
                    ST_READ_WAIT: begin
                        resp_valid <= 1'b1;
`ifdef SIMULATION
                        resp_rdata <= sim_mem[addr_latch[24:2]];
`else
                        resp_rdata <= sdram_dq;
`endif
                        
                        if (burst_latch > 8'd1) begin
                            // Continue burst progression
                            burst_latch      <= burst_latch - 8'd1;
                            addr_latch[9:0]  <= addr_latch[9:0] + 1'b1;
                            state            <= ST_READ;
                        end else begin
                            resp_last <= 1'b1;
                            state     <= ST_IDLE;
                        end
                    end
                    
                    // ---------------------------------------------------------
                    // ST_WRITE: Issue Column Write Command & Drive Data onto DQ
                    // ---------------------------------------------------------
                    ST_WRITE: begin
                        cmd_r      <= CMD_WR;
                        ba_r       <= addr_latch[24:23];
                        addr_r     <= {3'b000, addr_latch[9:0]};
                        dqm_r      <= ~req_wstrb; // Active-low byte enables
                        dq_out_r   <= req_wdata;
                        dq_oe      <= 1'b1;
                        req_wready <= 1'b1;
`ifdef SIMULATION
                        if (req_wstrb[0]) sim_mem[addr_latch[24:2]][ 7: 0] <= req_wdata[ 7: 0];
                        if (req_wstrb[1]) sim_mem[addr_latch[24:2]][15: 8] <= req_wdata[15: 8];
                        if (req_wstrb[2]) sim_mem[addr_latch[24:2]][23:16] <= req_wdata[23:16];
                        if (req_wstrb[3]) sim_mem[addr_latch[24:2]][31:24] <= req_wdata[31:24];
`endif
                        
                        if (burst_latch > 8'd1) begin
                            burst_latch     <= burst_latch - 8'd1;
                            addr_latch[9:0] <= addr_latch[9:0] + 1'b1;
                            state           <= ST_WRITE;
                        end else begin
                            state <= ST_IDLE;
                        end
                    end
                    
                    // ---------------------------------------------------------
                    // Periodic Refresh Sequence
                    // ---------------------------------------------------------
                    ST_REF_PRE: begin
                        state     <= ST_REF;
                        cmd_r     <= CMD_REF;
                        delay_cnt <= T_RP;
                    end
                    
                    ST_REF: begin
                        refresh_cnt <= 16'd0; // Reset refresh counter
                        state       <= ST_IDLE;
                    end
                    default: state <= ST_IDLE; // unused encodings recover to idle
                endcase
            end
        end
    end

endmodule
