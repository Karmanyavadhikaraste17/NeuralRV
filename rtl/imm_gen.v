// =============================================================================
// Module Name:   imm_gen
// Subsystem:     CPU Core Pipeline / Instruction Decode (ID) Stage
// Architecture:  RV32I / RV32IM Immediate Generation Logic
// Purpose:       Extracts and sign-extends or zero-pads immediate operands from
//                the 32-bit instruction word according to RISC-V base integer
//                instruction encoding formats (I-type, S-type, B-type, U-type,
//                J-type, and Custom Coprocessor instructions).
// Clock/Reset:   Pure combinational logic (asynchronous).
// Interfaces:    - instr: 32-bit raw instruction fetched from instruction cache
//                - imm:   32-bit sign-extended immediate emitted to ID/EX registers
// Parameters:    None
// =============================================================================

`timescale 1ns/1ps

module imm_gen (
    input  wire [31:0] instr, // 32-bit fetched RISC-V instruction word
    output reg  [31:0] imm    // 32-bit formatted, sign-extended immediate
);

    // Extract opcode bits to determine instruction immediate layout format
    wire [6:0] opcode = instr[6:0];

    // -------------------------------------------------------------------------
    // Immediate Field Extraction and Sign Extension
    // -------------------------------------------------------------------------
    always @(*) begin
        case (opcode)
            // -----------------------------------------------------------------
            // I-Type Instructions:
            //   - Load operations (LB, LH, LW, LBU, LHU: 7'b0000011)
            //   - Immediate arithmetic/logic (ADDI, SLTI, ANDI, etc.: 7'b0010011)
            //   - Indirect jump (JALR: 7'b1100111)
            //   - System / CSR instructions (CSRRW, CSRRS, CSRRC: 7'b1110011)
            // Format: sign_extend(instr[31:20])
            // -----------------------------------------------------------------
            7'b0000011,
            7'b0010011,
            7'b1100111,
            7'b1110011:
                imm = {{20{instr[31]}}, instr[31:20]};

            // -----------------------------------------------------------------
            // S-Type Instructions:
            //   - Store operations (SB, SH, SW: 7'b0100011)
            //   - Custom Coprocessor-0 instructions (NPU configuration: 7'b0001011)
            // Format: sign_extend({instr[31:25], instr[11:7]})
            // -----------------------------------------------------------------
            7'b0100011,
            7'b0001011:
                imm = {{20{instr[31]}}, instr[31:25], instr[11:7]};

            // -----------------------------------------------------------------
            // B-Type Instructions:
            //   - Conditional branch instructions (BEQ, BNE, BLT, BGE, BLTU, BGEU)
            // Format: sign_extend({instr[31], instr[7], instr[30:25], instr[11:8], 1'b0})
            // -----------------------------------------------------------------
            7'b1100011:
                imm = {{19{instr[31]}}, instr[31], instr[7], instr[30:25], instr[11:8], 1'b0};

            // -----------------------------------------------------------------
            // U-Type Instructions:
            //   - Load Upper Immediate (LUI: 7'b0110111)
            //   - Add Upper Immediate to PC (AUIPC: 7'b0010111)
            // Format: {instr[31:12], 12'h000}
            // -----------------------------------------------------------------
            7'b0110111,
            7'b0010111:
                imm = {instr[31:12], 12'd0};

            // -----------------------------------------------------------------
            // J-Type Instructions:
            //   - Jump and Link (JAL: 7'b1101111)
            // Format: sign_extend({instr[31], instr[19:12], instr[20], instr[30:21], 1'b0})
            // -----------------------------------------------------------------
            7'b1101111:
                imm = {{11{instr[31]}}, instr[31], instr[19:12], instr[20], instr[30:21], 1'b0};

            // -----------------------------------------------------------------
            // Default Case: R-type, fence, or unrecognized opcodes
            // -----------------------------------------------------------------
            default:
                imm = 32'd0;
        endcase
    end

endmodule
