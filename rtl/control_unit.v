// -----------------------------------------------------------------------
// control_unit.v - decodes opcode/funct3/funct7 into datapath control
// signals. Structured as main_decoder + alu_decoder, the classic
// Harris & Harris single-cycle RISC-V control scheme.
// -----------------------------------------------------------------------
module control_unit (
    input  wire [6:0] opcode,
    input  wire [2:0] funct3,
    input  wire [6:0] funct7,

    output reg        reg_write,
    output reg        mem_write,
    output reg  [1:0] result_src,   // 00=alu, 01=mem_rdata, 10=pc+4
    output reg  [1:0] alu_src_a,    // 00=rs1, 01=pc, 10=zero
    output reg         alu_src_b,   // 0=rs2,  1=imm
    output reg         branch,
    output reg         jump,
    output reg         jump_reg,    // JALR (target = rs1+imm, not pc+imm)
    output wire [3:0] alu_ctrl,
    output reg        mem_read,
    output reg        uses_rs1,
    output reg        uses_rs2,
    output reg        mul_div,
    output reg        csr_we,
    output reg        is_mret,
    output reg        is_ecall
);
    reg [1:0] alu_op;

    // ---------------------------------------------------------------
    // Main decoder
    // ---------------------------------------------------------------
    always @(*) begin
        // safe defaults (NOP-like / no side effects)
        reg_write  = 1'b0;
        mem_write  = 1'b0;
        mem_read   = 1'b0;
        result_src = 2'b00;
        alu_src_a  = 2'b00;
        alu_src_b  = 1'b0;
        branch     = 1'b0;
        jump       = 1'b0;
        jump_reg   = 1'b0;
        uses_rs1   = 1'b0;
        uses_rs2   = 1'b0;
        mul_div    = 1'b0;
        csr_we     = 1'b0;
        is_mret    = 1'b0;
        is_ecall   = 1'b0;
        alu_op     = 2'b00;

        case (opcode)
            7'b0110011: begin // R-type (OP) or RV32M
                reg_write = 1'b1;
                alu_src_a = 2'b00;
                alu_src_b = 1'b0;
                result_src = 2'b00;
                alu_op = 2'b10;
                uses_rs1 = 1'b1;
                uses_rs2 = 1'b1;
                if (funct7 == 7'b0000001) mul_div = 1'b1;
            end
            7'b0010011: begin // I-type ALU (OP-IMM)
                reg_write = 1'b1;
                alu_src_a = 2'b00;
                alu_src_b = 1'b1;
                result_src = 2'b00;
                alu_op = 2'b10;
                uses_rs1 = 1'b1;
            end
            7'b0000011: begin // LOAD
                reg_write = 1'b1;
                mem_read  = 1'b1;
                alu_src_a = 2'b00;
                alu_src_b = 1'b1;
                result_src = 2'b01;
                alu_op = 2'b00; // ADD for address calc
                uses_rs1 = 1'b1;
            end
            7'b0100011: begin // STORE
                mem_write = 1'b1;
                alu_src_a = 2'b00;
                alu_src_b = 1'b1;
                alu_op = 2'b00; // ADD for address calc
                uses_rs1 = 1'b1;
                uses_rs2 = 1'b1;
            end
            7'b1100011: begin // BRANCH
                branch = 1'b1;
                alu_src_a = 2'b00;
                alu_src_b = 1'b0;
                alu_op = 2'b01; // SUB -> zero/lt/ltu flags
                uses_rs1 = 1'b1;
                uses_rs2 = 1'b1;
            end
            7'b1101111: begin // JAL
                reg_write = 1'b1;
                jump = 1'b1;
                result_src = 2'b10; // pc+4
            end
            7'b1100111: begin // JALR
                reg_write = 1'b1;
                jump = 1'b1;
                jump_reg = 1'b1;
                alu_src_a = 2'b00;
                alu_src_b = 1'b1;
                result_src = 2'b10; // pc+4
                alu_op = 2'b00;
                uses_rs1 = 1'b1;
            end
            7'b0110111: begin // LUI
                reg_write = 1'b1;
                alu_src_a = 2'b10; // zero
                alu_src_b = 1'b1;  // imm
                result_src = 2'b00;
                alu_op = 2'b00;    // ADD (0+imm)
            end
            7'b0010111: begin // AUIPC
                reg_write = 1'b1;
                alu_src_a = 2'b01; // pc
                alu_src_b = 1'b1;  // imm
                result_src = 2'b00;
                alu_op = 2'b00;    // ADD (pc+imm)
            end
            7'b1110011: begin // SYSTEM
                if (funct3 == 3'b000) begin
                    if (funct7 == 7'b0011000) is_mret = 1'b1;
                    else if (funct7 == 7'b0000000) is_ecall = 1'b1;
                end else begin
                    // CSRRW, CSRRS, CSRRC
                    csr_we = 1'b1;
                    reg_write = 1'b1;
                    result_src = 2'b11; // 11 means CSR rdata
                    uses_rs1 = (funct3[2] == 1'b0); // If not immediate, uses rs1
                end
            end
            default: begin
                // unsupported opcode -> NOP
            end
        endcase
    end

    // ---------------------------------------------------------------
    // ALU decoder
    // ---------------------------------------------------------------
    reg [3:0] alu_ctrl_r;
    always @(*) begin
        case (alu_op)
            2'b00: alu_ctrl_r = 4'b0000; // ADD
            2'b01: alu_ctrl_r = 4'b0001; // SUB
            2'b10: begin
                case (funct3)
                    3'b000: alu_ctrl_r = (opcode[5] && funct7[5]) ? 4'b0001 : 4'b0000;
                    3'b001: alu_ctrl_r = 4'b0101; // SLL
                    3'b010: alu_ctrl_r = 4'b1000; // SLT
                    3'b011: alu_ctrl_r = 4'b1001; // SLTU
                    3'b100: alu_ctrl_r = 4'b0100; // XOR
                    3'b101: alu_ctrl_r = funct7[5] ? 4'b0111 : 4'b0110; // SRA : SRL
                    3'b110: alu_ctrl_r = 4'b0011; // OR
                    3'b111: alu_ctrl_r = 4'b0010; // AND
                    default: alu_ctrl_r = 4'b0000;
                endcase
            end
            default: alu_ctrl_r = 4'b0000;
        endcase
    end
    assign alu_ctrl = alu_ctrl_r;
endmodule
