(* blackbox *)
module DSP_MUL #(parameter AW = 1, parameter BW = 1, parameter YW = 1) (input [AW-1:0] A, input [BW-1:0] B, output [YW-1:0] Y);
endmodule
(* blackbox *)
module CARRY_ALU #(parameter AW = 1, parameter BW = 1, parameter YW = 1) (input [AW-1:0] A, input [BW-1:0] B, input CI, input BI, output [YW-1:0] X, output [YW-1:0] Y, output [YW-1:0] CO);
endmodule
