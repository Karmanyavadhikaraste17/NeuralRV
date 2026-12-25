// =============================================================================
// Module Name:   control_unit
// Subsystem:     CPU Core Pipeline / Instruction Decode (ID) Stage
// Architecture:  RV32IM / Custom Coprocessor Control Unit
// Purpose:       Decodes RISC-V 32-bit instructions (opcode, funct3, funct7) into
//                synchronous datapath control vectors for the 5-stage pipeline.
//                Decomposed into a Main Decoder (datapath muxes, branch/jump flags,
//                memory read/write, coprocessor triggers) and an ALU Decoder
//                (4-bit operation code generation).
// Clock/Reset:   Pure combinational logic (asynchronous).
// Interfaces:    - Instruction decode fields: opcode, funct3, funct7
//                - Pipeline control: reg_write, mem_write, mem_read, result_src,
//                  alu_src_a, alu_src_b, branch, jump, jump_reg, alu_ctrl
//                - Hazard detection aids: uses_rs1, uses_rs2
//                - Execution unit extensions: mul_div, csr_we, is_mret, is_ecall
//                - Custom NPU triggers: npu_start_trigger, npu_wait_trigger,
//                  npu_swap_trigger
// Parameters:    None
// =============================================================================

`timescale 1ns/1ps

module control_unit (
    // Instruction decode inputs
    input  wire [6:0] opcode,            // Instruction opcode field (instr[6:0])
    input  wire [2:0] funct3,            // Instruction 3-bit function code (instr[14:12])
    input  wire [6:0] funct7,            // Instruction 7-bit function code (instr[31:25])

    // Primary pipeline datapath controls
    output reg        reg_write,         // Register file write enable in WB stage
    output reg        mem_write,         // Data memory / bus write enable in MEM stage
    output reg  [1:0] result_src,        // WB data mux: 00=ALU, 01=MEM_RDATA, 10=PC+4, 11=CSR_RDATA
    output reg  [1:0] alu_src_a,         // ALU operand A mux: 00=rs1, 01=PC, 10=zero
    output reg        alu_src_b,         // ALU operand B mux: 0=rs2, 1=imm
    output reg        branch,            // Conditional branch instruction indicator
    output reg        jump,              // Unconditional jump instruction indicator (JAL/JALR)
    output reg        jump_reg,          // Indirect jump register indicator (JALR)
    output wire [3:0] alu_ctrl,          // 4-bit decoded ALU operation code
    output reg        mem_read,          // Memory load instruction indicator (triggers load hazard checks)
    output reg        uses_rs1,          // Hazard logic: instruction reads rs1
    output reg        uses_rs2,          // Hazard logic: instruction reads rs2
    output reg        mul_div,           // RV32M multiplier/divider unit enable
    output reg        csr_we,            // CSR register write enable
    output reg        is_mret,           // Machine-mode trap return instruction
    output reg        is_ecall,          // Environment call exception instruction
    output reg        npu_start_trigger, // Custom coprocessor start / DMA transfer pulse
    output reg        npu_wait_trigger,  // Custom coprocessor synchronization / barrier wait
    output reg        npu_swap_trigger,  // Custom coprocessor ping-pong buffer swap pulse
    output reg        illegal            // Unknown major opcode / non-32-bit encoding (added Dec 2026)
);

    // Internal intermediate control: 2-bit ALU operation class
    reg [1:0] alu_op;

    // -------------------------------------------------------------------------
    // Main Decoder Process
    // -------------------------------------------------------------------------
    // Evaluates instruction opcode to determine primary datapath flow, memory
    // access types, register write enables, and coprocessor interactions.
    always @(*) begin
        // Safe default assignments (quiescent / NOP state)
        illegal           = 1'b0;
        reg_write         = 1'b0;
        mem_write         = 1'b0;
        mem_read          = 1'b0;
        result_src        = 2'b00;
        alu_src_a         = 2'b00;
        alu_src_b         = 1'b0;
        branch            = 1'b0;
        jump              = 1'b0;
        jump_reg          = 1'b0;
        uses_rs1          = 1'b0;
        uses_rs2          = 1'b0;
        mul_div           = 1'b0;
        csr_we            = 1'b0;
        is_mret           = 1'b0;
        is_ecall          = 1'b0;
        npu_start_trigger = 1'b0;
        npu_wait_trigger  = 1'b0;
        npu_swap_trigger  = 1'b0;
        alu_op            = 2'b00;

        case (opcode)
            // -----------------------------------------------------------------
            // R-Type Instructions: Base Integer ALU or RV32M Hardware Math
            // -----------------------------------------------------------------
            7'b0110011: begin
                reg_write  = 1'b1;
                alu_src_a  = 2'b00; // rs1
                alu_src_b  = 1'b0;  // rs2
                result_src = 2'b00; // ALU output
                alu_op     = 2'b10; // R-type ALU decode
                uses_rs1   = 1'b1;
                uses_rs2   = 1'b1;
                // funct7 == 7'b0000001 designates standard RV32M extension
                if (funct7 == 7'b0000001)
                    mul_div = 1'b1;
            end

            // -----------------------------------------------------------------
            // I-Type ALU Instructions (OP-IMM: ADDI, SLTI, XORI, ORI, ANDI, etc.)
            // -----------------------------------------------------------------
            7'b0010011: begin
                reg_write  = 1'b1;
                alu_src_a  = 2'b00; // rs1
                alu_src_b  = 1'b1;  // sign-extended immediate
                result_src = 2'b00; // ALU output
                alu_op     = 2'b10; // I-type ALU decode
                uses_rs1   = 1'b1;
            end

            // -----------------------------------------------------------------
            // Load Instructions (LB, LH, LW, LBU, LHU)
            // -----------------------------------------------------------------
            7'b0000011: begin
                reg_write  = 1'b1;
                mem_read   = 1'b1;
                alu_src_a  = 2'b00; // rs1 (base address)
                alu_src_b  = 1'b1;  // immediate offset
                result_src = 2'b01; // Data from memory
                alu_op     = 2'b00; // Perform ADD for effective address calculation
                uses_rs1   = 1'b1;
            end

            // -----------------------------------------------------------------
            // Store Instructions (SB, SH, SW)
            // -----------------------------------------------------------------
            7'b0100011: begin
                mem_write  = 1'b1;
                alu_src_a  = 2'b00; // rs1 (base address)
                alu_src_b  = 1'b1;  // immediate offset
                alu_op     = 2'b00; // Perform ADD for effective address calculation
                uses_rs1   = 1'b1;
                uses_rs2   = 1'b1;  // Store data operand
            end

            // -----------------------------------------------------------------
            // Conditional Branch Instructions (BEQ, BNE, BLT, BGE, BLTU, BGEU)
            // -----------------------------------------------------------------
            7'b1100011: begin
                branch   = 1'b1;
                alu_src_a= 2'b00; // rs1
                alu_src_b= 1'b0;  // rs2
                alu_op   = 2'b01; // Perform SUB to generate zero / lt / ltu condition flags
                uses_rs1 = 1'b1;
                uses_rs2 = 1'b1;
            end

            // -----------------------------------------------------------------
            // Jump and Link (JAL)
            // -----------------------------------------------------------------
            7'b1101111: begin
                reg_write  = 1'b1;
                jump       = 1'b1;
                result_src = 2'b10; // Link address (PC + 4)
            end

            // -----------------------------------------------------------------
            // Jump and Link Register (JALR)
            // -----------------------------------------------------------------
            7'b1100111: begin
                reg_write  = 1'b1;
                jump       = 1'b1;
                jump_reg   = 1'b1;  // Target computed as (rs1 + imm) & ~1
                alu_src_a  = 2'b00; // rs1
                alu_src_b  = 1'b1;  // immediate offset
                result_src = 2'b10; // Link address (PC + 4)
                alu_op     = 2'b00; // Perform ADD for target address calculation
                uses_rs1   = 1'b1;
            end

            // -----------------------------------------------------------------
            // Load Upper Immediate (LUI)
            // -----------------------------------------------------------------
            7'b0110111: begin
                reg_write  = 1'b1;
                alu_src_a  = 2'b10; // Constant zero
                alu_src_b  = 1'b1;  // Immediate ({instr[31:12], 12'd0})
                result_src = 2'b00; // ALU output
                alu_op     = 2'b00; // 0 + immediate
            end

            // -----------------------------------------------------------------
            // Add Upper Immediate to PC (AUIPC)
            // -----------------------------------------------------------------
            7'b0010111: begin
                reg_write  = 1'b1;
                alu_src_a  = 2'b01; // Instruction fetch PC
                alu_src_b  = 1'b1;  // Immediate ({instr[31:12], 12'd0})
                result_src = 2'b00; // ALU output
                alu_op     = 2'b00; // PC + immediate
            end

            // -----------------------------------------------------------------
            // System and Privileged Instructions (SYSTEM)
            // -----------------------------------------------------------------
            7'b1110011: begin
                if (funct3 == 3'b000) begin
                    // Environment call / Trap return
                    if (funct7 == 7'b0011000)
                        is_mret  = 1'b1;
                    else if (funct7 == 7'b0000000)
                        is_ecall = 1'b1;
                end else begin
                    // CSR Instructions: CSRRW, CSRRS, CSRRC
                    csr_we     = 1'b1;
                    reg_write  = 1'b1;
                    result_src = 2'b11; // CSR read data to destination register
                    uses_rs1   = (funct3[2] == 1'b0); // Immediate variants do not use rs1
                end
            end

            // -----------------------------------------------------------------
            // Custom Coprocessor-0 Instructions (NPU Hardware Acceleration)
            // -----------------------------------------------------------------
            7'b0001011: begin
                if (funct3 == 3'b000) begin
                    // npu.start / dma.transfer: initiates DMA payload movement & computation
                    npu_start_trigger = 1'b1;
                    uses_rs1          = 1'b1; // Source address
                    uses_rs2          = 1'b1; // Destination address
                end else if (funct3 == 3'b001) begin
                    // npu.wait: repeats itself until the DMA is done (interruptible)
                    npu_wait_trigger  = 1'b1;
                end else if (funct3 == 3'b010) begin
                    // npu.swap: toggles front/back double buffers for ping-pong operation
                    npu_swap_trigger  = 1'b1;
                end
            end

            // -----------------------------------------------------------------
            // Default / Undefined Opcode: Quiescent NOP behavior
            // -----------------------------------------------------------------
            // FENCE / FENCE.I: no-op on this in-order core (legal)
            7'b0001111: ;

            // -----------------------------------------------------------------
            // Default / Undefined Opcode -> illegal-instruction exception
            // (mcause = 2). Before Dec 2026 unknown opcodes silently executed
            // as NOPs, which hid wild jumps into data. Only the major opcode is
            // checked (funct3/funct7 sub-encodings are not validated).
            // -----------------------------------------------------------------
            default: begin
                illegal = 1'b1;
            end
        endcase
    end

    // -------------------------------------------------------------------------
    // ALU Decoder Process
    // -------------------------------------------------------------------------
    // Maps 2-bit alu_op class along with funct3 and funct7 to the 4-bit ALU control.
    reg [3:0] alu_ctrl_r;
    always @(*) begin
        case (alu_op)
            2'b00: alu_ctrl_r = 4'b0000; // ADD (address calculations, AUIPC, LUI)
            2'b01: alu_ctrl_r = 4'b0001; // SUB (branch condition comparisons)
            2'b10: begin
                // Detailed function code decoding for R-type and I-type ALU instructions
                case (funct3)
                    3'b000: alu_ctrl_r = (opcode[5] && funct7[5]) ? 4'b0001 : 4'b0000; // SUB : ADD
                    3'b001: alu_ctrl_r = 4'b0101; // SLL  (Shift Left Logical)
                    3'b010: alu_ctrl_r = 4'b1000; // SLT  (Set Less Than - Signed)
                    3'b011: alu_ctrl_r = 4'b1001; // SLTU (Set Less Than - Unsigned)
                    3'b100: alu_ctrl_r = 4'b0100; // XOR  (Bitwise Exclusive OR)
                    3'b101: alu_ctrl_r = funct7[5] ? 4'b0111 : 4'b0110; // SRA : SRL
                    3'b110: alu_ctrl_r = 4'b0011; // OR   (Bitwise OR)
                    3'b111: alu_ctrl_r = 4'b0010; // AND  (Bitwise AND)
                    default: alu_ctrl_r = 4'b0000;
                endcase
            end
            default: alu_ctrl_r = 4'b0000;
        endcase
    end

    assign alu_ctrl = alu_ctrl_r;

endmodule
