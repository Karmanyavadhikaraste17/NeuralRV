// =============================================================================
// nrv_dot4_core.v -- NeuralRV INT8 SIMD dot-product datapath (shared core)
// -----------------------------------------------------------------------------
// ONE datapath, TWO couplings. This exact module is instantiated by:
//   * cfu.v          -> tight coupling (VexRiscv CFU custom instruction)
//   * nrv_dot4_wb.v  -> loose coupling (Wishbone memory-mapped peripheral)
// so any cycle difference measured between them is caused by the coupling,
// not by the arithmetic.
//
// Arithmetic (matches CONTRACTS.md section 1, weights symmetric, w_zp = 0):
//   dot = sum_{i=0..3} (int8(x.byte[i]) + off) * int8(w.byte[i])
//   off = -x_zp, a signed 9-bit input offset (range -127..128)
//   acc is a 32-bit two's complement accumulator (wraps like int32 C code).
//
// Ops (op[2:0], applied when op_valid=1, one per cycle, single-cycle):
//   0 MAC      acc <= acc + dot(x,w)        result = acc + dot
//   1 CLRMAC   acc <= dot(x,w)              result = dot
//   2 READ     acc unchanged                result = acc
//   3 SETACC   acc <= v (e.g. load bias)    result = v
//   4 SETOFF   off <= v[8:0]                result = acc
//   5 DOT      acc unchanged                result = dot (stateless)
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module nrv_dot4_core (
    input  wire        clk,
    input  wire        rst,        // synchronous, active-high (LiteX convention)
    input  wire        op_valid,
    input  wire [2:0]  op,
    input  wire [31:0] x,          // 4 packed int8 activations (byte0 = element k)
    input  wire [31:0] w,          // 4 packed int8 weights
    input  wire [31:0] v,          // value for SETACC / SETOFF (kept off the multiplier inputs)
    output wire [31:0] result,     // value the op returns (combinational)
    output wire [31:0] acc_q,      // current accumulator
    output wire [8:0]  off_q       // current input offset
);
    reg  signed [31:0] acc;
    reg  signed [8:0]  off;

    // int8 + off needs 10 bits in general: x in [-128,127], off = -x_zp in
    // [-127,128] -> (x - x_zp) in [-255,255]. 10-bit operands are exact.
    wire signed [9:0]  xe0 = $signed({{2{x[7]}},  x[7:0]})   + $signed({off[8], off});
    wire signed [9:0]  xe1 = $signed({{2{x[15]}}, x[15:8]})  + $signed({off[8], off});
    wire signed [9:0]  xe2 = $signed({{2{x[23]}}, x[23:16]}) + $signed({off[8], off});
    wire signed [9:0]  xe3 = $signed({{2{x[31]}}, x[31:24]}) + $signed({off[8], off});

    wire signed [7:0]  w0 = w[7:0];
    wire signed [7:0]  w1 = w[15:8];
    wire signed [7:0]  w2 = w[23:16];
    wire signed [7:0]  w3 = w[31:24];

    wire signed [17:0] p0 = xe0 * w0;
    wire signed [17:0] p1 = xe1 * w1;
    wire signed [17:0] p2 = xe2 * w2;
    wire signed [17:0] p3 = xe3 * w3;

    wire signed [19:0] dot   = (p0 + p1) + (p2 + p3);
    wire signed [31:0] dot32 = {{12{dot[19]}}, dot};

    reg  signed [31:0] res;
    always @(*) begin
        case (op)
            3'd0:    res = acc + dot32;
            3'd1:    res = dot32;
            3'd2:    res = acc;
            3'd3:    res = v;
            3'd4:    res = acc;
            3'd5:    res = dot32;
            default: res = acc;
        endcase
    end

    always @(posedge clk) begin
        if (rst) begin
            acc <= 32'sd0;
            off <= 9'sd0;
        end else if (op_valid) begin
            case (op)
                3'd0, 3'd1, 3'd3: acc <= res;
                3'd4:             off <= v[8:0];
                default: ;
            endcase
        end
    end

    assign result = res;
    assign acc_q  = acc;
    assign off_q  = off;
endmodule

`default_nettype wire
