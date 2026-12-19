// =============================================================================
// Module Name:   mul_div_unit
// Subsystem:     CPU Core Pipeline / Hardware Math Extension (RV32M)
// Architecture:  RV32M Multiplier and Restoring Iterative Divider Unit
// Purpose:       Executes hardware integer multiplication and division operations
//                defined by the RISC-V standard "M" extension. Performs 32x32-bit
//                signed/unsigned multiplications yielding 64-bit products in a
//                single cycle, and executes 32-step iterative restoring division
//                and remainder calculations with full RISC-V exception compliance
//                (divide-by-zero and signed overflow cases).
// Clock/Reset:   - clk:   System clock
//                - rst_n: Asynchronous active-low reset
// Interfaces:    - Handshake: start, done, busy
//                - Function code: op (funct3[2:0])
//                - Data operands: a (rs1), b (rs2)
//                - Output: result (32-bit quotient, remainder, or product half)
// Parameters:    None
// =============================================================================

`timescale 1ns/1ps

module mul_div_unit (
    input  wire        clk,      // Core system clock
    input  wire        rst_n,    // Active-low asynchronous reset
    input  wire        start,    // Execution trigger pulse from EX stage
    input  wire [2:0]  op,       // 3-bit operation code (matches instruction funct3 field)
    input  wire [31:0] a,        // Source operand A (rs1)
    input  wire [31:0] b,        // Source operand B (rs2)
    output reg  [31:0] result,   // 32-bit computed result
    output reg         done,     // 1-cycle completion pulse indicating result is valid
    output wire        busy      // High during active multi-cycle division execution
);

    // -------------------------------------------------------------------------
    // RV32M Operation Encodings (funct3 definitions)
    // -------------------------------------------------------------------------
    localparam OP_MUL    = 3'b000; // Multiplication (low 32 bits, signed x signed)
    localparam OP_MULH   = 3'b001; // Multiplication high (signed x signed)
    localparam OP_MULHSU = 3'b010; // Multiplication high (signed x unsigned)
    localparam OP_MULHU  = 3'b011; // Multiplication high (unsigned x unsigned)
    localparam OP_DIV    = 3'b100; // Signed division
    localparam OP_DIVU   = 3'b101; // Unsigned division
    localparam OP_REM    = 3'b110; // Signed remainder
    localparam OP_REMU   = 3'b111; // Unsigned remainder

    // -------------------------------------------------------------------------
    // Finite State Machine (FSM) State Encodings
    // -------------------------------------------------------------------------
    localparam S_IDLE     = 2'd0;  // Quiescent state awaiting start request
    localparam S_MUL_DONE = 2'd1;  // Single-cycle multiply completion state
    localparam S_DIV      = 2'd2;  // Multi-cycle restoring division iterative state
    localparam S_DIV_DONE = 2'd3;  // Division result formatting and completion state

    reg [1:0] state;

    // -------------------------------------------------------------------------
    // Signed/Unsigned Operand Conditioning & Multiplier Datapath
    // -------------------------------------------------------------------------
    // Determine operand signs based on the requested operation
    wire a_sign = (op == OP_MULH || op == OP_MULHSU || op == OP_DIV || op == OP_REM) ? a[31] : 1'b0;
    wire b_sign = (op == OP_MULH || op == OP_DIV    || op == OP_REM)                 ? b[31] : 1'b0;
    
    // Extend operands to 33 bits with appropriate sign bit to unify signed and unsigned arithmetic
    wire signed [32:0] a_ext   = $signed({a_sign, a});
    wire signed [32:0] b_ext   = $signed({b_sign, b});
    wire signed [65:0] mul_res = a_ext * b_ext; // 66-bit signed product

    // -------------------------------------------------------------------------
    // Iterative Restoring Divider Registers & State
    // -------------------------------------------------------------------------
    reg [4:0]  div_cnt;      // 5-bit iteration counter (down-counts from 31 to 0)
    reg [31:0] div_q;        // Working quotient shift register
    reg [32:0] div_r;        // Working remainder accumulator
    reg        neg_q, neg_r; // Sign correction tracking flags for quotient and remainder
    reg        div_by_zero;  // Divide-by-zero condition flag
    reg        div_overflow; // Signed division overflow condition flag (-2^31 / -1)
    reg [31:0] b_abs_reg;    // Registered absolute value of divisor

    wire is_div_rem = op[2]; // Bit 2 distinguishes multiply (0) from divide/remainder (1)
    
    // Unsigned absolute value calculations for magnitude-based division algorithm
    wire [31:0] a_abs = (a_sign && a[31]) ? -a : a;
    wire [31:0] b_abs = (b_sign && b[31]) ? -b : b;

    // Unit busy signal asserted whenever FSM is outside IDLE
    assign busy = (state != S_IDLE);

    // -------------------------------------------------------------------------
    // Multiplier / Divider Sequential Process
    // -------------------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state        <= S_IDLE;
            done         <= 1'b0;
            result       <= 32'd0;
            div_cnt      <= 5'd0;
            div_q        <= 32'd0;
            div_r        <= 33'd0;
            neg_q        <= 1'b0;
            neg_r        <= 1'b0;
            div_by_zero  <= 1'b0;
            div_overflow <= 1'b0;
            b_abs_reg    <= 32'd0;
        end else begin
            done <= 1'b0; // Default single-cycle pulse deassertion
            
            case (state)
                // -------------------------------------------------------------
                // S_IDLE: Awaiting Start Pulse
                // -------------------------------------------------------------
                S_IDLE: begin
                    if (start) begin
                        if (!is_div_rem) begin
                            // Fast 1-cycle multiply execution
                            state  <= S_MUL_DONE;
                            result <= (op == OP_MUL) ? mul_res[31:0] : mul_res[63:32];
                        end else begin
                            // Initialize 32-step restoring division sequence
                            state       <= S_DIV;
                            div_cnt     <= 5'd31;
                            div_q       <= a_abs;
                            div_r       <= 33'd0;
                            // Precalculate sign requirements and RISC-V corner cases
                            neg_q       <= (op == OP_DIV || op == OP_REM) && (a[31] ^ b[31]) && (b != 0);
                            neg_r       <= (op == OP_DIV || op == OP_REM) && a[31];
                            div_by_zero <= (b == 0);
                            // RISC-V Overflow: 0x80000000 / 0xFFFFFFFF (-2147483648 / -1)
                            div_overflow<= (op == OP_DIV || op == OP_REM) && (a == 32'h8000_0000) && (b == 32'hFFFF_FFFF);
                            b_abs_reg   <= b_abs;
                        end
                    end
                end
                
                // -------------------------------------------------------------
                // S_MUL_DONE: Multiply Completed
                // -------------------------------------------------------------
                S_MUL_DONE: begin
                    done  <= 1'b1;
                    state <= S_IDLE;
                end
                
                // -------------------------------------------------------------
                // S_DIV: 32-Step Restoring Division Shift & Subtract Loop
                // -------------------------------------------------------------
                S_DIV: begin
                    if (div_by_zero || div_overflow) begin
                        // Immediately transition to completion if corner case detected
                        state <= S_DIV_DONE;
                    end else begin
                        // Restoring division iteration step:
                        // Compare accumulated remainder shifted with next quotient bit against divisor
                        if ({div_r[31:0], div_q[31]} >= {1'b0, b_abs_reg}) begin
                            div_r <= {div_r[31:0], div_q[31]} - {1'b0, b_abs_reg};
                            div_q <= {div_q[30:0], 1'b1};
                        end else begin
                            div_r <= {div_r[31:0], div_q[31]};
                            div_q <= {div_q[30:0], 1'b0};
                        end
                        
                        // Counter step and completion detection
                        if (div_cnt == 5'd0) begin
                            state <= S_DIV_DONE;
                        end else begin
                            div_cnt <= div_cnt - 1'b1;
                        end
                    end
                end
                
                // -------------------------------------------------------------
                // S_DIV_DONE: Format and Emit Division / Remainder Result
                // -------------------------------------------------------------
                S_DIV_DONE: begin
                    done  <= 1'b1;
                    state <= S_IDLE;
                    // Standard RISC-V corner case resolution rules:
                    if (div_by_zero) begin
                        // Division by zero: DIV/DIVU yields -1 (all 1s); REM/REMU yields dividend
                        result <= (op == OP_DIV || op == OP_DIVU) ? 32'hFFFF_FFFF : a;
                    end else if (div_overflow) begin
                        // Signed overflow: DIV yields -2^31 (0x80000000); REM yields 0
                        result <= (op == OP_DIV) ? 32'h8000_0000 : 32'd0;
                    end else begin
                        // Apply two's complement sign correction if necessary
                        if (op == OP_DIV || op == OP_DIVU)
                            result <= neg_q ? -div_q : div_q;
                        else
                            result <= neg_r ? -div_r[31:0] : div_r[31:0];
                    end
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
