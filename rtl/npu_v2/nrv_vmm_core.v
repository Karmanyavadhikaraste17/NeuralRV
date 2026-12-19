// =============================================================================
// Module Name:   nrv_vmm_core
// Subsystem:     NeuralRV NPU v2 - confidence/energy-adaptive VMM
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
//     * row_en[N-1:0]: adaptive array width; disabled rows are fully gated
//     * zskip_en: zero-operand skipping with operand isolation (x == x_zp
//       or w == 0 -> lane multiplier inputs frozen, contributes 0)
//     * 32-bit activity counters (COUNTERS=1)
//   ADAPTIVE=0 (baseline for area comparison): plain W8A8 array, shared
//     activation register, one 9x8 multiplier per PE, no gating; mode_w4,
//     row_en and zskip_en are ignored (treated as 0 / all-ones / 0).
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
//   * Latency: x_valid in cycle t -> accumulators updated at end of cycle t+1.
//     busy = x_valid | (stage-1 valid).
//   * y_out view: W8A8 -> y[r] = acc_e[r] for r < N, upper N words read 0.
//                 W4A8 -> y[2r] = acc_e[r], y[2r+1] = acc_o[r].
//
// Counters (32-bit, wrap): one "lane-op" = one activation of an 8-bit lane
//   multiplier (= 1 MAC in W8A8, 2 MACs in W4A8). Per x_valid:
//     macs_issued  += lanes that computed
//     macs_gated_zero += lanes of enabled rows skipped by zero-skip
//     macs_gated_row  += N * (#disabled rows)
//   cycles_busy += 1 every cycle with busy; mode_switches += 1 whenever
//   mode_w4 differs from its value in the previous cycle.
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module nrv_vmm_core #(
    parameter integer N        = 4,   // array dimension (4, 8 or 16)
    parameter integer ADAPTIVE = 1,   // 1 = proposed adaptive core, 0 = baseline
    parameter integer COUNTERS = 1    // 1 = activity counters present
) (
    input  wire                 clk,
    input  wire                 rst_n,
    // configuration (quasi-static)
    input  wire                 mode_w4,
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
    // activity counters
    input  wire                 cnt_clear,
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

    // Stage-1 control registers
    reg         v1;
    reg         mode1_w4;
    reg [N-1:0] ren1;
    wire        eff_mode = (ADAPTIVE != 0) ? mode_w4 : 1'b0;
    wire [N-1:0] eff_ren = (ADAPTIVE != 0) ? row_en : {N{1'b1}};
    wire        eff_zs   = (ADAPTIVE != 0) ? zskip_en : 1'b0;
    wire        unused_be = &{1'b0, w_be};
    /* verilator lint_on UNUSEDSIGNAL */

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            v1       <= 1'b0;
            mode1_w4 <= 1'b0;
            ren1     <= {N{1'b0}};
        end else begin
            v1 <= x_valid;
            if (x_valid) begin
                mode1_w4 <= eff_mode;
                ren1     <= eff_ren;
            end
        end
    end
    assign busy = x_valid | v1;

    wire [N*N-1:0] lane_go_all;
    wire [N*32-1:0] acc_e_flat, acc_o_flat;

    generate
        if (ADAPTIVE != 0) begin : g_adaptive
            for (r = 0; r < N; r = r + 1) begin : g_row
                wire signed [31:0] ae, ao;
                nrv_vmm_row #(.N(N), .TW(TW)) u_row (
                    .clk(clk), .rst_n(rst_n),
                    .row_en(eff_ren[r]), .x_valid(x_valid), .xs_flat(xs_flat),
                    .xnz(xnz), .zskip_en(eff_zs),
                    .w_we(w_we && (w_row == r[3:0])), .w_be(w_be), .w_data(w_data),
                    .v1(v1), .ren1(ren1[r]), .mode1_w4(mode1_w4),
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
            always @(posedge clk or negedge rst_n) begin
                if (!rst_n)       x1 <= {N*9{1'b0}};
                else if (x_valid) x1 <= xs_flat;
            end
            for (r = 0; r < N; r = r + 1) begin : g_row
                reg [N*8-1:0]      wrow;
                reg signed [31:0]  acc;
                reg signed [TW-1:0] s;
                integer k;
                always @(posedge clk or negedge rst_n) begin
                    if (!rst_n)                          wrow <= {N*8{1'b0}};
                    else if (w_we && (w_row == r[3:0]))  wrow <= w_data;
                end
                always @* begin
                    s = {TW{1'b0}};
                    for (k = 0; k < N; k = k + 1)
                        s = s + ($signed(x1[9*k +: 9]) * $signed(wrow[8*k +: 8]));
                end
                always @(posedge clk or negedge rst_n) begin
                    if (!rst_n)          acc <= 32'sd0;
                    else if (acc_clear)  acc <= 32'sd0;
                    else if (v1)         acc <= acc + {{(32-TW){s[TW-1]}}, s};
                end
                assign acc_e_flat[32*r +: 32] = acc;
                assign acc_o_flat[32*r +: 32] = 32'd0;
                assign lane_go_all[N*r +: N] = {N{x_valid}};
            end
        end
    endgenerate

    // -------------------------------------------------------------------------
    // Output view
    // -------------------------------------------------------------------------
    //   W4A8: c even (2m) -> acc_e[m], c odd (2m+1) -> acc_o[m]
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
    // Activity counters
    // -------------------------------------------------------------------------
    generate
        if (COUNTERS != 0) begin : g_cnt
            reg [9:0] n_go, n_rowoff;   // up to N*N = 256 for N = 16
            integer q;
            always @* begin
                n_go = 10'd0;
                for (q = 0; q < N*N; q = q + 1)
                    n_go = n_go + {9'd0, lane_go_all[q]};
                n_rowoff = 10'd0;
                for (q = 0; q < N; q = q + 1)
                    n_rowoff = n_rowoff + {9'd0, ~eff_ren[q]};
            end
            wire [9:0] n_on_lanes = (N[9:0] - n_rowoff) * N[9:0];
            reg mode_prev;
            always @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    cnt_cycles <= 32'd0; cnt_macs <= 32'd0; cnt_gzero <= 32'd0;
                    cnt_grow   <= 32'd0; cnt_modesw <= 32'd0; mode_prev <= 1'b0;
                end else begin
                    mode_prev <= eff_mode;
                    if (cnt_clear) begin
                        cnt_cycles <= 32'd0; cnt_macs <= 32'd0; cnt_gzero <= 32'd0;
                        cnt_grow   <= 32'd0; cnt_modesw <= 32'd0;
                    end else begin
                        if (busy) cnt_cycles <= cnt_cycles + 32'd1;
                        if (eff_mode != mode_prev) cnt_modesw <= cnt_modesw + 32'd1;
                        if (x_valid) begin
                            cnt_macs  <= cnt_macs  + {22'd0, n_go};
                            cnt_gzero <= cnt_gzero + {22'd0, n_on_lanes - n_go};
                            cnt_grow  <= cnt_grow  + {22'd0, n_rowoff * N[9:0]};
                        end
                    end
                end
            end
        end else begin : g_nocnt
            // counters compiled out: sink the now-unused inputs explicitly
            /* verilator lint_off UNUSEDSIGNAL */
            wire unused_cnt = &{1'b0, cnt_clear, lane_go_all};
            /* verilator lint_on UNUSEDSIGNAL */
            // clocked hold-at-zero (an input-less always @* never executes in
            // event-driven simulators such as Icarus, leaving X)
            always @(posedge clk or negedge rst_n) begin
                cnt_cycles <= 32'd0; cnt_macs <= 32'd0; cnt_gzero <= 32'd0;
                cnt_grow   <= 32'd0; cnt_modesw <= 32'd0;
            end
        end
    endgenerate
endmodule

`default_nettype wire
