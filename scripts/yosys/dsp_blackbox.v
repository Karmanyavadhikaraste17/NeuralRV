// Hard-block abstraction used ONLY by scripts/yosys_report.py (depth mode).
// Cyclone IV maps multipliers to 18x18 embedded multipliers and adders /
// comparators to dedicated carry chains. A plain `abc -lut 4` would instead
// build them from LUTs and grossly overstate logic depth, so each such
// operator is replaced by one opaque box (= one level in `ltp`).
// Rule of thumb for reading the report on Cyclone IV C7: one LUT level plus
// local routing ~0.7-1.0 ns; a 32-bit carry chain ~2-3 ns; an 18x18
// multiplier ~4-5 ns (unregistered).
(* techmap_celltype = "$macc" *)
module _box_macc (A, B, Y);
    parameter A_WIDTH = 1;
    parameter B_WIDTH = 1;
    parameter Y_WIDTH = 1;
    parameter CONFIG = 1'b0;
    parameter CONFIG_WIDTH = 1;
    input  [A_WIDTH-1:0] A;
    input  [B_WIDTH-1:0] B;
    output [Y_WIDTH-1:0] Y;
    DSP_MUL #(.AW(A_WIDTH), .BW(B_WIDTH), .YW(Y_WIDTH)) _TECHMAP_REPLACE_ (.A(A), .B(B), .Y(Y));
endmodule

(* techmap_celltype = "$mul" *)
module _box_mul (A, B, Y);
    parameter A_SIGNED = 0;
    parameter B_SIGNED = 0;
    parameter A_WIDTH = 1;
    parameter B_WIDTH = 1;
    parameter Y_WIDTH = 1;
    input  [A_WIDTH-1:0] A;
    input  [B_WIDTH-1:0] B;
    output [Y_WIDTH-1:0] Y;
    DSP_MUL #(.AW(A_WIDTH), .BW(B_WIDTH), .YW(Y_WIDTH)) _TECHMAP_REPLACE_ (.A(A), .B(B), .Y(Y));
endmodule

(* techmap_celltype = "$alu" *)
module _box_alu (A, B, CI, BI, X, Y, CO);
    parameter A_SIGNED = 0;
    parameter B_SIGNED = 0;
    parameter A_WIDTH = 1;
    parameter B_WIDTH = 1;
    parameter Y_WIDTH = 1;
    input  [A_WIDTH-1:0] A;
    input  [B_WIDTH-1:0] B;
    input  CI, BI;
    output [Y_WIDTH-1:0] X, Y, CO;
    CARRY_ALU #(.AW(A_WIDTH), .BW(B_WIDTH), .YW(Y_WIDTH)) _TECHMAP_REPLACE_ (.A(A), .B(B), .CI(CI), .BI(BI), .X(X), .Y(Y), .CO(CO));
endmodule
