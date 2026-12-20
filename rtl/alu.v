/* =============================================================================
 * ?? DESI HINGLISH TUTORIAL: ALU (Arithmetic Logic Unit) ??
 * Bhai, yeh file tumhare CPU ka "Calculator" ya "Bheja" hai.
 * Jab bhi tumhara RISC-V C-code koi calculation karta hai (jaise a = b + c),
 * toh data yahan par aata hai. 
 *
 * Yeh ek PURE COMBINATIONAL block hai. Iska matlab isme koi clock nahi hoti.
 * Jaise hi inputs (a aur b) aate hain, turant calculation karke output de deta hai.
 * 
 * Kaise Connect Hota Hai?
 * -  aur  tumhare inputs hain (registers se aate hain).
 * - lu_ctrl ek 4-bit ka signal hai jo control unit se aata hai, yeh batata hai ki 
 *   karna kya hai (Add, Sub, AND, OR, Shift).
 * - zero, lt, aur ltu flags hain. Jab IF-ELSE conditions check hoti hain 
 *   (jaise if a == b), toh yeh flags true/false batate hain branch hone ke liye.
 * ============================================================================= */
// =============================================================================
// Module Name:   alu
// Subsystem:     CPU Core Pipeline / Execution Datapath
// Architecture:  RV32I / RV32IM RISC-V 32-bit Arithmetic Logic Unit
// Purpose:       Executes arithmetic, logical, shift, and relational comparison
//                operations for RV32I base integer instructions. Generates
//                equality (zero), signed less-than (lt), and unsigned less-than
//                (ltu) comparison status flags for branch condition resolution.
// Clock/Reset:   Pure combinational datapath block (asynchronous).
// Interfaces:    - a, b: 32-bit source operands from register file / immediate / PC
//                - alu_ctrl: 4-bit operation selector decoded from opcode & funct3/funct7
//                - result: 32-bit computed output
//                - zero, lt, ltu: Branch condition evaluation flags
// Parameters:    None
// =============================================================================

`timescale 1ns/1ps

module alu (
    input  wire [31:0] a,        // Source operand A (rs1, PC, or zero)
    input  wire [31:0] b,        // Source operand B (rs2 or sign-extended immediate)
    input  wire [3:0]  alu_ctrl, // 4-bit control code selecting operation
    output reg  [31:0] result,   // 32-bit primary arithmetic/logical result
    output wire        zero,     // Asserted when result equals 0 (BEQ/BNE evaluation)
    output wire        lt,       // Signed comparison flag: asserted when (signed) a < (signed) b
    output wire        ltu       // Unsigned comparison flag: asserted when (unsigned) a < (unsigned) b
);

    // -------------------------------------------------------------------------
    // ALU Control Encodings (Harris & Harris standard RV32 datapath mapping)
    // -------------------------------------------------------------------------
    localparam ALU_ADD  = 4'b0000; // Addition: a + b
    localparam ALU_SUB  = 4'b0001; // Subtraction: a - b
    localparam ALU_AND  = 4'b0010; // Bitwise AND: a & b
    localparam ALU_OR   = 4'b0011; // Bitwise OR: a | b
    localparam ALU_XOR  = 4'b0100; // Bitwise XOR: a ^ b
    localparam ALU_SLL  = 4'b0101; // Shift Left Logical: a << b[4:0]
    localparam ALU_SRL  = 4'b0110; // Shift Right Logical: a >> b[4:0]
    localparam ALU_SRA  = 4'b0111; // Shift Right Arithmetic: as >>> b[4:0]
    localparam ALU_SLT  = 4'b1000; // Set Less Than (Signed): (as < bs) ? 1 : 0
    localparam ALU_SLTU = 4'b1001; // Set Less Than Unsigned: (a < b) ? 1 : 0

    // Signed operand casting for arithmetic comparison and arithmetic right shift
    wire signed [31:0] as = a;
    wire signed [31:0] bs = b;

    // -------------------------------------------------------------------------
    // Combinational Evaluation Process
    // -------------------------------------------------------------------------
    always @(*) begin
        case (alu_ctrl)
            ALU_ADD:  result = a + b;
            ALU_SUB:  result = a - b;
            ALU_AND:  result = a & b;
            ALU_OR:   result = a | b;
            ALU_XOR:  result = a ^ b;
            ALU_SLL:  result = a << b[4:0];
            ALU_SRL:  result = a >> b[4:0];
            ALU_SRA:  result = as >>> b[4:0];
            ALU_SLT:  result = {31'd0, (as < bs)};
            ALU_SLTU: result = {31'd0, (a < b)};
            default:  result = 32'd0;
        endcase
    end

    // -------------------------------------------------------------------------
    // Branch Condition Evaluation Flags
    // -------------------------------------------------------------------------
    assign zero = (result == 32'd0); // Equality indicator
    assign lt   = (as < bs);          // Signed relational flag (BLT, BGE)
    assign ltu  = (a < b);            // Unsigned relational flag (BLTU, BGEU)

endmodule

