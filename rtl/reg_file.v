// =============================================================================
// Module Name:   reg_file
// Subsystem:     CPU Core Pipeline / Register File
// Architecture:  RV32I 32x32-bit Dual-Read Single-Write Register File
// Purpose:       Provides architectural storage for general-purpose registers
//                x0 through x31. x0 is hardwired to 0 per RISC-V specification.
//                Features two asynchronous read ports and one synchronous write
//                port operating on the falling edge of the system clock.
// Clock/Reset:   - clk: System clock (write occurs on negedge)
//                - No hardware reset on array cells; initialized to zero at startup.
// Interfaces:    - we:  Write enable control signal from MEM/WB stage
//                - ra1, ra2: 5-bit source register addresses from ID stage
//                - wa:  5-bit destination register address from WB stage
//                - wd:  32-bit writeback data operand from WB stage
//                - rd1, rd2: 32-bit asynchronous read data outputs
// Parameters:    None
// =============================================================================

`timescale 1ns/1ps

module reg_file (
    input  wire        clk,  // Clock signal (writes occur on falling edge)
    input  wire        we,   // Register write enable
    input  wire [4:0]  ra1,  // Read address port 1 (rs1)
    input  wire [4:0]  ra2,  // Read address port 2 (rs2)
    input  wire [4:0]  wa,   // Write address port (rd)
    input  wire [31:0] wd,   // Writeback data payload
    output wire [31:0] rd1,  // Read data port 1 (rs1 operand)
    output wire [31:0] rd2   // Read data port 2 (rs2 operand)
);

    // -------------------------------------------------------------------------
    // Architectural Storage Array: 32 words x 32 bits
    // -------------------------------------------------------------------------
    reg [31:0] regs [0:31];
    integer i;

    // Simulation/FPGA power-up initialization to deterministic zero state
    initial begin
        for (i = 0; i < 32; i = i + 1)
            regs[i] = 32'd0;
    end

    // -------------------------------------------------------------------------
    // Asynchronous Read Ports with x0 Hardwired Zero Protection
    // -------------------------------------------------------------------------
    assign rd1 = (ra1 == 5'd0) ? 32'd0 : regs[ra1];
    assign rd2 = (ra2 == 5'd0) ? 32'd0 : regs[ra2];

    // -------------------------------------------------------------------------
    // Synchronous Write Port (Falling-Edge Clocking Scheme)
    // -------------------------------------------------------------------------
    // Register write operations occur on the falling (negative) edge of clk.
    // In a 5-stage pipeline, writeback occurs in the first half of the cycle,
    // ensuring that any subsequent decode stage reading the same register in
    // the second half of the cycle retrieves the updated value. This eliminates
    // the requirement for an explicit MEM/WB to ID forwarding multiplexer.
    // Writes to register x0 are strictly ignored.
    always @(negedge clk) begin
        if (we && (wa != 5'd0))
            regs[wa] <= wd;
    end

endmodule
