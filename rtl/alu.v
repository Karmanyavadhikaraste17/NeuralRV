// -----------------------------------------------------------------------
// alu.v - 32-bit ALU for the RV32I single-cycle core
// -----------------------------------------------------------------------
module alu (
    input  wire [31:0] a,
    input  wire [31:0] b,
    input  wire [3:0]  alu_ctrl,
    output reg  [31:0] result,
    output wire         zero,
    output wire         lt,     // signed   a < b
    output wire         ltu     // unsigned a < b
);
    localparam ALU_ADD  = 4'b0000;
    localparam ALU_SUB  = 4'b0001;
    localparam ALU_AND  = 4'b0010;
    localparam ALU_OR   = 4'b0011;
    localparam ALU_XOR  = 4'b0100;
    localparam ALU_SLL  = 4'b0101;
    localparam ALU_SRL  = 4'b0110;
    localparam ALU_SRA  = 4'b0111;
    localparam ALU_SLT  = 4'b1000;
    localparam ALU_SLTU = 4'b1001;

    wire signed [31:0] as = a;
    wire signed [31:0] bs = b;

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

    assign zero = (result == 32'd0);
    assign lt   = (as < bs);
    assign ltu  = (a < b);
endmodule
