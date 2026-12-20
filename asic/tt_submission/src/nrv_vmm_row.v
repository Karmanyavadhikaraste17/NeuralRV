// =============================================================================
// Module Name:   nrv_vmm_row
// Subsystem:     NeuralRV NPU v2.1 - confidence/energy-adaptive VMM
// Purpose:       One row of the weight-stationary N x N VMM array.
//                * N stationary 8-bit weight registers (one INT8 weight, or one
//                  packed INT4 / bit-plane nibble pair {w[2r+1], w[2r]}).
//                * Per-lane OPERAND-ISOLATION registers: the activation operand
//                  that feeds each lane multiplier is only re-loaded when the
//                  lane does useful work (row enabled AND, if zero-skip is on,
//                  x != x_zp AND w != 0). The weight operand is frozen too when
//                  the loader de-asserts w_be for lanes whose upcoming
//                  activation is zero (the AXI sequencer does this).
//                * "Bit-split" lane multiplier: two 9b x 4b sub-multipliers.
//                    W8A8 : w = sw[7:4]*16 + uw[3:0]  -> prod = (P_hi<<4) + P_lo
//                    W4A8 : two independent signed nibbles -> P_lo, P_hi
//                    BP-hi: W4A8 datapath, both channel sums scaled by 16
//                           (hi bit-plane of CONTRACTS s.5: acc += 16*hi*x)
//                    BP-lo: identical to W4A8 (lo bit-plane, acc += lo*x)
//                  The row sum is linear, so the SAME two adder trees serve all
//                  modes. A BP-hi pass followed by a BP-lo pass WITHOUT clearing
//                  leaves 16*acc_hi + acc_lo == the exact W8A8 accumulator in
//                  each channel (partial-sum reuse, no recomputation).
//                * Two 32-bit wrap-around accumulators (acc_e = channel 2r or
//                  the W8A8 result, acc_o = channel 2r+1 in W4A8 / BP).
//                * Row-level gating: a disabled row loads no register. Under
//                  `NRV_ASIC an ICG gates the whole row bank clock; in the FPGA
//                  flow the same conditions are clock enables.
// Parameters:    PIPE  = 1 registers the two tree sums before the bit-split
//                        recombination / 32-bit accumulate (post-layout critical
//                        path of v2.0); adds one cycle of latency.
//                DP_RESET = 0: datapath registers whose value is only consumed
//                        when a reset-initialised valid/active bit says so
//                        (operand-isolation activations, weights, pipeline sums)
//                        have NO reset -> smaller flops (sky130 dfxtp vs dfrtp),
//                        less reset-tree load. 1 = v2.0 behaviour (all reset).
// Clock/Reset:   clk (free running), rst_n async active-low
// Timing:        stage 0 (x_valid cycle): operand-isolation regs load
//                stage 1 (v1 cycle)      : multiply, trees (+ accumulate if PIPE=0)
//                stage 2 (v2 cycle)      : recombine + accumulate (PIPE=1)
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module nrv_vmm_row #(
    parameter integer N        = 4,
    parameter integer PIPE     = 1,
    parameter integer DP_RESET = 0
) (
    input  wire                 clk,
    input  wire                 rst_n,
    // stage-0 inputs
    input  wire                 row_en,     // this row enabled (adaptive width)
    input  wire                 x_valid,
    input  wire [N*9-1:0]       xs_flat,    // N x signed 9-bit (x - x_zp)
    input  wire [N-1:0]         xnz,        // x != x_zp per lane
    input  wire                 zskip_en,
    input  wire                 w_we,       // write this row's weight registers
    input  wire [N-1:0]         w_be,       // per-lane weight write enable
    input  wire [N*8-1:0]       w_data,
    // stage-1 control (registered at stage 0 by the core)
    input  wire                 v1,
    input  wire                 ren1,
    input  wire                 mode1_w4,
    input  wire                 s16_1,      // BP-hi pass: scale both channels by 16
    // stage-2 control (PIPE=1 only; registered at stage 1 by the core)
    input  wire                 v2,
    input  wire                 ren2,
    input  wire                 mode2_w4,
    input  wire                 s16_2,
    input  wire                 acc_clear,
    // results
    output reg  signed [31:0]   acc_e,
    output reg  signed [31:0]   acc_o,
    output wire [N-1:0]         lane_go     // stage-0 lane activity (for counters)
);
    // tight tree widths: 9b x 5b -> 14b, 9b x 4b -> 13b products, N of them
    localparam integer LG = (N <= 1) ? 1 : $clog2(N);
    localparam integer WL = 14 + LG;
    localparam integer WH = 13 + LG;

    // -------------------------------------------------------------------------
    // Row-bank clock: ICG under NRV_ASIC, plain clock (+ enables) otherwise
    // -------------------------------------------------------------------------
    wire rclk;
`ifdef NRV_ASIC
    wire bank_en = w_we | (x_valid & row_en) | (v1 & ren1) | ((PIPE != 0) & v2 & ren2) | acc_clear;
    nrv_icg u_icg (.clk(clk), .en(bank_en), .test_en(1'b0), .gclk(rclk));
`else
    assign rclk = clk;
`endif

    wire [N*14-1:0]   pl_flat;
    wire [N*13-1:0]   ph_flat;

    genvar j;
    generate
        for (j = 0; j < N; j = j + 1) begin : g_lane
            reg  [7:0]        wr;     // stationary weight
            reg  signed [8:0] ar;     // operand-isolation (activation) register
            reg               ac;     // lane performed a MAC this pass
            wire wnz = |wr;
            assign lane_go[j] = x_valid & row_en & (~zskip_en | (xnz[j] & wnz));

            if (DP_RESET != 0) begin : g_rst
                always @(posedge rclk or negedge rst_n) begin
                    if (!rst_n)                 wr <= 8'd0;
                    else if (w_we & w_be[j])    wr <= w_data[8*j +: 8];
                end
                always @(posedge rclk or negedge rst_n) begin
                    if (!rst_n)                              ar <= 9'sd0;
                    else if (x_valid & row_en & lane_go[j])  ar <= $signed(xs_flat[9*j +: 9]);
                end
            end else begin : g_nrst
                // no reset: wr is defined once written (the loader writes a lane
                // before any x_valid that can activate it); ar is only consumed
                // when 'ac' (reset) says it was loaded together with it.
                always @(posedge rclk) begin
                    if (w_we & w_be[j]) wr <= w_data[8*j +: 8];
                end
                always @(posedge rclk) begin
                    if (x_valid & row_en & lane_go[j]) ar <= $signed(xs_flat[9*j +: 9]);
                end
            end

            always @(posedge rclk or negedge rst_n) begin
                if (!rst_n)                ac <= 1'b0;
                else if (x_valid & row_en) ac <= lane_go[j];
            end

            // bit-split multiplier: low nibble is unsigned in W8A8, signed in W4A8/BP
            wire signed [4:0]  wlo = {mode1_w4 & wr[3], wr[3:0]};
            wire signed [3:0]  whi = wr[7:4];
            wire signed [13:0] plo = ar * wlo;
            wire signed [12:0] phi = ar * whi;
            // gated lanes contribute 0 (AND after the frozen multiplier)
            assign pl_flat[14*j +: 14] = ac ? plo : 14'sd0;
            assign ph_flat[13*j +: 13] = ac ? phi : 13'sd0;
        end
    endgenerate

    // -------------------------------------------------------------------------
    // Shared adder trees (stage 1)
    // -------------------------------------------------------------------------
    reg signed [WL-1:0] slo;
    reg signed [WH-1:0] shi;
    integer k;
    always @* begin
        slo = {WL{1'b0}};
        shi = {WH{1'b0}};
        for (k = 0; k < N; k = k + 1) begin
            slo = slo + {{(WL-14){pl_flat[14*k+13]}}, pl_flat[14*k +: 14]};
            shi = shi + {{(WH-13){ph_flat[13*k+12]}}, ph_flat[13*k +: 13]};
        end
    end

    // -------------------------------------------------------------------------
    // Optional pipeline register in front of recombination + accumulate
    // -------------------------------------------------------------------------
    wire signed [WL-1:0] rlo;
    wire signed [WH-1:0] rhi;
    wire                 a_v, a_ren, a_w4, a_s16;
    generate
        if (PIPE != 0) begin : g_pipe
            reg signed [WL-1:0] plo_q;
            reg signed [WH-1:0] phi_q;
            if (DP_RESET != 0) begin : g_rst
                always @(posedge rclk or negedge rst_n) begin
                    if (!rst_n) begin
                        plo_q <= {WL{1'b0}}; phi_q <= {WH{1'b0}};
                    end else if (v1 & ren1) begin
                        plo_q <= slo; phi_q <= shi;
                    end
                end
            end else begin : g_nrst
                // consumed only when v2 & ren2 (reset control bits)
                always @(posedge rclk) begin
                    if (v1 & ren1) begin
                        plo_q <= slo; phi_q <= shi;
                    end
                end
            end
            assign rlo = plo_q;  assign rhi = phi_q;
            assign a_v = v2;     assign a_ren = ren2;
            assign a_w4 = mode2_w4; assign a_s16 = s16_2;
            /* verilator lint_off UNUSEDSIGNAL */
            wire unused_p = &{1'b0, s16_1};
            /* verilator lint_on UNUSEDSIGNAL */
        end else begin : g_nopipe
            assign rlo = slo;    assign rhi = shi;
            assign a_v = v1;     assign a_ren = ren1;
            assign a_w4 = mode1_w4; assign a_s16 = s16_1;
            /* verilator lint_off UNUSEDSIGNAL */
            wire unused_p = &{1'b0, v2, ren2, mode2_w4, s16_2};
            /* verilator lint_on UNUSEDSIGNAL */
        end
    endgenerate

    // -------------------------------------------------------------------------
    // Recombination + accumulate
    //   W8A8 : acc_e += (shi << 4) + slo
    //   W4A8 / BP-lo : acc_e += slo,      acc_o += shi
    //   BP-hi        : acc_e += slo << 4, acc_o += shi << 4
    // -------------------------------------------------------------------------
    wire signed [31:0] lo32 = {{(32-WL){rlo[WL-1]}}, rlo};
    wire signed [31:0] hi32 = {{(32-WH){rhi[WH-1]}}, rhi};
    wire signed [31:0] s8   = (hi32 <<< 4) + lo32;              // W8A8 row result
    wire signed [31:0] se32 = a_w4 ? (a_s16 ? (lo32 <<< 4) : lo32) : s8;
    wire signed [31:0] so32 = a_s16 ? (hi32 <<< 4) : hi32;

    always @(posedge rclk or negedge rst_n) begin
        if (!rst_n) begin
            acc_e <= 32'sd0;
            acc_o <= 32'sd0;
        end else if (acc_clear) begin
            acc_e <= 32'sd0;
            acc_o <= 32'sd0;
        end else if (a_v & a_ren) begin
            acc_e <= acc_e + se32;
            if (a_w4)
                acc_o <= acc_o + so32;
        end
    end
endmodule

`default_nettype wire
