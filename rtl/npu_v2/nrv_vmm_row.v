// =============================================================================
// Module Name:   nrv_vmm_row
// Subsystem:     NeuralRV NPU v2 - confidence/energy-adaptive VMM
// Purpose:       One row of the weight-stationary N x N VMM array.
//                * N stationary 8-bit weight registers (one INT8 weight, or one
//                  packed INT4 pair {w[2r+1], w[2r]} in W4A8 mode).
//                * Per-lane OPERAND-ISOLATION registers: the activation operand
//                  that feeds each lane multiplier is only re-loaded when the
//                  lane does useful work (row enabled AND, if zero-skip is on,
//                  x != x_zp AND w != 0). The weight operand is frozen too when
//                  the loader de-asserts w_be for lanes whose upcoming
//                  activation is zero (the AXI sequencer does this), so a
//                  skipped lane keeps BOTH multiplier inputs frozen -> no
//                  switching in the multiplier even when weights stream per
//                  tile (batch-1 GEMV).
//                * "Bit-split" lane multiplier: two 9b x 4b sub-multipliers.
//                    W8A8: w = sw[7:4]*16 + uw[3:0]  -> prod = (P_hi<<4) + P_lo
//                    W4A8: two independent signed nibbles -> P_lo, P_hi
//                  Because the row sum is linear, the W8A8 row result is
//                  (sum P_hi << 4) + sum P_lo, so the SAME two adder trees serve
//                  both modes; W4A8 yields two output channels per row.
//                * Two 32-bit wrap-around accumulators (acc_e = channel 2r or the
//                  W8A8 result, acc_o = channel 2r+1 in W4A8 only).
//                * Row-level gating: when the row is disabled (adaptive width)
//                  none of its registers are enabled. Under `NRV_ASIC an ICG cell
//                  gates the whole row bank clock; in the FPGA flow the same
//                  enables are used as clock-enables on the free-running clock.
// Clock/Reset:   clk (free running), rst_n async active-low
// Timing:        stage 0 (x_valid cycle): operand-isolation regs load
//                stage 1 (v1 cycle)      : multiply, trees, accumulate
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module nrv_vmm_row #(
    parameter integer N  = 4,
    parameter integer TW = 24     // adder-tree width (enough for N <= 16)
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
    // stage-1 control
    input  wire                 v1,
    input  wire                 ren1,       // row enable registered at stage 0
    input  wire                 mode1_w4,   // mode registered at stage 0
    input  wire                 acc_clear,
    // results
    output reg  signed [31:0]   acc_e,
    output reg  signed [31:0]   acc_o,
    output wire [N-1:0]         lane_go     // stage-0 lane activity (for counters)
);

    // -------------------------------------------------------------------------
    // Row-bank clock: ICG under NRV_ASIC, plain clock (+ enables) otherwise
    // -------------------------------------------------------------------------
    wire rclk;
`ifdef NRV_ASIC
    wire bank_en = w_we | (x_valid & row_en) | (v1 & ren1) | acc_clear;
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

            always @(posedge rclk or negedge rst_n) begin
                if (!rst_n) begin
                    wr <= 8'd0;
                end else if (w_we & w_be[j]) begin
                    wr <= w_data[8*j +: 8];
                end
            end

            always @(posedge rclk or negedge rst_n) begin
                if (!rst_n) begin
                    ar <= 9'sd0;
                    ac <= 1'b0;
                end else if (x_valid & row_en) begin
                    ac <= lane_go[j];
                    if (lane_go[j])
                        ar <= $signed(xs_flat[9*j +: 9]);
                end
            end

            // bit-split multiplier: low nibble is unsigned in W8A8, signed in W4A8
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
    // Shared adder trees
    // -------------------------------------------------------------------------
    reg signed [TW-1:0] slo, shi;
    integer k;
    always @* begin
        slo = {TW{1'b0}};
        shi = {TW{1'b0}};
        for (k = 0; k < N; k = k + 1) begin
            slo = slo + {{(TW-14){pl_flat[14*k+13]}}, pl_flat[14*k +: 14]};
            shi = shi + {{(TW-13){ph_flat[13*k+12]}}, ph_flat[13*k +: 13]};
        end
    end

    wire signed [TW-1:0] s8   = (shi <<< 4) + slo;          // W8A8 row result
    wire signed [TW-1:0] se   = mode1_w4 ? slo : s8;
    wire signed [31:0]   se32 = {{(32-TW){se[TW-1]}}, se};
    wire signed [31:0]   so32 = {{(32-TW){shi[TW-1]}}, shi};

    always @(posedge rclk or negedge rst_n) begin
        if (!rst_n) begin
            acc_e <= 32'sd0;
            acc_o <= 32'sd0;
        end else if (acc_clear) begin
            acc_e <= 32'sd0;
            acc_o <= 32'sd0;
        end else if (v1 & ren1) begin
            acc_e <= acc_e + se32;
            if (mode1_w4)
                acc_o <= acc_o + so32;
        end
    end
endmodule

`default_nettype wire
