// =============================================================================
// Module Name:   nrv_vmm_core
// Subsystem:     NeuralRV NPU v2.1 - confidence/energy-adaptive VMM
// Purpose:       Weight-stationary N x N INT8 vector-matrix-multiply array.
//                y[0..] += W_tile[N x N] * (x_chunk[N] - x_zp), streamed over
//                K in chunks of N. Weight tiles are written one row per cycle
//                (w_we/w_row/w_data); an activation chunk is presented with
//                x_valid/x_data. Accumulators are 32-bit, wrap-around.
//
//   ADAPTIVE=1 (proposed core):
//     * mode_w4 = 0 : W8A8, N output channels  (y[r] = row r, r < N)
//       mode_w4 = 1 : W4A8, 2N output channels (y[2r] = low nibble ch,
//                     y[2r+1] = high nibble ch), packing per CONTRACTS.md s.2
//       mode_w4 = 1, bp_hi = 1 : BIT-PLANE hi pass (CONTRACTS.md s.5): the
//                     weight bytes hold packed hi-plane nibbles and every
//                     product is scaled by 16 (acc += 16*hi*x).
//       mode_w4 = 1, bp_hi = 0 on a BP layer = lo-plane pass (acc += lo*x).
//       hi pass then lo pass WITHOUT acc_clear -> acc = 16*acc_hi + acc_lo,
//       bit-identical to the W8A8 accumulator of w = 16*hi + lo.
//     * row_en[N-1:0]: adaptive array width; disabled rows are fully gated
//     * zskip_en: zero-operand skipping with operand isolation (x == x_zp
//       or w == 0 -> lane multiplier inputs frozen, contributes 0)
//     * 32-bit activity counters (COUNTERS=1), updated only while cnt_en=1
//       (clock-gated under NRV_ASIC otherwise)
//   ADAPTIVE=0 (baseline for area comparison): plain W8A8 array, shared
//     activation register, one 9x8 multiplier per PE, no gating; mode_w4,
//     bp_hi, row_en and zskip_en are ignored (treated as 0 / 0 / all-ones / 0).
//   PIPE_RECOMB=1: one more pipeline stage (tree sums registered before the
//     bit-split recombination + 32-bit accumulate; baseline: tree sum
//     registered before the accumulate). Latency +1.
//   DP_RESET=0: datapath registers without reset (see nrv_vmm_row.v).
//     Requirement: every weight lane that can be activated must have been
//     written since reset (the AXI sequencer always does this).
//
// Interface rules:
//   * Do not assert w_we in the same cycle as x_valid (a weight written in
//     cycle t is first used by an x_valid in cycle t+1 or later). Writing the
//     next tile in the cycle right after x_valid is allowed.
//   * w_be: lanes with w_be=0 keep their old weight (operand isolation of the
//     weight input). Only legal when that lane's NEXT x_valid has x == x_zp
//     with zero-skip on (lane is skipped anyway); the AXI sequencer derives
//     w_be from the activation chunk it already fetched. Tie to all-ones
//     otherwise. Ignored by the ADAPTIVE=0 baseline.
//   * acc_clear has priority over an accumulation in flight in that cycle.
//   * Latency: x_valid in cycle t -> accumulators updated at end of cycle
//     t+1 (PIPE_RECOMB=0) or t+2 (PIPE_RECOMB=1).
//     busy = x_valid | v1 (| v2 when PIPE_RECOMB=1).
//   * y_out view: W8A8 -> y[r] = acc_e[r] for r < N, upper N words read 0.
//                 W4A8/BP -> y[2r] = acc_e[r], y[2r+1] = acc_o[r].
//   * lane_ops: number of lanes that compute for the current x_valid
//     (combinational, valid while x_valid = 1).
//
// Counters (32-bit, wrap): one "lane-op" = one activation of an 8-bit lane
//   multiplier (= 1 MAC in W8A8, 2 4-bit MACs in W4A8/BP). Per x_valid:
//     macs_issued  += lanes that computed
//     macs_gated_zero += lanes of enabled rows skipped by zero-skip
//     macs_gated_row  += N * (#disabled rows)
//   cycles_busy += 1 every cycle with busy; mode_switches += 1 whenever
//   mode_w4 differs from its value in the previous (counted) cycle.
//   While cnt_en = 0 the whole counter bank (incl. the previous-mode
//   register) is frozen; cnt_clear works regardless of cnt_en.
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module nrv_vmm_core #(
    parameter integer N        = 4,   // array dimension (4, 8 or 16)
    parameter integer ADAPTIVE = 1,   // 1 = proposed adaptive core, 0 = baseline
    parameter integer COUNTERS = 1,   // 1 = activity counters present
    parameter integer PIPE_RECOMB = 1,// 1 = pipeline register before recombine/accumulate
    parameter integer DP_RESET = 0    // 1 = reset on every datapath register (v2.0 style)
) (
    input  wire                 clk,
    input  wire                 rst_n,
    // configuration (quasi-static)
    input  wire                 mode_w4,
    input  wire                 bp_hi,       // BP hi-plane pass (x16), needs mode_w4
    input  wire                 zskip_en,
    input  wire [N-1:0]         row_en,
    input  wire [7:0]           x_zp,        // signed activation zero point
    // weight tile load (one row per cycle)
    input  wire                 w_we,
    input  wire [3:0]           w_row,
    input  wire [N*8-1:0]       w_data,      // byte j = W[row][k0 + j]
    input  wire [N-1:0]         w_be,        // per-lane write enable (ADAPTIVE=1 only)
    // activation stream
    input  wire                 x_valid,
    input  wire [N*8-1:0]       x_data,      // byte j = x[k0 + j]
    input  wire                 acc_clear,
    // results
    output wire [2*N*32-1:0]    y_out,
    output wire                 busy,
    output wire [9:0]           lane_ops,
    // activity counters
    input  wire                 cnt_clear,
    input  wire                 cnt_en,
    output reg  [31:0]          cnt_cycles,
    output reg  [31:0]          cnt_macs,
    output reg  [31:0]          cnt_gzero,
    output reg  [31:0]          cnt_grow,
    output reg  [31:0]          cnt_modesw
);
    localparam integer TW = 24;

    // -------------------------------------------------------------------------
    // Stage 0: x - x_zp (9-bit signed), zero detection
    // -------------------------------------------------------------------------
    wire [N*9-1:0] xs_flat;
    // xnz/mode1_w4/ren1/eff_zs/w_be are unused in the ADAPTIVE=0 baseline build only
    /* verilator lint_off UNUSEDSIGNAL */
    wire [N-1:0]   xnz;
    genvar j, r;
    generate
        for (j = 0; j < N; j = j + 1) begin : g_xs
            wire signed [8:0] xv = {x_data[8*j+7], x_data[8*j +: 8]};
            wire signed [8:0] zv = {x_zp[7], x_zp};
            assign xs_flat[9*j +: 9] = xv - zv;
            assign xnz[j] = (x_data[8*j +: 8] != x_zp);
        end
    endgenerate

    // Stage-1 / stage-2 control registers
    reg         v1, v2;
    reg         mode1_w4, mode2_w4, s16_1, s16_2;
    reg [N-1:0] ren1, ren2;
    wire        eff_mode = (ADAPTIVE != 0) ? mode_w4 : 1'b0;
    wire        eff_s16  = (ADAPTIVE != 0) ? (mode_w4 & bp_hi) : 1'b0;
    wire [N-1:0] eff_ren = (ADAPTIVE != 0) ? row_en : {N{1'b1}};
    wire        eff_zs   = (ADAPTIVE != 0) ? zskip_en : 1'b0;
    wire        unused_be = &{1'b0, w_be, bp_hi};
    /* verilator lint_on UNUSEDSIGNAL */

    wire cclk;   // control-bank clock
`ifdef NRV_ASIC
    nrv_icg u_icg_ctl (.clk(clk), .en(x_valid | v1 | v2), .test_en(1'b0), .gclk(cclk));
`else
    assign cclk = clk;
`endif
    always @(posedge cclk or negedge rst_n) begin
        if (!rst_n) begin
            v1 <= 1'b0; mode1_w4 <= 1'b0; ren1 <= {N{1'b0}}; s16_1 <= 1'b0;
            v2 <= 1'b0; mode2_w4 <= 1'b0; ren2 <= {N{1'b0}}; s16_2 <= 1'b0;
        end else begin
            v1 <= x_valid;
            if (x_valid) begin
                mode1_w4 <= eff_mode;
                ren1     <= eff_ren;
                s16_1    <= eff_s16;
            end
            if (PIPE_RECOMB != 0) begin
                v2 <= v1;
                if (v1) begin
                    mode2_w4 <= mode1_w4;
                    ren2     <= ren1;
                    s16_2    <= s16_1;
                end
            end
        end
    end
    assign busy = x_valid | v1 | ((PIPE_RECOMB != 0) & v2);

    wire [N*N-1:0] lane_go_all;
    wire [N*32-1:0] acc_e_flat, acc_o_flat;

    generate
        if (ADAPTIVE != 0) begin : g_adaptive
            for (r = 0; r < N; r = r + 1) begin : g_row
                wire signed [31:0] ae, ao;
                nrv_vmm_row #(.N(N), .PIPE(PIPE_RECOMB), .DP_RESET(DP_RESET)) u_row (
                    .clk(clk), .rst_n(rst_n),
                    .row_en(eff_ren[r]), .x_valid(x_valid), .xs_flat(xs_flat),
                    .xnz(xnz), .zskip_en(eff_zs),
                    .w_we(w_we && (w_row == r[3:0])), .w_be(w_be), .w_data(w_data),
                    .v1(v1), .ren1(ren1[r]), .mode1_w4(mode1_w4), .s16_1(s16_1),
                    .v2(v2), .ren2(ren2[r]), .mode2_w4(mode2_w4), .s16_2(s16_2),
                    .acc_clear(acc_clear),
                    .acc_e(ae), .acc_o(ao),
                    .lane_go(lane_go_all[N*r +: N])
                );
                assign acc_e_flat[32*r +: 32] = ae;
                assign acc_o_flat[32*r +: 32] = ao;
            end
        end else begin : g_baseline
            // shared (non-isolated) activation pipeline register
            reg [N*9-1:0] x1;
            if (DP_RESET != 0) begin : g_xr
                always @(posedge clk or negedge rst_n) begin
                    if (!rst_n)       x1 <= {N*9{1'b0}};
                    else if (x_valid) x1 <= xs_flat;
                end
            end else begin : g_xn
                always @(posedge clk) if (x_valid) x1 <= xs_flat;
            end
            for (r = 0; r < N; r = r + 1) begin : g_row
                reg [N*8-1:0]      wrow;
                reg signed [31:0]  acc;
                reg signed [TW-1:0] s;
                wire signed [TW-1:0] sa;    // sum entering the accumulator
                wire                 va;
                integer k;
                if (DP_RESET != 0) begin : g_wr
                    always @(posedge clk or negedge rst_n) begin
                        if (!rst_n)                          wrow <= {N*8{1'b0}};
                        else if (w_we && (w_row == r[3:0]))  wrow <= w_data;
                    end
                end else begin : g_wn
                    always @(posedge clk) if (w_we && (w_row == r[3:0])) wrow <= w_data;
                end
                always @* begin
                    s = {TW{1'b0}};
                    for (k = 0; k < N; k = k + 1)
                        s = s + ($signed(x1[9*k +: 9]) * $signed(wrow[8*k +: 8]));
                end
                if (PIPE_RECOMB != 0) begin : g_p
                    reg signed [TW-1:0] sq;
                    if (DP_RESET != 0) begin : g_r
                        always @(posedge clk or negedge rst_n) begin
                            if (!rst_n)  sq <= {TW{1'b0}};
                            else if (v1) sq <= s;
                        end
                    end else begin : g_n
                        always @(posedge clk) if (v1) sq <= s;
                    end
                    assign sa = sq; assign va = v2;
                end else begin : g_np
                    assign sa = s;  assign va = v1;
                end
                always @(posedge clk or negedge rst_n) begin
                    if (!rst_n)          acc <= 32'sd0;
                    else if (acc_clear)  acc <= 32'sd0;
                    else if (va)         acc <= acc + {{(32-TW){sa[TW-1]}}, sa};
                end
                assign acc_e_flat[32*r +: 32] = acc;
                assign acc_o_flat[32*r +: 32] = 32'd0;
                assign lane_go_all[N*r +: N] = {N{x_valid}};
            end
            /* verilator lint_off UNUSEDSIGNAL */
            wire unused_b = &{1'b0, mode1_w4, mode2_w4, s16_1, s16_2, ren1, ren2};
            /* verilator lint_on UNUSEDSIGNAL */
        end
    endgenerate

    // -------------------------------------------------------------------------
    // Output view
    // -------------------------------------------------------------------------
    //   W4A8/BP: c even (2m) -> acc_e[m], c odd (2m+1) -> acc_o[m]
    //   W8A8: c < N -> acc_e[c], c >= N -> 0
    generate
        for (r = 0; r < 2*N; r = r + 1) begin : g_view
            wire [31:0] v4 = (r % 2 == 0) ? acc_e_flat[32*(r/2) +: 32] : acc_o_flat[32*(r/2) +: 32];
            wire [31:0] v8;
            if (r < N) begin : g_lo
                assign v8 = acc_e_flat[32*r +: 32];
            end else begin : g_hi
                assign v8 = 32'd0;
            end
            assign y_out[32*r +: 32] = eff_mode ? v4 : v8;
        end
    endgenerate

    // -------------------------------------------------------------------------
    // Lane-op count of the current x_valid (popcount)
    // -------------------------------------------------------------------------
    reg [9:0] n_go;   // up to N*N = 256 for N = 16
    integer q;
    always @* begin
        n_go = 10'd0;
        for (q = 0; q < N*N; q = q + 1)
            n_go = n_go + {9'd0, lane_go_all[q]};
    end
    assign lane_ops = n_go;

    // -------------------------------------------------------------------------
    // Activity counters
    // -------------------------------------------------------------------------
    generate
        if (COUNTERS != 0) begin : g_cnt
            reg [9:0] n_rowoff;
            integer qq;
            always @* begin
                n_rowoff = 10'd0;
                for (qq = 0; qq < N; qq = qq + 1)
                    n_rowoff = n_rowoff + {9'd0, ~eff_ren[qq]};
            end
            wire [9:0] n_on_lanes = (N[9:0] - n_rowoff) * N[9:0];
            reg mode_prev;
            wire kclk;   // counter-bank clock
`ifdef NRV_ASIC
            wire kc_en = cnt_clear | (cnt_en & (x_valid | v1 | v2 | (eff_mode != mode_prev)));
            nrv_icg u_icg_cnt (.clk(clk), .en(kc_en), .test_en(1'b0), .gclk(kclk));
`else
            assign kclk = clk;
`endif
            always @(posedge kclk or negedge rst_n) begin
                if (!rst_n) begin
                    cnt_cycles <= 32'd0; cnt_macs <= 32'd0; cnt_gzero <= 32'd0;
                    cnt_grow   <= 32'd0; cnt_modesw <= 32'd0; mode_prev <= 1'b0;
                end else if (cnt_clear) begin
                    cnt_cycles <= 32'd0; cnt_macs <= 32'd0; cnt_gzero <= 32'd0;
                    cnt_grow   <= 32'd0; cnt_modesw <= 32'd0;
                    if (cnt_en) mode_prev <= eff_mode;
                end else if (cnt_en) begin
                    mode_prev <= eff_mode;
                    if (x_valid | v1 | ((PIPE_RECOMB != 0) & v2)) cnt_cycles <= cnt_cycles + 32'd1;
                    if (eff_mode != mode_prev) cnt_modesw <= cnt_modesw + 32'd1;
                    if (x_valid) begin
                        cnt_macs  <= cnt_macs  + {22'd0, n_go};
                        cnt_gzero <= cnt_gzero + {22'd0, n_on_lanes - n_go};
                        cnt_grow  <= cnt_grow  + {22'd0, n_rowoff * N[9:0]};
                    end
                end
            end
        end else begin : g_nocnt
            // counters compiled out: sink the now-unused inputs explicitly
            /* verilator lint_off UNUSEDSIGNAL */
            wire unused_cnt = &{1'b0, cnt_clear, cnt_en};
            /* verilator lint_on UNUSEDSIGNAL */
            // clocked hold-at-zero (an input-less always @* never executes in
            // event-driven simulators such as Icarus, leaving X). Written with an
            // explicit reset branch: yosys rejects an async-reset process without one
            // ("Multiple edge sensitive events"), which broke COUNTERS=0 synthesis in v2.0.
            always @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    cnt_cycles <= 32'd0; cnt_macs <= 32'd0; cnt_gzero <= 32'd0;
                    cnt_grow   <= 32'd0; cnt_modesw <= 32'd0;
                end else begin
                    cnt_cycles <= 32'd0; cnt_macs <= 32'd0; cnt_gzero <= 32'd0;
                    cnt_grow   <= 32'd0; cnt_modesw <= 32'd0;
                end
            end
        end
    endgenerate
endmodule

`default_nettype wire
