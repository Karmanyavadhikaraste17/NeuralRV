// =============================================================================
// Module Name:   nrv_requant_mc
// Project:       NeuralRV - Tiny Tapeout slice
// Purpose:       Area-reduced, BIT-EXACT multi-cycle version of nrv_requant
//                (same arithmetic, CONTRACTS.md s.1):
//                  a = acc + bias ; x = a << max(sh,0)
//                  s = SRDHM(x, M0) ; m = RDBPOT(s, max(-sh,0))
//                  q = clamp(y_zp + m, act_min, act_max)
//                The 32x32 signed product is formed with ONE 32x9 signed
//                multiplier in 4 Horner steps over the bytes of M0 (MSB first,
//                top byte signed, others unsigned):
//                  P = (((x*b3) <<8 + x*b2) <<8 + x*b1) <<8 + x*b0 = x * M0
//                SRDHM rounding: since sign(ab + nudge) == sign(ab), the nudge
//                and the truncate-toward-zero correction of the reference
//                ((ab + nudge + (neg ? 2^31-1 : 0)) >>> 31) fold into the single
//                constant (ab + 2^30) >>> 31 for both signs.
//                Latency 14 cycles, one value in flight (in_ready handshake).
//                v2.1: the 32x9 product is registered (pp_r) before the 64-bit
//                Horner add (shorter critical path, +1 cycle).
//                v2.1b: every 64-bit add (Horner step and nudge) is split into
//                a low 32-bit half (cycle h=0, carry registered) and a high
//                32-bit half (cycle h=1): the 64-bit ripple carry was the
//                slow-corner critical path (+5 cycles, same results). The M0
//                byte select is registered in h=0, so the h=1 cycle holds only
//                the 32x9 multiplier.
//                Used by tt_um_neuralrv_vmm where post-processing is far from
//                the throughput bottleneck (byte-serial I/O). ~1/4 of the
//                multiplier area of the fully pipelined nrv_requant.
// v2.1 (TT slice): datapath registers without reset (only consumed after the
//                capture in S_IDLE, as DP_RESET=0 in rtl/npu_v2), and under
//                `NRV_ASIC the unit runs on an ICG clock that is enabled only
//                while a value is accepted / in flight / being output.
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module nrv_requant_mc #(
    parameter integer TAGW = 8
) (
    input  wire              clk,
    input  wire              rst_n,
    input  wire              in_valid,
    output wire              in_ready,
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
    localparam [2:0] S_IDLE = 3'd0, S_MUL = 3'd1, S_NUDGE = 3'd2, S_RND = 3'd3, S_FIN = 3'd4,
                     S_ACC = 3'd5;
    reg [2:0] st;
    reg [1:0] step;                 // byte index, 3 -> 0
    assign in_ready = (st == S_IDLE);

    // capture stage (same as nrv_requant stage 1)
    wire [31:0] a    = in_acc + in_bias;
    wire        sneg = in_shift[5];
    wire [4:0]  ls   = sneg ? 5'd0 : in_shift[4:0];
    wire [5:0]  nsh  = 6'd0 - in_shift;
    wire [5:0]  rs   = sneg ? nsh : 6'd0;

    reg  [31:0]       x1, m01;
    reg  [5:0]        rs1;
    reg  [7:0]        zp1, mn1, mx1;
    reg  [TAGW-1:0]   t1;
    reg               sat1;
    reg  signed [63:0] p;
    reg  signed [40:0] pp_r;
    reg                first;
    reg  signed [31:0] shf2;
    reg                rnd2;
    reg                h;           // 0: low 32-bit half of a 64-bit add, 1: high half
    reg                cy;          // carry from the low half
    reg  [7:0]         t8;          // p[31:24] before the low half was overwritten

    // one 32 x 9 signed multiplier
    wire [7:0]         mb   = m01[8*step +: 8];
    wire signed [8:0]  mbs  = (step == 2'd3) ? {mb[7], mb} : {1'b0, mb};
    reg  signed [8:0]  mbs_r;       // byte of M0 for this step, registered in h=0
    wire signed [40:0] pp   = $signed(x1) * mbs_r;
    // (p <<< 8) + sext(pp_r), in two 32-bit halves
    wire [31:0] e_lo = pp_r[31:0];
    wire [31:0] e_hi = {{23{pp_r[40]}}, pp_r[40:32]};
    wire [32:0] lo_sum = {1'b0, p[23:0], 8'h00} + {1'b0, e_lo};
    wire [31:0] hi_sum = {p[55:32], t8} + e_hi + {31'd0, cy};
    // p + 2^30 (nudge), in two halves
    wire [32:0] nlo_sum = {1'b0, p[31:0]} + 33'h0_4000_0000;
    wire [31:0] nhi_sum = p[63:32] + {31'd0, cy};

    // clock: ICG under NRV_ASIC (no clock while idle)
    wire qclk;
`ifdef NRV_ASIC
    nrv_icg u_icg (.clk(clk), .en(in_valid | (st != S_IDLE) | out_valid),
                   .test_en(1'b0), .gclk(qclk));
`else
    assign qclk = clk;
`endif

    // control (reset)
    always @(posedge qclk or negedge rst_n) begin
        if (!rst_n) begin
            st <= S_IDLE; step <= 2'd0; h <= 1'b0;
        end else begin
            case (st)
                S_IDLE:  if (in_valid) begin step <= 2'd3; st <= S_MUL; h <= 1'b0; end
                S_MUL: begin
                    h <= ~h;
                    if (h) begin
                        if (step == 2'd0) st <= S_ACC;
                        step <= step - 2'd1;
                    end
                end
                S_ACC:   begin h <= ~h; if (h) st <= S_NUDGE; end
                S_NUDGE: begin h <= ~h; if (h) st <= S_RND; end
                S_RND:   st <= S_FIN;
                default: st <= S_IDLE;     // S_FIN: result registered below
            endcase
        end
    end

    // SRDHM / RDBPOT (S_RND) and zero point + clamp (S_FIN)
    wire signed [63:0] qd  = p >>> 31;
    wire signed [31:0] srd = sat1 ? 32'sh7FFF_FFFF : qd[31:0];
    wire [32:0] mask33 = (33'd1 << rs1) - 33'd1;
    wire [31:0] mask   = mask33[31:0];
    wire [31:0] rem    = srd & mask;
    wire [31:0] thr    = (mask >> 1) + {31'd0, srd[31]};
    wire signed [31:0] shf = srd >>> rs1;
    wire signed [32:0] m   = {shf2[31], shf2} + (rnd2 ? 33'sd1 : 33'sd0);
    wire signed [32:0] yz  = m + {{25{zp1[7]}}, zp1};
    wire signed [32:0] lo  = {{25{mn1[7]}}, mn1};
    wire signed [32:0] hi  = {{25{mx1[7]}}, mx1};
    wire signed [32:0] c1  = (yz < lo) ? lo : yz;
    wire signed [32:0] c2  = (c1 > hi) ? hi : c1;

    // datapath (no reset: every register is written before it is read)
    always @(posedge qclk) begin
        case (st)
            S_IDLE: if (in_valid) begin
                x1 <= a << ls; m01 <= in_m0; rs1 <= rs;
                zp1 <= in_yzp; mn1 <= in_min; mx1 <= in_max; t1 <= in_tag;
                first <= 1'b1;
            end
            S_MUL, S_ACC: begin     // add of the previous product (S_MUL also: next product)
                if (!h) begin       // low half
                    mbs_r <= mbs;   // M0 byte for the product formed in h=1
                    if (first) p[31:0] <= 32'd0;
                    else begin p[31:0] <= lo_sum[31:0]; cy <= lo_sum[32]; t8 <= p[31:24]; end
                end else begin      // high half, then the product of byte `step`
                    if (first) p[63:32] <= 32'd0;
                    else       p[63:32] <= hi_sum;
                    if (st == S_MUL) begin pp_r <= pp; first <= 1'b0; end
                end
            end
            S_NUDGE: begin          // nudge + truncation fix: p + 2^30
                if (!h) begin
                    sat1 <= (x1 == 32'h8000_0000) && (m01 == 32'h8000_0000);
                    p[31:0] <= nlo_sum[31:0]; cy <= nlo_sum[32];
                end else p[63:32] <= nhi_sum;
            end
            S_RND: begin                            // SRDHM result + RDBPOT
                shf2 <= shf; rnd2 <= (rem > thr);
            end
            default: ;
        endcase
    end

    always @(posedge qclk or negedge rst_n) begin
        if (!rst_n) out_valid <= 1'b0;
        else        out_valid <= (st == S_FIN);
    end
    // out_q / out_tag reset: they are visible through the OUT8 path only
    // under out_valid, but keep a defined value after reset for readback
    always @(posedge qclk or negedge rst_n) begin
        if (!rst_n) begin
            out_q <= 8'd0; out_tag <= {TAGW{1'b0}};
        end else if (st == S_FIN) begin
            out_q   <= c2[7:0];
            out_tag <= t1;
        end
    end

    /* verilator lint_off UNUSEDSIGNAL */
    wire unused_ok = &{1'b0, qd[63:32], mask33[32], c2[32:8]};
    /* verilator lint_on UNUSEDSIGNAL */
endmodule

`default_nettype wire
