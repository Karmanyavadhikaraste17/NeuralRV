// =============================================================================
// Module Name:   nrv_requant
// Subsystem:     NeuralRV NPU v2
// Purpose:       Bit-exact per-channel INT32 -> INT8 requantization
//                (TFLite / gemmlowp semantics, see CONTRACTS.md s.1):
//                  a      = acc + bias                       (32-bit wrap)
//                  x      = a << max(shift,0)                (32-bit wrap)
//                  s      = SRDHM(x, M0)
//                  m      = RDBPOT(s, max(-shift,0))
//                  out8   = clamp(y_zp + m, act_min, act_max)
//                SRDHM: INT32_MIN*INT32_MIN -> INT32_MAX; otherwise
//                  (a*b + nudge) / 2^31 with C (truncate-toward-zero) division,
//                  nudge = 2^30 if a*b >= 0 else 1 - 2^30.
//                RDBPOT: mask=(1<<e)-1, rem=x&mask, thr=(mask>>1)+(x<0),
//                  (x>>>e) + (rem>thr).
//                y_zp + m is evaluated with 33 bits (no wrap) before clamping.
// Pipeline:      3 stages, fully pipelined (1 result / cycle), latency 3.
//                S1: bias add + left shift   S2: 32x32 signed mult + nudge
//                S3: /2^31 (trunc), RDBPOT, + y_zp, clamp
//                A TAG travels with the data (e.g. channel index).
// Parameters:    shift is 6-bit two's complement ([-32,31]; contract range is
//                [-31,30]).
//                DP_RESET=0 (v2.1 default): data/tag pipeline registers have
//                no reset (they are only consumed under the reset valid bits);
//                DP_RESET=1 restores the v2.0 all-reset style.
// Clocking:      under `NRV_ASIC the whole unit runs on an ICG clock that is
//                enabled only while a value is in flight (idle -> no clock).
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module nrv_requant #(
    parameter integer TAGW     = 8,
    parameter integer DP_RESET = 0
) (
    input  wire              clk,
    input  wire              rst_n,
    input  wire              in_valid,
    input  wire [31:0]       in_acc,
    input  wire [31:0]       in_bias,
    input  wire [31:0]       in_m0,
    input  wire [5:0]        in_shift,
    input  wire [7:0]        in_yzp,
    input  wire [7:0]        in_min,
    input  wire [7:0]        in_max,
    input  wire [TAGW-1:0]   in_tag,
    output reg               out_valid,
    output reg  [7:0]        out_q,
    output reg  [TAGW-1:0]   out_tag
);
    // ---------------- clock (ICG while idle under NRV_ASIC) ----------------
    reg  v1, v2;
    wire qclk;
`ifdef NRV_ASIC
    nrv_icg u_icg (.clk(clk), .en(in_valid | v1 | v2 | out_valid), .test_en(1'b0), .gclk(qclk));
`else
    assign qclk = clk;
`endif

    // ---------------- Stage 1 ----------------
    wire [31:0] a    = in_acc + in_bias;
    wire        sneg = in_shift[5];
    wire [4:0]  ls   = sneg ? 5'd0 : in_shift[4:0];
    wire [5:0]  nsh  = 6'd0 - in_shift;               // -shift (valid when sneg)
    wire [5:0]  rs   = sneg ? nsh : 6'd0;             // 1..32

    reg [31:0]       x1, m01;
    reg [5:0]        rs1;
    reg [7:0]        zp1, mn1, mx1;
    reg [TAGW-1:0]   t1;
    always @(posedge qclk or negedge rst_n) begin
        if (!rst_n) v1 <= 1'b0;
        else        v1 <= in_valid;
    end

    // ---------------- Stage 2 ----------------
    wire signed [63:0] ab    = $signed(x1) * $signed(m01);
    wire signed [63:0] nudge = ab[63] ? (64'sd1 - 64'sd1073741824) : 64'sd1073741824;
    wire               sat   = (x1 == 32'h8000_0000) && (m01 == 32'h8000_0000);

    reg              sat2;
    reg signed [63:0] p2;
    reg [5:0]        rs2;
    reg [7:0]        zp2, mn2, mx2;
    reg [TAGW-1:0]   t2;
    always @(posedge qclk or negedge rst_n) begin
        if (!rst_n) v2 <= 1'b0;
        else        v2 <= v1;
    end

    // ---------------- Stage 3 ----------------
    // truncating division by 2^31: add (2^31 - 1) for negative dividends
    wire signed [63:0] pc  = p2 + (p2[63] ? 64'sd2147483647 : 64'sd0);
    wire signed [63:0] qd  = pc >>> 31;
    wire signed [31:0] srd = sat2 ? 32'sh7FFF_FFFF : qd[31:0];

    // RDBPOT with exponent e = rs2 (0..32; contract range 0..31)
    wire [32:0] mask33 = (33'd1 << rs2) - 33'd1;
    wire [31:0] mask   = mask33[31:0];
    wire [31:0] rem    = srd & mask;
    wire [31:0] thr    = (mask >> 1) + {31'd0, srd[31]};
    wire signed [31:0] shf = srd >>> rs2;
    wire signed [32:0] m   = {shf[31], shf} + ((rem > thr) ? 33'sd1 : 33'sd0);
    wire signed [32:0] yz  = m + {{25{zp2[7]}}, zp2};
    wire signed [32:0] lo  = {{25{mn2[7]}}, mn2};
    wire signed [32:0] hi  = {{25{mx2[7]}}, mx2};
    wire signed [32:0] c1  = (yz < lo) ? lo : yz;
    wire signed [32:0] c2  = (c1 > hi) ? hi : c1;

    always @(posedge qclk or negedge rst_n) begin
        if (!rst_n) out_valid <= 1'b0;
        else        out_valid <= v2;
    end

    // ---------------- data / tag registers ----------------
    generate
        if (DP_RESET != 0) begin : g_rst
            always @(posedge qclk or negedge rst_n) begin
                if (!rst_n) begin
                    x1 <= 32'd0; m01 <= 32'd0; rs1 <= 6'd0;
                    zp1 <= 8'd0; mn1 <= 8'd0; mx1 <= 8'd0; t1 <= {TAGW{1'b0}};
                    sat2 <= 1'b0; p2 <= 64'sd0; rs2 <= 6'd0;
                    zp2 <= 8'd0; mn2 <= 8'd0; mx2 <= 8'd0; t2 <= {TAGW{1'b0}};
                    out_q <= 8'd0; out_tag <= {TAGW{1'b0}};
                end else begin
                    if (in_valid) begin
                        x1 <= a << ls; m01 <= in_m0; rs1 <= rs;
                        zp1 <= in_yzp; mn1 <= in_min; mx1 <= in_max; t1 <= in_tag;
                    end
                    if (v1) begin
                        p2 <= ab + nudge; sat2 <= sat; rs2 <= rs1;
                        zp2 <= zp1; mn2 <= mn1; mx2 <= mx1; t2 <= t1;
                    end
                    if (v2) begin
                        out_q <= c2[7:0]; out_tag <= t2;
                    end
                end
            end
        end else begin : g_nrst
            always @(posedge qclk) begin
                if (in_valid) begin
                    x1 <= a << ls; m01 <= in_m0; rs1 <= rs;
                    zp1 <= in_yzp; mn1 <= in_min; mx1 <= in_max; t1 <= in_tag;
                end
                if (v1) begin
                    p2 <= ab + nudge; sat2 <= sat; rs2 <= rs1;
                    zp2 <= zp1; mn2 <= mn1; mx2 <= mx1; t2 <= t1;
                end
                if (v2) begin
                    out_q <= c2[7:0]; out_tag <= t2;
                end
            end
        end
    endgenerate

    // upper product bits and qd[63:32] are provably redundant (|quotient| < 2^31)
    /* verilator lint_off UNUSEDSIGNAL */
    wire unused_ok = &{1'b0, qd[63:32], mask33[32], c2[32:8]};
    /* verilator lint_on UNUSEDSIGNAL */
endmodule

`default_nettype wire
