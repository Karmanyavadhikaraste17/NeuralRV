// =============================================================================
// Module Name:   nrv_vmm_cfu
// Subsystem:     NeuralRV NPU v2
// Purpose:       CFU-Playground compatible Custom Function Unit for tight
//                coupling with VexRiscv (CfuPlugin, R-type custom-0 opcode,
//                function_id = {funct7[6:0], funct3[2:0]}).
//                Provides SIMD INT8 / INT4 dot products with zero-operand
//                isolation, a local weight buffer (weight-stationary reuse
//                across activations, auto-incrementing pointer), bit-exact
//                requantization, the confidence/energy-budget unit and
//                activity counters. Opcode table: rtl/npu_v2/README.md.
//                v2.1 bit-plane support (CONTRACTS.md s.5): MAC4_W4 / MAC4_BUF
//                with the S16 flag scale both nibble-channel products by 16
//                (hi plane); a later plain W4 MAC without clear adds the lo
//                plane on top of the kept partial sums (acc = 16*hi + lo, the
//                exact INT8 dot product). CSR 13/14/15: energy level, SKIP
//                pre-check and EXIT/ESCALATE/ACCEPT policy decision.
// Handshake:     cmd_ready = !busy (one command in flight). A command is
//                accepted on cmd_valid & cmd_ready; its response is held on
//                rsp_valid until rsp_ready. Most ops respond 1 cycle after
//                acceptance; REQUANT after 4, CONF-push-last after 2.
//                All architectural side effects (accumulators, CSRs, WBUF
//                writes, counters) take effect when the response is consumed.
// Clock/Reset:   clk, reset (synchronous-deassert, ACTIVE-HIGH, as in
//                CFU-Playground).
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module nrv_vmm_cfu #(
    parameter integer WBUF_DEPTH = 256,                   // 32-bit words (1 KB)
    parameter integer WBUF_AW    = 8
) (
    input  wire        clk,
    input  wire        reset,
    input  wire        cmd_valid,
    output wire        cmd_ready,
    input  wire [9:0]  cmd_payload_function_id,
    input  wire [31:0] cmd_payload_inputs_0,
    input  wire [31:0] cmd_payload_inputs_1,
    output wire        rsp_valid,
    input  wire        rsp_ready,
    output reg  [31:0] rsp_payload_outputs_0
);
    wire rst_n = ~reset;

    localparam [2:0] F_MAC4 = 3'd0, F_MAC4W4 = 3'd1, F_MACBUF = 3'd2, F_WBUF = 3'd3,
                     F_CSR = 3'd4, F_RQ = 3'd5, F_CONF = 3'd6, F_ID = 3'd7;
    localparam [31:0] CFU_ID = 32'h4E52_4346;             // "NRCF"

    // ---------------------------------------------------------------- state
    reg [31:0] acc0, acc1;
    reg [7:0]  x_zp, y_zp, a_min, a_max;
    reg [31:0] m0;
    reg [5:0]  shift;
    reg        zs_en;
    reg [31:0] wbuf [0:WBUF_DEPTH-1];
    reg [WBUF_AW-1:0] wptr;
    reg [31:0] k_macs, k_gz, k_cyc, k_ms, k_cmds, k_dec, k_esc;
    reg [31:0] k_mhi, k_bexit, k_besc, k_bacc, k_bskip;
    reg [15:0] e_lvl, e_skip;
    reg        last_w4;

    // ---------------------------------------------------------------- stage 1
    reg        s1_valid;
    reg [2:0]  s1_f3;
    reg [6:0]  s1_f7;
    reg [31:0] s1_in0, s1_in1, s1_wrd;
    reg        s1_w4, s1_clr, s1_mac, s1_s16;
    reg signed [8:0] xa [0:3];      // operand-isolation registers
    reg [7:0]  wa [0:3];
    reg [3:0]  act;
    reg        rq_done, cf_done;
    reg [7:0]  rq_res;

    wire [2:0] f3 = cmd_payload_function_id[2:0];
    wire [6:0] f7 = cmd_payload_function_id[9:3];
    wire accept = cmd_valid & cmd_ready;
    assign cmd_ready = ~s1_valid;

    // operands at accept
    wire        is_mac  = (f3 == F_MAC4) || (f3 == F_MAC4W4) || (f3 == F_MACBUF);
    wire        mac_w4  = (f3 == F_MAC4W4) || ((f3 == F_MACBUF) && f7[1]);
    wire        mac_s16 = ((f3 == F_MAC4W4) && f7[1]) || ((f3 == F_MACBUF) && f7[1] && f7[2]);
    wire [31:0] wsrc    = (f3 == F_MACBUF) ? wbuf[wptr] : cmd_payload_inputs_1;
    wire [3:0]  go;
    genvar j;
    generate
        for (j = 0; j < 4; j = j + 1) begin : g_lane
            wire [7:0]       xb = cmd_payload_inputs_0[8*j +: 8];
            wire [7:0]       wb = wsrc[8*j +: 8];
            wire signed [8:0] xs = $signed({xb[7], xb}) - $signed({x_zp[7], x_zp});
            assign go[j] = ~zs_en | ((xb != x_zp) & (wb != 8'd0));
            always @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    xa[j] <= 9'sd0; wa[j] <= 8'd0; act[j] <= 1'b0;
                end else if (accept & is_mac) begin
                    act[j] <= go[j];
                    if (go[j]) begin
                        xa[j] <= xs;
                        wa[j] <= wb;
                    end
                end
            end
        end
    endgenerate

    // dot products from the isolated operands
    reg signed [15:0] slo, shi;
    integer k;
    always @* begin
        slo = 16'sd0;
        shi = 16'sd0;
        for (k = 0; k < 4; k = k + 1) begin
            if (act[k]) begin
                slo = slo + xa[k] * $signed({s1_w4 & wa[k][3], wa[k][3:0]});
                shi = shi + xa[k] * $signed(wa[k][7:4]);
            end
        end
    end
    wire signed [31:0] slo32 = {{16{slo[15]}}, slo};
    wire signed [31:0] shi32 = {{16{shi[15]}}, shi};
    wire signed [31:0] dot8  = (shi32 <<< 4) + slo32;
    wire [2:0]  nact = {2'b0, act[0]} + {2'b0, act[1]} + {2'b0, act[2]} + {2'b0, act[3]};
    wire [31:0] acc0_base = s1_clr ? 32'd0 : acc0;
    wire [31:0] acc1_base = (s1_clr & s1_w4) ? 32'd0 : acc1;
    wire [31:0] lo_add    = s1_s16 ? (slo32 <<< 4) : slo32;
    wire [31:0] hi_add    = s1_s16 ? (shi32 <<< 4) : shi32;
    wire [31:0] acc0_new  = acc0_base + (s1_w4 ? lo_add : dot8);
    wire [31:0] acc1_new  = acc1_base + hi_add;
    wire [31:0] cf_thr, cf_bud, cf_min, cf_cost, cf_margin, cf_t1, cf_t2;
    wire        cf_dv, cf_exit, cf_esc;
    // bit-plane policy (CSR 14 / 15)
    wire        bp_skip   = (e_lvl < e_skip);
    wire [1:0]  bp_code   = s1_in0[0] ? 2'd1 :                               // force escalate
                            cf_exit   ? 2'd0 :                               // EXIT
                            (s1_in0[1] && ({16'd0, e_lvl} >= cf_min)) ? 2'd1 // ESCALATE
                                      : 2'd2;                                // ACCEPT_CHEAP

    // ---------------------------------------------------------------- requant
    wire       rq_ov;
    wire [7:0] rq_q;
    wire       rq_tag;
    nrv_requant #(.TAGW(1)) u_rq (
        .clk(clk), .rst_n(rst_n), .in_valid(accept && f3 == F_RQ),
        .in_acc(cmd_payload_inputs_0), .in_bias(cmd_payload_inputs_1), .in_m0(m0),
        .in_shift(shift), .in_yzp(y_zp), .in_min(a_min), .in_max(a_max), .in_tag(1'b0),
        .out_valid(rq_ov), .out_q(rq_q), .out_tag(rq_tag));

    // ---------------------------------------------------------------- confidence
    wire        fire = s1_valid & rsp_valid & rsp_ready;
    wire        cf_cfg = fire && s1_f3 == F_CSR && s1_f7 == 7'd8;
    wire [15:0] cf_idx;
    nrv_confidence u_conf (
        .clk(clk), .rst_n(rst_n), .cfg_we(cf_cfg), .cfg_addr(s1_in0[1:0]), .cfg_wdata(s1_in1),
        .threshold(cf_thr), .budget(cf_bud), .min_level(cf_min), .esc_cost(cf_cost),
        .in_valid(accept && f3 == F_CONF && f7[6:1] == 6'd0), .in_data(cmd_payload_inputs_0),
        .in_last(f7[0]), .esc_en(1'b1),
        .dec_valid(cf_dv), .exit_flag(cf_exit), .escalate(cf_esc), .margin(cf_margin),
        .top1_idx(cf_idx), .top1_val(cf_t1), .top2_val(cf_t2));

    wire waits_rq = (s1_f3 == F_RQ);
    wire waits_cf = (s1_f3 == F_CONF) && (s1_f7 == 7'd1);
    assign rsp_valid = s1_valid & (waits_rq ? rq_done : (waits_cf ? cf_done : 1'b1));

    // ---------------------------------------------------------------- response mux
    reg [31:0] cnt_sel;
    always @* begin
        case (s1_in0[3:0])
            4'd0: cnt_sel = k_macs;
            4'd1: cnt_sel = k_gz;
            4'd2: cnt_sel = k_cyc;
            4'd3: cnt_sel = k_ms;
            4'd4: cnt_sel = k_cmds;
            4'd5: cnt_sel = k_dec;
            4'd6: cnt_sel = k_esc;
            4'd7: cnt_sel = k_mhi;
            4'd8: cnt_sel = k_bexit;
            4'd9: cnt_sel = k_besc;
            4'd10: cnt_sel = k_bacc;
            4'd11: cnt_sel = k_bskip;
            default: cnt_sel = 32'd0;
        endcase
    end
    reg [31:0] pol_sel;
    always @* begin
        case (s1_in0[1:0])
            2'd0: pol_sel = cf_thr;
            2'd1: pol_sel = cf_bud;
            2'd2: pol_sel = cf_min;
            default: pol_sel = cf_cost;
        endcase
    end
    always @* begin
        rsp_payload_outputs_0 = 32'd0;
        case (s1_f3)
            F_MAC4, F_MAC4W4, F_MACBUF: rsp_payload_outputs_0 = acc0_new;
            F_WBUF: begin
                if (s1_f7 == 7'd2) rsp_payload_outputs_0 = s1_wrd;
                else if (s1_f7 == 7'd3) rsp_payload_outputs_0 = {{(32-WBUF_AW){1'b0}}, wptr};
            end
            F_CSR: begin
                case (s1_f7)
                    7'd0: rsp_payload_outputs_0 = acc0;
                    7'd1: rsp_payload_outputs_0 = acc1;
                    7'd6: rsp_payload_outputs_0 = cnt_sel;
                    7'd9: rsp_payload_outputs_0 = pol_sel;
                    7'd11: rsp_payload_outputs_0 = {cf_t1};
                    7'd12: rsp_payload_outputs_0 = {cf_t2};
                    7'd13: rsp_payload_outputs_0 = {e_skip, e_lvl};
                    7'd14: rsp_payload_outputs_0 = {31'd0, bp_skip};
                    7'd15: rsp_payload_outputs_0 = {30'd0, bp_code};
                    default: rsp_payload_outputs_0 = 32'd0;
                endcase
            end
            F_RQ:   rsp_payload_outputs_0 = {{24{rq_res[7]}}, rq_res};
            F_CONF: begin
                if (s1_f7 == 7'd1)      rsp_payload_outputs_0 = cf_margin;
                else if (s1_f7 == 7'd2) rsp_payload_outputs_0 = {cf_exit, cf_esc, 14'd0, cf_idx};
            end
            F_ID:    rsp_payload_outputs_0 = (s1_f7 == 7'd1) ? 32'h2100_0001 : CFU_ID;   // 1: version/features
            default: rsp_payload_outputs_0 = 32'd0;
        endcase
    end

    // ---------------------------------------------------------------- sequential
    integer bi;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s1_valid <= 1'b0; s1_f3 <= 3'd0; s1_f7 <= 7'd0; s1_in0 <= 32'd0; s1_in1 <= 32'd0;
            s1_wrd <= 32'd0; s1_w4 <= 1'b0; s1_clr <= 1'b0; s1_mac <= 1'b0; s1_s16 <= 1'b0;
            k_mhi <= 32'd0; k_bexit <= 32'd0; k_besc <= 32'd0; k_bacc <= 32'd0; k_bskip <= 32'd0;
            e_lvl <= 16'd0; e_skip <= 16'd0;
            rq_done <= 1'b0; cf_done <= 1'b0; rq_res <= 8'd0;
            acc0 <= 32'd0; acc1 <= 32'd0; x_zp <= 8'd0; y_zp <= 8'd0; a_min <= 8'h80; a_max <= 8'h7F;
            m0 <= 32'h4000_0000; shift <= 6'd0; zs_en <= 1'b1; wptr <= {WBUF_AW{1'b0}};
            k_macs <= 32'd0; k_gz <= 32'd0; k_cyc <= 32'd0; k_ms <= 32'd0; k_cmds <= 32'd0;
            k_dec <= 32'd0; k_esc <= 32'd0; last_w4 <= 1'b0;
        end else begin
            if (s1_valid) k_cyc <= k_cyc + 32'd1;
            if (rq_ov) begin rq_done <= 1'b1; rq_res <= rq_q; end
            if (cf_dv) begin
                cf_done <= 1'b1;
                k_dec <= k_dec + 32'd1;
                if (cf_esc) k_esc <= k_esc + 32'd1;
            end
            if (accept) begin
                s1_valid <= 1'b1;
                s1_f3 <= f3; s1_f7 <= f7;
                s1_in0 <= cmd_payload_inputs_0; s1_in1 <= cmd_payload_inputs_1;
                s1_wrd <= wbuf[cmd_payload_inputs_0[WBUF_AW-1:0]];
                s1_w4  <= mac_w4;
                s1_s16 <= mac_s16;
                s1_clr <= f7[0];
                s1_mac <= is_mac;
                rq_done <= 1'b0; cf_done <= 1'b0;
                if (f3 == F_MACBUF) wptr <= wptr + {{(WBUF_AW-1){1'b0}}, 1'b1};
            end
            if (fire) begin
                s1_valid <= 1'b0;
                k_cmds <= k_cmds + 32'd1;
                if (s1_mac) begin
                    acc0 <= acc0_new;
                    if (s1_w4) acc1 <= acc1_new;
                    k_macs <= k_macs + {29'd0, nact};
                    k_gz   <= k_gz + {29'd0, 3'd4 - nact};
                    if (s1_s16) k_mhi <= k_mhi + {29'd0, nact};
                    last_w4 <= s1_w4;
                    if (s1_w4 != last_w4) k_ms <= k_ms + 32'd1;
                end
                if (s1_f3 == F_WBUF && s1_f7 == 7'd1) wptr <= s1_in0[WBUF_AW-1:0];
                if (s1_f3 == F_CSR) begin
                    case (s1_f7)
                        7'd2: begin acc0 <= s1_in0; acc1 <= s1_in1; end
                        7'd3: x_zp <= s1_in0[7:0];
                        7'd4: begin m0 <= s1_in0; shift <= s1_in1[5:0]; end
                        7'd5: begin y_zp <= s1_in0[7:0]; a_min <= s1_in0[15:8]; a_max <= s1_in0[23:16]; end
                        7'd7: begin
                            k_macs <= 32'd0; k_gz <= 32'd0; k_cyc <= 32'd0; k_ms <= 32'd0;
                            k_cmds <= 32'd0; k_dec <= 32'd0; k_esc <= 32'd0;
                            k_mhi <= 32'd0; k_bexit <= 32'd0; k_besc <= 32'd0; k_bacc <= 32'd0;
                            k_bskip <= 32'd0;
                        end
                        7'd10: zs_en <= s1_in0[0];
                        7'd13: begin e_lvl <= s1_in0[15:0]; e_skip <= s1_in1[15:0]; end
                        7'd14: if (bp_skip) k_bskip <= k_bskip + 32'd1;
                        7'd15: begin
                            if (bp_code == 2'd0) k_bexit <= k_bexit + 32'd1;
                            if (bp_code == 2'd1) k_besc  <= k_besc + 32'd1;
                            if (bp_code == 2'd2) k_bacc  <= k_bacc + 32'd1;
                        end
                        default: ;
                    endcase
                end
            end
        end
    end

    // weight buffer write port (no reset: RAM)
    always @(posedge clk) begin
        if (fire && s1_f3 == F_WBUF && s1_f7 == 7'd0)
            wbuf[s1_in0[WBUF_AW-1:0]] <= s1_in1;
    end
    initial begin
        for (bi = 0; bi < WBUF_DEPTH; bi = bi + 1) wbuf[bi] = 32'd0;
    end

    /* verilator lint_off UNUSEDSIGNAL */
    wire unused_ok = &{1'b0, rq_tag, s1_in0[31:WBUF_AW]};
    /* verilator lint_on UNUSEDSIGNAL */
endmodule

`default_nettype wire
