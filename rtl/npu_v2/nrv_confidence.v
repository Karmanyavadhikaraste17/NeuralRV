// =============================================================================
// Module Name:   nrv_confidence
// Subsystem:     NeuralRV NPU v2
// Purpose:       Streaming top-1 / top-2 confidence-margin unit + energy-budget
//                escalation policy (CONTRACTS.md s.3).
//                Values (signed INT32 logits, or sign-extended INT8 outputs)
//                stream in one per cycle; in_last closes the vector and a
//                decision is produced on the same clock edge (dec_valid pulse
//                in the following cycle).
//                  top1  = max value, top1_idx = index of FIRST occurrence
//                  top2  = second largest (equal values allowed -> margin 0)
//                  margin= top1 - top2 as UNSIGNED 32-bit (exact, never
//                          overflows since top1 >= top2); a 1-element vector
//                          uses top2 = INT32_MIN.
//                  exit      = (margin >= threshold)
//                  escalate  = !exit && esc_en && (budget >= min_level)
//                  on escalate: budget <= sat0(budget - esc_cost)
// Policy registers (cfg_we/cfg_addr): 0 THRESHOLD, 1 BUDGET, 2 MIN_LEVEL,
//                3 ESC_COST. A software write to BUDGET in the same cycle as a
//                decision takes priority over the automatic decrement.
// Clocking:      under `NRV_ASIC the unit runs on an ICG clock enabled only by
//                in_valid | cfg_we | dec_valid (no clock while idle).
// DEC_PIPE=1:    the final top-1/top-2 pair is registered and the margin,
//                threshold compare, escalation and budget update happen one
//                cycle later (dec_valid +1 cycle, same values). Used by the
//                Tiny Tapeout slice to cut the in_data -> budget path; the SoC
//                build keeps DEC_PIPE=0.
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module nrv_confidence #(
    parameter integer DEC_PIPE = 0
) (
    input  wire         clk,
    input  wire         rst_n,
    // policy register write port
    input  wire         cfg_we,
    input  wire [1:0]   cfg_addr,
    input  wire [31:0]  cfg_wdata,
    output reg  [31:0]  threshold,
    output reg  [31:0]  budget,
    output reg  [31:0]  min_level,
    output reg  [31:0]  esc_cost,
    // value stream
    input  wire         in_valid,
    input  wire [31:0]  in_data,
    input  wire         in_last,
    input  wire         esc_en,      // escalation permitted for this vector
    // decision
    output reg          dec_valid,
    output reg          exit_flag,
    output reg          escalate,
    output reg  [31:0]  margin,
    output reg  [15:0]  top1_idx,
    output reg  [31:0]  top1_val,
    output reg  [31:0]  top2_val
);
    // running state
    reg               first;      // next value is element 0 of a vector
    reg signed [31:0] t1, t2;
    reg [15:0]        i1, cnt;

    wire signed [31:0] d = in_data;
    reg  signed [31:0] n1, n2;
    reg  [15:0]        ni1;
    always @* begin
        if (first) begin
            n1 = d; n2 = 32'sh8000_0000; ni1 = 16'd0;
        end else if (d > t1) begin
            n1 = d; n2 = t1; ni1 = cnt;
        end else if (d > t2) begin
            n1 = t1; n2 = d; ni1 = i1;
        end else begin
            n1 = t1; n2 = t2; ni1 = i1;
        end
    end
    // DEC_PIPE: registered final pair (fn1, fn2, fni1, fesc), decision one cycle later
    reg  signed [31:0] fn1, fn2;
    reg  [15:0]        fni1;
    reg                fesc, fpend;
    wire               pipe     = (DEC_PIPE != 0);
    wire               dec_fire = pipe ? fpend : (in_valid & in_last);
    wire signed [31:0] dn1  = pipe ? fn1  : n1;
    wire signed [31:0] dn2  = pipe ? fn2  : n2;
    wire [15:0]        dni1 = pipe ? fni1 : ni1;
    wire               desc = pipe ? fesc : esc_en;
    wire [32:0] diff   = {dn1[31], dn1} - {dn2[31], dn2};   // >= 0, fits in 32 bits
    wire [31:0] mrg    = diff[31:0];
    wire        ex     = (mrg >= threshold);
    wire        esc    = ~ex & desc & (budget >= min_level);
    wire [31:0] bud_dec = (budget >= esc_cost) ? (budget - esc_cost) : 32'd0;

    wire fclk;
`ifdef NRV_ASIC
    nrv_icg u_icg (.clk(clk), .en(in_valid | cfg_we | dec_valid | fpend), .test_en(1'b0), .gclk(fclk));
`else
    assign fclk = clk;
`endif

    always @(posedge fclk or negedge rst_n) begin
        if (!rst_n) begin
            first <= 1'b1; t1 <= 32'sd0; t2 <= 32'sd0; i1 <= 16'd0; cnt <= 16'd0;
            fn1 <= 32'sd0; fn2 <= 32'sd0; fni1 <= 16'd0; fesc <= 1'b0; fpend <= 1'b0;
            dec_valid <= 1'b0; exit_flag <= 1'b0; escalate <= 1'b0;
            margin <= 32'd0; top1_idx <= 16'd0; top1_val <= 32'd0; top2_val <= 32'd0;
            threshold <= 32'd0; budget <= 32'd0; min_level <= 32'd0; esc_cost <= 32'd0;
        end else begin
            dec_valid <= 1'b0;
            fpend     <= pipe & in_valid & in_last;
            if (in_valid) begin
                t1 <= n1; t2 <= n2; i1 <= ni1;
                if (in_last) begin
                    first     <= 1'b1;
                    cnt       <= 16'd0;
                    if (pipe) begin
                        fn1 <= n1; fn2 <= n2; fni1 <= ni1; fesc <= esc_en;
                    end
                end else begin
                    first <= 1'b0;
                    cnt   <= (first ? 16'd0 : cnt) + 16'd1;
                end
            end
            if (dec_fire) begin
                dec_valid <= 1'b1;
                exit_flag <= ex;
                escalate  <= esc;
                margin    <= mrg;
                top1_idx  <= dni1;
                top1_val  <= dn1;
                top2_val  <= dn2;
                if (esc) budget <= bud_dec;
            end
            if (cfg_we) begin
                case (cfg_addr)
                    2'd0: threshold <= cfg_wdata;
                    2'd1: budget    <= cfg_wdata;
                    2'd2: min_level <= cfg_wdata;
                    default: esc_cost <= cfg_wdata;
                endcase
            end
        end
    end

    /* verilator lint_off UNUSEDSIGNAL */
    wire unused_ok = &{1'b0, diff[32]};
    /* verilator lint_on UNUSEDSIGNAL */
endmodule

`default_nettype wire
