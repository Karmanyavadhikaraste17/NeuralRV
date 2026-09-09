// mul_div_unit.v
// RV32M hardware multiplier/divider
module mul_div_unit (
    input  wire        clk, rst_n,
    input  wire        start,
    input  wire [2:0]  op,       // funct3
    input  wire [31:0] a, b,     // rs1, rs2
    output reg  [31:0] result,
    output reg         done,
    output wire        busy
);

    // Opcodes per RV32M
    localparam OP_MUL    = 3'b000;
    localparam OP_MULH   = 3'b001;
    localparam OP_MULHSU = 3'b010;
    localparam OP_MULHU  = 3'b011;
    localparam OP_DIV    = 3'b100;
    localparam OP_DIVU   = 3'b101;
    localparam OP_REM    = 3'b110;
    localparam OP_REMU   = 3'b111;

    // States
    localparam S_IDLE     = 2'd0;
    localparam S_MUL_DONE = 2'd1;
    localparam S_DIV      = 2'd2;
    localparam S_DIV_DONE = 2'd3;

    reg [1:0] state;

    // Operand signs for multiply and divide
    wire a_sign = (op == OP_MULH || op == OP_MULHSU || op == OP_DIV || op == OP_REM) ? a[31] : 1'b0;
    wire b_sign = (op == OP_MULH || op == OP_DIV || op == OP_REM) ? b[31] : 1'b0;
    
    // Extend to 33 bits for signed/unsigned mixed operations
    wire signed [32:0] a_ext = $signed({a_sign, a});
    wire signed [32:0] b_ext = $signed({b_sign, b});
    wire signed [65:0] mul_res = a_ext * b_ext;

    // Divider registers
    reg [4:0]  div_cnt;
    reg [31:0] div_q;
    reg [32:0] div_r;
    reg        neg_q, neg_r;
    reg        div_by_zero, div_overflow;
    reg [31:0] b_abs_reg;

    wire is_div_rem = op[2];
    
    // Absolute values for restoring division
    wire [31:0] a_abs = (a_sign && a[31]) ? -a : a;
    wire [31:0] b_abs = (b_sign && b[31]) ? -b : b;

    assign busy = (state != S_IDLE);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= S_IDLE;
            done <= 1'b0;
            result <= 32'd0;
            div_cnt <= 5'd0;
            div_q <= 32'd0;
            div_r <= 33'd0;
            neg_q <= 1'b0;
            neg_r <= 1'b0;
            div_by_zero <= 1'b0;
            div_overflow <= 1'b0;
            b_abs_reg <= 32'd0;
        end else begin
            done <= 1'b0; // Default 1-cycle pulse
            
            case (state)
                S_IDLE: begin
                    if (start) begin
                        if (!is_div_rem) begin
                            state <= S_MUL_DONE;
                            result <= (op == OP_MUL) ? mul_res[31:0] : mul_res[63:32];
                        end else begin
                            state <= S_DIV;
                            div_cnt <= 5'd31;
                            div_q <= a_abs;
                            div_r <= 33'd0;
                            // Precalculate sign requirements and RISC-V special cases
                            neg_q <= (op == OP_DIV || op == OP_REM) && (a[31] ^ b[31]) && (b != 0);
                            neg_r <= (op == OP_DIV || op == OP_REM) && a[31];
                            div_by_zero <= (b == 0);
                            div_overflow <= (op == OP_DIV || op == OP_REM) && (a == 32'h8000_0000) && (b == 32'hFFFF_FFFF);
                            b_abs_reg <= b_abs;
                        end
                    end
                end
                
                S_MUL_DONE: begin
                    done <= 1'b1;
                    state <= S_IDLE;
                end
                
                S_DIV: begin
                    if (div_by_zero || div_overflow) begin
                        state <= S_DIV_DONE;
                    end else begin
                        // Restoring division iteration
                        if ({div_r[31:0], div_q[31]} >= {1'b0, b_abs_reg}) begin
                            div_r <= {div_r[31:0], div_q[31]} - {1'b0, b_abs_reg};
                            div_q <= {div_q[30:0], 1'b1};
                        end else begin
                            div_r <= {div_r[31:0], div_q[31]};
                            div_q <= {div_q[30:0], 1'b0};
                        end
                        
                        if (div_cnt == 0) begin
                            state <= S_DIV_DONE;
                        end else begin
                            div_cnt <= div_cnt - 1'b1;
                        end
                    end
                end
                
                S_DIV_DONE: begin
                    done <= 1'b1;
                    state <= S_IDLE;
                    if (div_by_zero) begin
                        result <= (op == OP_DIV || op == OP_DIVU) ? 32'hFFFF_FFFF : a;
                    end else if (div_overflow) begin
                        result <= (op == OP_DIV) ? 32'h8000_0000 : 32'd0;
                    end else begin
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
