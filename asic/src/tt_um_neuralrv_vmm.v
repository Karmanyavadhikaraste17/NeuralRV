// =============================================================================
// Module Name:   tt_um_neuralrv_vmm
// Project:       NeuralRV - Tiny Tapeout slice of the adaptive INT8 NPU (npu_v2)
// Purpose:       Tiny Tapeout compatible top that wraps
//                  nrv_vmm_core   (N=4, W8A8 / W4A8, row mask, zero-skip, ICG,
//                                  activity counters)
//                  nrv_requant    (bit-exact TFLite requantizer, one global
//                                  per-tensor parameter set)
//                  nrv_confidence (top-1/top-2 margin, exit / escalate policy)
//                behind a byte-serial command interface that a RP2040/RP2350 on
//                the TT demo board (or any MCU) can bit-bang.
//
// Pins
//   ui_in[7:0]   command / payload byte (hold stable while WR is high)
//   uio_in[0]    WR strobe  (rising edge -> byte ui_in is consumed)
//   uio_in[1]    RD strobe  (rising edge -> read address RA += 1)
//   uio_in[3:2]  unused (inputs)
//   uio_out[4]   BUSY  (post-processing, core pipeline or BENCH running)
//   uio_out[5]   DONE  (post-processing finished, cleared by next POST)
//   uio_out[6]   EXIT  (last confidence decision: margin >= THRESHOLD)
//   uio_out[7]   ESCALATE (last decision asked for a W8A8 re-run)
//   uo_out[7:0]  read byte at address RA (registered, 1 cycle after RA moves)
//   Strobes are synchronised with 2 flip-flops: a byte takes >= 4 clk cycles
//   (strobe high >= 2 cycles, low >= 2 cycles). Host should poll BUSY before
//   XPUSH / WROW / POST while a POST or BENCH is running.
//
// Commands (first byte = opcode, then payload bytes, multi-byte values are
// little-endian):
//   00            NOP
//   01 a          SET_RA  read address = a
//   02 f          CFG     f[0] MODE_W4, f[1] ZSKIP, f[2] CONF_SRC (0 = OUT8,
//                         1 = raw INT32 ACC), f[3] ESC_EN
//   03 m          ROW_EN  row mask (low N bits)
//   04 z          XZP     activation zero point (signed 8 bit)
//   05 n          NOUT    number of channels post-processed (1..2N)
//   06            CLEAR_ACC
//   07            CNT_CLEAR (core activity counters)
//   08            POST    requantize ACC[0..NOUT-1] -> OUT8, confidence decision
//   09 lo hi      BENCH   push 16-bit count of back-to-back activation chunks
//                         generated on-chip by a xorshift32 PRNG (weights stay
//                         stationary) - for on-silicon energy/MAC measurement
//   0A t          SPARS   BENCH sparsity: a lane is forced to x_zp when a
//                         PRNG byte < t (t = 128 -> 50 %, 205 -> ~80 %)
//   0B s0..s3     SEED    PRNG seed (non-zero)
//   1r b0..bN-1   WROW    weight row r (byte j = W[r][k0+j], or packed INT4
//                         pair in W4A8: (w[2r+1]&15)<<4 | (w[2r]&15))
//   20 x0..xN-1   XPUSH   activation chunk -> one array pass (x_valid pulse)
//   3a v0..v3     POLICY  confidence register a: 0 THRESH, 1 BUDGET,
//                         2 MIN_LEVEL, 3 ESC_COST
//   40 v0..v3     BIAS    requant bias (int32)
//   41 v0..v3     M0      requant Q31 multiplier (reset 2^30)
//   42 s          SHIFT   requant shift (signed 6 bit)
//   43 z          YZP     output zero point
//   44 v / 45 v   ACT_MIN / ACT_MAX (reset -128 / 127)
//
// Read map (byte addresses, RA auto-increments on every RD strobe):
//   00-1F ACC[c] byte b at 4c+b (c = 0..2N-1, view follows MODE_W4)
//   20-27 OUT8[c]
//   28    STATUS {1'b0, bench_busy, mode_w4, core_busy, escalate, exit, done, post_busy}
//   2C-2F MARGIN        30-31 TOP1_IDX     34-37 TOP1_VAL     38-3B TOP2_VAL
//   3C-3F BUDGET
//   40-43 CNT_CYCLES    44-47 CNT_LANEOPS (issued)  48-4B CNT_GATED_ZERO
//   4C-4F CNT_GATED_ROW 50-53 CNT_MODE_SWITCHES
//   54-57 ID "NRVT"     58-5B INFO {ADAPTIVE, COUNTERS, N, 2N}
//   5C-5F CFG readback {nout, xzp, row_en, cfg}
//   60-63 BENCH remaining count
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module tt_um_neuralrv_vmm (
    input  wire [7:0] ui_in,
    output wire [7:0] uo_out,
    input  wire [7:0] uio_in,
    output wire [7:0] uio_out,
    output wire [7:0] uio_oe,
    input  wire       ena,
    input  wire       clk,
    input  wire       rst_n
);
`ifdef NRV_BASELINE
    localparam integer ADAPTIVE = 0;
    localparam integer COUNTERS = 0;
`else
    localparam integer ADAPTIVE = 1;
    localparam integer COUNTERS = 1;
`endif
    localparam integer N  = 4;
    localparam integer NC = 2 * N;

    // ---------------------------------------------------------------- reset
    // asynchronous assert, synchronous de-assert
    reg [1:0] rst_sync;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) rst_sync <= 2'b00;
        else        rst_sync <= {rst_sync[0], 1'b1};
    end
    wire rstn = rst_sync[1];

    // ------------------------------------------------------- strobe sync
    reg [2:0] wr_s, rd_s;
    reg [7:0] din_q;
    always @(posedge clk or negedge rstn) begin
        if (!rstn) begin
            wr_s <= 3'b000; rd_s <= 3'b000; din_q <= 8'd0;
        end else begin
            wr_s  <= {wr_s[1:0], uio_in[0]};
            rd_s  <= {rd_s[1:0], uio_in[1]};
            din_q <= ui_in;
        end
    end
    wire wr_pulse = wr_s[1] & ~wr_s[2];
    wire rd_pulse = rd_s[1] & ~rd_s[2];

    // ------------------------------------------------------- command decode
    function [2:0] plen;
        input [7:0] o;
        begin
            casez (o)
                8'h01, 8'h02, 8'h03, 8'h04, 8'h05, 8'h0A: plen = 3'd1;
                8'h09:                                     plen = 3'd2;
                8'h0B:                                     plen = 3'd4;
                8'h1?, 8'h20:                              plen = N[2:0];
                8'h30, 8'h31, 8'h32, 8'h33:                plen = 3'd4;
                8'h40, 8'h41:                              plen = 3'd4;
                8'h42, 8'h43, 8'h44, 8'h45:                plen = 3'd1;
                default:                                   plen = 3'd0;
            endcase
        end
    endfunction

    reg        in_cmd;
    reg [7:0]  op;
    reg [2:0]  need, got;
    reg [31:0] pbuf;
    wire [31:0] nbuf   = {din_q, pbuf[31:8]};
    wire [2:0]  lnew   = plen(din_q);
    wire        exec   = wr_pulse & ((~in_cmd & (lnew == 3'd0)) |
                                     ( in_cmd & ((got + 3'd1) == need)));
    wire [7:0]  eop    = in_cmd ? op : din_q;
    wire [5:0]  rsh    = {(3'd4 - need), 3'b000};
    wire [31:0] edat   = nbuf >> rsh;

    always @(posedge clk or negedge rstn) begin
        if (!rstn) begin
            in_cmd <= 1'b0; op <= 8'd0; need <= 3'd0; got <= 3'd0; pbuf <= 32'd0;
        end else if (wr_pulse) begin
            if (!in_cmd) begin
                pbuf <= 32'd0;
                if (lnew != 3'd0) begin
                    in_cmd <= 1'b1; op <= din_q; need <= lnew; got <= 3'd0;
                end
            end else begin
                pbuf <= nbuf;
                if ((got + 3'd1) == need) in_cmd <= 1'b0;
                else                      got    <= got + 3'd1;
            end
        end
    end

    // ------------------------------------------------------- config / pulses
    reg  [7:0]   ra;
    reg          cfg_w4, cfg_zs, cfg_csrc, cfg_esc;
    reg  [N-1:0] row_en;
    reg  [7:0]   x_zp;
    reg  [3:0]   nout;
    reg  [31:0]  rq_bias, rq_m0;
    reg  [5:0]   rq_shift;
    reg  [7:0]   rq_yzp, rq_min, rq_max;
    reg  [7:0]   spars;
    reg  [15:0]  bench_cnt;
    reg          w_we;
    reg  [3:0]   w_row;
    reg          xp_valid;
    reg          acc_clear, cnt_clear, post_start;
    reg          pol_we;
    reg  [1:0]   pol_addr;
    reg          seed_we;
    // after the last payload byte, pbuf holds the whole payload: the N-byte
    // row / chunk payload is in pbuf[31 -: 8N], 4-byte values are pbuf itself
    wire [N*8-1:0] w_data   = pbuf[31 -: 8*N];
    wire [N*8-1:0] xp_data  = pbuf[31 -: 8*N];
    wire [31:0]    pol_data = pbuf;
    wire [31:0]    seed_val = pbuf;

    wire bench_busy = (bench_cnt != 16'd0);

    always @(posedge clk or negedge rstn) begin
        if (!rstn) begin
            ra <= 8'd0;
            cfg_w4 <= 1'b0; cfg_zs <= 1'b0; cfg_csrc <= 1'b0; cfg_esc <= 1'b0;
            row_en <= {N{1'b1}}; x_zp <= 8'd0; nout <= NC[3:0];
            rq_bias <= 32'd0; rq_m0 <= 32'h4000_0000; rq_shift <= 6'd0;
            rq_yzp <= 8'd0; rq_min <= 8'h80; rq_max <= 8'h7F;
            spars <= 8'd0; bench_cnt <= 16'd0;
            w_we <= 1'b0; w_row <= 4'd0; xp_valid <= 1'b0;
            acc_clear <= 1'b0; cnt_clear <= 1'b0; post_start <= 1'b0;
            pol_we <= 1'b0; pol_addr <= 2'd0; seed_we <= 1'b0;
        end else begin
            // single-cycle pulses
            w_we <= 1'b0; xp_valid <= 1'b0; acc_clear <= 1'b0; cnt_clear <= 1'b0;
            post_start <= 1'b0; pol_we <= 1'b0; seed_we <= 1'b0;
            if (bench_busy) bench_cnt <= bench_cnt - 16'd1;
            if (rd_pulse) ra <= ra + 8'd1;
            if (exec) begin
                casez (eop)
                    8'h01: ra <= edat[7:0];
                    8'h02: begin
                        cfg_w4 <= edat[0]; cfg_zs <= edat[1];
                        cfg_csrc <= edat[2]; cfg_esc <= edat[3];
                    end
                    8'h03: row_en <= edat[N-1:0];
                    8'h04: x_zp <= edat[7:0];
                    8'h05: nout <= (edat[7:0] == 8'd0) ? 4'd1 :
                                   (edat[7:0] > NC[7:0]) ? NC[3:0] : edat[3:0];
                    8'h06: acc_clear <= 1'b1;
                    8'h07: cnt_clear <= 1'b1;
                    8'h08: post_start <= 1'b1;
                    8'h09: bench_cnt <= edat[15:0];
                    8'h0A: spars <= edat[7:0];
                    8'h0B: seed_we <= 1'b1;
                    8'h1?: if (eop[3:0] < N[3:0]) begin
                        w_we <= 1'b1; w_row <= eop[3:0];
                    end
                    8'h20: xp_valid <= 1'b1;
                    8'h30, 8'h31, 8'h32, 8'h33: begin
                        pol_we <= 1'b1; pol_addr <= eop[1:0];
                    end
                    8'h40: rq_bias  <= edat;
                    8'h41: rq_m0    <= edat;
                    8'h42: rq_shift <= edat[5:0];
                    8'h43: rq_yzp   <= edat[7:0];
                    8'h44: rq_min   <= edat[7:0];
                    8'h45: rq_max   <= edat[7:0];
                    default: ;
                endcase
            end
        end
    end

    // ------------------------------------------------------- BENCH generator
    reg [31:0] prng;
    wire [31:0] p1 = prng ^ (prng << 13);
    wire [31:0] p2 = p1 ^ (p1 >> 17);
    wire [31:0] p3 = p2 ^ (p2 << 5);
    always @(posedge clk or negedge rstn) begin
        if (!rstn)              prng <= 32'h1234_5678;
        else if (seed_we)       prng <= (seed_val == 32'd0) ? 32'h1234_5678 : seed_val;
        else if (bench_busy)    prng <= p3;
    end
    wire [31:0] prot = {prng[11:0], prng[31:12]};
    wire [N*8-1:0] bx;
    genvar gj;
    generate
        for (gj = 0; gj < N; gj = gj + 1) begin : g_bx
            assign bx[8*gj +: 8] = (prot[8*gj +: 8] < spars) ? x_zp : prng[8*gj +: 8];
        end
    endgenerate

    reg          x_valid;
    reg [N*8-1:0] x_data;
    always @(posedge clk or negedge rstn) begin
        if (!rstn) begin
            x_valid <= 1'b0; x_data <= {N*8{1'b0}};
        end else begin
            x_valid <= xp_valid | bench_busy;
            if (bench_busy)    x_data <= bx;
            else if (xp_valid) x_data <= xp_data;
        end
    end

    // ------------------------------------------------------- VMM core
    wire [NC*32-1:0] y_out;
    wire             core_busy;
    wire [31:0]      c_cyc, c_macs, c_gz, c_gr, c_msw;
    nrv_vmm_core #(.N(N), .ADAPTIVE(ADAPTIVE), .COUNTERS(COUNTERS)) u_core (
        .clk(clk), .rst_n(rstn),
        .mode_w4(cfg_w4), .zskip_en(cfg_zs), .row_en(row_en), .x_zp(x_zp),
        .w_we(w_we), .w_row(w_row), .w_data(w_data), .w_be({N{1'b1}}),
        .x_valid(x_valid), .x_data(x_data), .acc_clear(acc_clear),
        .y_out(y_out), .busy(core_busy),
        .cnt_clear(cnt_clear), .cnt_cycles(c_cyc), .cnt_macs(c_macs),
        .cnt_gzero(c_gz), .cnt_grow(c_gr), .cnt_modesw(c_msw)
    );

    // ------------------------------------------------------- post-processing
    reg         post_busy, issuing, done;
    reg [3:0]   pc;
    reg         iq_valid, iq_last;
    reg [31:0]  iq_acc;
    reg [3:0]   iq_tag;
    wire [31:0] y_sel = y_out[32*pc[2:0] +: 32];

    always @(posedge clk or negedge rstn) begin
        if (!rstn) begin
            post_busy <= 1'b0; issuing <= 1'b0; done <= 1'b0; pc <= 4'd0;
            iq_valid <= 1'b0; iq_last <= 1'b0; iq_acc <= 32'd0; iq_tag <= 4'd0;
        end else begin
            iq_valid <= 1'b0;
            if (post_start && !post_busy) begin
                post_busy <= 1'b1; issuing <= 1'b1; done <= 1'b0; pc <= 4'd0;
            end else if (issuing && rq_ready && !iq_valid) begin
                iq_valid <= 1'b1;
                iq_acc   <= y_sel;
                iq_tag   <= pc;
                iq_last  <= ((pc + 4'd1) == nout);
                pc       <= pc + 4'd1;
                if ((pc + 4'd1) == nout) issuing <= 1'b0;
            end
            if (rq_valid && rq_tag[3:0] == (nout - 4'd1)) begin
                post_busy <= 1'b0; done <= 1'b1;
            end
        end
    end

    wire       rq_valid;
    wire       rq_ready;
    wire [7:0] rq_q;
    wire [7:0] rq_tag;
`ifdef NRV_REQUANT_FULL
    // fully pipelined 32x32 requantizer from rtl/npu_v2 (1 value / cycle)
    assign rq_ready = 1'b1;
    nrv_requant #(.TAGW(8)) u_rq (
        .clk(clk), .rst_n(rstn),
`else
    // bit-exact multi-cycle requantizer (one 32x9 multiplier, 8 cycles/value)
    nrv_requant_mc #(.TAGW(8)) u_rq (
        .clk(clk), .rst_n(rstn), .in_ready(rq_ready),
`endif
        .in_valid(iq_valid), .in_acc(iq_acc), .in_bias(rq_bias), .in_m0(rq_m0),
        .in_shift(rq_shift), .in_yzp(rq_yzp), .in_min(rq_min), .in_max(rq_max),
        .in_tag({4'd0, iq_tag}),
        .out_valid(rq_valid), .out_q(rq_q), .out_tag(rq_tag)
    );

    reg [7:0] out8 [0:NC-1];
    integer oi;
    always @(posedge clk or negedge rstn) begin
        if (!rstn) begin
            for (oi = 0; oi < NC; oi = oi + 1) out8[oi] <= 8'd0;
        end else if (rq_valid) begin
            out8[rq_tag[2:0]] <= rq_q;
        end
    end

    // confidence feed
    wire        cf_valid = cfg_csrc ? iq_valid : rq_valid;
    wire [31:0] cf_data  = cfg_csrc ? iq_acc : {{24{rq_q[7]}}, rq_q};
    wire        cf_last  = cfg_csrc ? iq_last : (rq_tag[3:0] == (nout - 4'd1));
    wire        dec_valid, c_exit, c_esc;
    wire [31:0] c_thr, c_bud, c_min, c_cost, c_margin, c_t1, c_t2;
    wire [15:0] c_t1i;
    nrv_confidence u_conf (
        .clk(clk), .rst_n(rstn),
        .cfg_we(pol_we), .cfg_addr(pol_addr), .cfg_wdata(pol_data),
        .threshold(c_thr), .budget(c_bud), .min_level(c_min), .esc_cost(c_cost),
        .in_valid(cf_valid), .in_data(cf_data), .in_last(cf_last), .esc_en(cfg_esc),
        .dec_valid(dec_valid), .exit_flag(c_exit), .escalate(c_esc),
        .margin(c_margin), .top1_idx(c_t1i), .top1_val(c_t1), .top2_val(c_t2)
    );

    // ------------------------------------------------------- read port
    wire [7:0] status = {1'b0, bench_busy, cfg_w4, core_busy, c_esc, c_exit, done, post_busy};
    reg [31:0] rword;
    always @* begin
        case (ra[7:2])
            6'd0, 6'd1, 6'd2, 6'd3, 6'd4, 6'd5, 6'd6, 6'd7:
                     rword = y_out[32*ra[4:2] +: 32];
            6'd8:    rword = {out8[3], out8[2], out8[1], out8[0]};
            6'd9:    rword = {out8[7], out8[6], out8[5], out8[4]};
            6'd10:   rword = {24'd0, status};
            6'd11:   rword = c_margin;
            6'd12:   rword = {16'd0, c_t1i};
            6'd13:   rword = c_t1;
            6'd14:   rword = c_t2;
            6'd15:   rword = c_bud;
            6'd16:   rword = (COUNTERS != 0) ? c_cyc : 32'd0;
            6'd17:   rword = (COUNTERS != 0) ? c_macs : 32'd0;
            6'd18:   rword = (COUNTERS != 0) ? c_gz : 32'd0;
            6'd19:   rword = (COUNTERS != 0) ? c_gr : 32'd0;
            6'd20:   rword = (COUNTERS != 0) ? c_msw : 32'd0;
            6'd21:   rword = 32'h5456_524E;              // bytes 'N','R','V','T'
            6'd22:   rword = {ADAPTIVE[7:0], COUNTERS[7:0], N[7:0], NC[7:0]};
            6'd23:   rword = {4'd0, nout, x_zp, {(8-N){1'b0}}, row_en,
                              4'd0, cfg_esc, cfg_csrc, cfg_zs, cfg_w4};
            6'd24:   rword = {16'd0, bench_cnt};
            default: rword = 32'd0;
        endcase
    end
    reg [7:0] rbyte;
    always @(posedge clk or negedge rstn) begin
        if (!rstn) rbyte <= 8'd0;
        else       rbyte <= rword[8*ra[1:0] +: 8];
    end

    assign uo_out  = rbyte;
    assign uio_out = {c_esc, c_exit, done, (post_busy | core_busy | bench_busy | in_cmd), 4'b0000};
    assign uio_oe  = 8'hF0;

    /* verilator lint_off UNUSEDSIGNAL */
    wire _unused = &{1'b0, ena, pbuf[7:0], uio_in[7:2], rq_tag[7:4], dec_valid,
                     c_thr, c_min, c_cost};
    /* verilator lint_on UNUSEDSIGNAL */
endmodule

`default_nettype wire
