// =============================================================================
// Module Name:   tt_um_neuralrv_vmm
// Project:       NeuralRV - Tiny Tapeout slice of the adaptive INT8 NPU (npu_v2.1)
// Purpose:       Tiny Tapeout compatible top that wraps
//                  nrv_vmm_core   (N=4, W8A8 / W4A8 / bit-plane hi x16,
//                                  row mask, zero-skip, ICG, PIPE_RECOMB=1,
//                                  DP_RESET=0, core counters compiled out)
//                  nrv_requant_mc (bit-exact TFLite requantizer, one global
//                                  per-tensor parameter set, ICG while idle)
//                  nrv_confidence (top-1/top-2 margin, exit / escalate policy)
//                behind a byte-serial command interface that a RP2040/RP2350 on
//                the TT demo board (or any MCU) can bit-bang.
//                v2.1: bit-plane (BP) jobs with partial-sum-reuse escalation
//                (CONTRACTS.md s.5): a cheap hi-plane pass (x16), a hardware
//                EXIT / ESCALATE / ACCEPT_CHEAP / SKIP decision from the margin
//                and an energy level, and an escalation lo-plane pass that adds
//                to the KEPT accumulators -> bit-identical to W8A8.
//
// Pins
//   ui_in[7:0]   command / payload byte (hold stable while WR is high)
//   uio_in[0]    WR strobe  (rising edge -> byte ui_in is consumed)
//   uio_in[1]    RD strobe  (rising edge -> read address RA += 1)
//   uio_in[3:2]  ELVL[1:0] 2-bit energy level from external comparators
//                (e.g. supply / harvester window comparator), synchronised
//                with 2 FFs; used as the energy level when BPCFG.LVL_SRC = 1
//   uio_out[4]   BUSY  (command, post-processing, core pipeline or BENCH)
//   uio_out[5]   DONE  (post-processing finished, cleared by next POST)
//   uio_out[6]   EXIT  (legacy: margin >= THRESHOLD; BP job: decision EXIT)
//   uio_out[7]   ESCALATE (legacy: W8A8 re-run requested; BP: decision ESCALATE)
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
//                         1 = raw INT32 ACC), f[3] ESC_EN; also ends a BP job
//   03 m          ROW_EN  row mask (low N bits)
//   04 z          XZP     activation zero point (signed 8 bit)
//   05 n          NOUT    number of channels post-processed (1..2N)
//   06            CLEAR_ACC
//   07            CNT_CLEAR (wrapper activity counters)
//   08            POST    requantize ACC[0..NOUT-1] -> OUT8, confidence decision
//                         (in a BP job also the BP decision, see 0F)
//   09 lo hi      BENCH   push 16-bit count of back-to-back activation chunks
//                         generated on-chip by a xorshift32 PRNG (weights stay
//                         stationary) - for on-silicon energy/MAC measurement;
//                         runs in the current mode (incl. BP hi / lo pass)
//   0A t          SPARS   BENCH sparsity: a lane is forced to x_zp when a
//                         PRNG byte < t (t = 128 -> 50 %, 205 -> ~80 %)
//   0B s0..s3     SEED    PRNG seed (non-zero)
//   0C f          BPCFG   f[0] BP_FULL (always escalate -> exact W8A8),
//                         f[1] AUTO_ESC, f[2] SKIP_EN, f[3] LVL_SRC
//                         (0 = ENERGY_LEVEL register, 1 = ELVL pins uio_in[3:2])
//   0D l0 l1      ENERGY_LEVEL (16 bit, written by firmware, e.g. INA226 mV/10)
//   0E l0 l1      SKIP_LEVEL   (16 bit)
//   0F            BP_START: level = LVL_SRC ? ELVL : ENERGY_LEVEL is sampled;
//                         SKIP_EN & level < SKIP_LEVEL -> DECISION = SKIP (valid),
//                         no pass; otherwise clear accumulators, enter the hi
//                         pass (core in W4A8 packing with x16). The host then
//                         sends the HI-plane rows (WROW, packed nibbles of
//                         channels 2r/2r+1) + XPUSH per chunk (or BENCH), and
//                         POST. At the end of that POST the hardware decides:
//                           BP_FULL -> ESCALATE; margin >= THRESH -> EXIT;
//                           AUTO_ESC & level >= MIN_LEVEL -> ESCALATE;
//                           else ACCEPT_CHEAP.
//                         ESCALATE enters the lo pass WITHOUT clearing: the
//                         host sends the LO-plane rows + the same activations
//                         and POSTs again -> ACC/OUT8/TOP1/MARGIN = exact W8A8.
//                         The legacy BUDGET token bucket is not used by BP jobs.
//   1r b0..bN-1   WROW    weight row r (byte j = W[r][k0+j], or packed INT4
//                         pair in W4A8/BP: (w[2r+1]&15)<<4 | (w[2r]&15))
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
//   00-1F ACC[c] byte b at 4c+b (c = 0..2N-1, view follows MODE_W4 / BP)
//   20-27 OUT8[c]
//   28    STATUS {bp_active, bench_busy, mode_w4, core_busy, escalate, exit, done, post_busy}
//   29    DECISION {valid, 1'b0, phase[1:0] (0 off,1 hi,2 lo,3 done), 2'b0, code[1:0]}
//         code: 0 EXIT, 1 ESCALATE, 2 ACCEPT_CHEAP, 3 SKIP
//   2A    BPCFG readback {4'b0, lvl_src, skip_en, auto_esc, bp_full}
//   2B    ELVL pins (synchronised) {6'b0, elvl}
//   2C-2F MARGIN        30-31 TOP1_IDX     34-37 TOP1_VAL     38-3B TOP2_VAL
//   3C-3F BUDGET
//   40-43 CNT_LANEOPS    lane-ops issued (8-bit lane multiplier activations)
//   44-47 CNT_LANEOPS_LO lane-ops issued in BP lo (escalation) passes
//   48-4B CNT_DEC {skip, accept, escalate, exit} BP decisions, 8 bit each
//   4C-4F {LEVEL_USED (sampled at BP_START), ENERGY_LEVEL}
//   50-53 {16'b0, SKIP_LEVEL}
//   54-57 ID "NRVT"     58-5B INFO {0x21 (v2.1), FEATURES, N, 2N}
//         FEATURES = {3'b0, COUNTERS, DP_RESET, PIPE_RECOMB, BP, ADAPTIVE}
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
    localparam integer COUNTERS = 0;     // wrapper counters (core counters always off)
`else
    localparam integer ADAPTIVE = 1;
    localparam integer COUNTERS = 1;
`endif
    localparam integer PIPE_RECOMB = 1;  // v2.1: register tree sums before recombine
    localparam integer DP_RESET    = 0;  // v2.1: reset-less datapath flops
    localparam integer BP = ADAPTIVE;    // bit-plane jobs need the W4A8 datapath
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
    reg [1:0] elvl_s0, elvl_s1;
    always @(posedge clk or negedge rstn) begin
        if (!rstn) begin
            wr_s <= 3'b000; rd_s <= 3'b000; din_q <= 8'd0;
            elvl_s0 <= 2'b00; elvl_s1 <= 2'b00;
        end else begin
            wr_s  <= {wr_s[1:0], uio_in[0]};
            rd_s  <= {rd_s[1:0], uio_in[1]};
            din_q <= ui_in;
            elvl_s0 <= uio_in[3:2];
            elvl_s1 <= elvl_s0;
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
                8'h09, 8'h0D, 8'h0E:                       plen = 3'd2;
                8'h0C:                                     plen = 3'd1;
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
    reg          bp_full, bp_auto, bp_skip_en, bp_lvl_src;
    reg  [15:0]  e_level, skip_level;
    reg          bp_start;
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
            bp_full <= 1'b0; bp_auto <= 1'b0; bp_skip_en <= 1'b0; bp_lvl_src <= 1'b0;
            e_level <= 16'd0; skip_level <= 16'd0; bp_start <= 1'b0;
        end else begin
            // single-cycle pulses
            w_we <= 1'b0; xp_valid <= 1'b0; acc_clear <= 1'b0; cnt_clear <= 1'b0;
            post_start <= 1'b0; pol_we <= 1'b0; seed_we <= 1'b0; bp_start <= 1'b0;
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
                    8'h0C: begin
                        bp_full <= edat[0]; bp_auto <= edat[1];
                        bp_skip_en <= edat[2]; bp_lvl_src <= edat[3];
                    end
                    8'h0D: e_level    <= edat[15:0];
                    8'h0E: skip_level <= edat[15:0];
                    8'h0F: bp_start   <= (BP != 0);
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

    // ------------------------------------------------------- BP job state
    localparam [1:0] PH_OFF = 2'd0, PH_HI = 2'd1, PH_LO = 2'd2, PH_DONE = 2'd3;
    localparam [1:0] D_EXIT = 2'd0, D_ESC = 2'd1, D_ACC = 2'd2, D_SKIP = 2'd3;
    reg  [1:0]  bp_phase;
    reg  [1:0]  dec_code;
    reg         dec_ok;
    reg  [15:0] lvl_used;
    reg         dec_pend;          // POST issued, confidence decision not yet out
    wire [15:0] lvl_now  = bp_lvl_src ? {14'd0, elvl_s1} : e_level;
    wire        bp_on    = (bp_phase != PH_OFF);
    wire        cfg_exec = exec & (eop == 8'h02);
    wire        bp_hi    = (bp_phase == PH_HI);
    wire        core_w4  = cfg_w4 | bp_on;
    wire        dec_valid, c_exit, c_esc;
    wire [31:0] c_thr, c_bud, c_min, c_cost, c_margin, c_t1, c_t2;
    wire [15:0] c_t1i;
    wire [1:0]  dec_hi = bp_full ? D_ESC :
                         c_exit  ? D_EXIT :
                         (bp_auto && ({16'd0, lvl_used} >= c_min)) ? D_ESC : D_ACC;
    reg  [7:0]  cnt_d_exit, cnt_d_esc, cnt_d_acc, cnt_d_skip;
    reg         post_busy, issuing, done;
    wire        rq_valid;
    wire        rq_ready;
    wire [7:0]  rq_q;
    wire [7:0]  rq_tag;

    always @(posedge clk or negedge rstn) begin
        if (!rstn) begin
            bp_phase <= PH_OFF; dec_code <= D_EXIT; dec_ok <= 1'b0; lvl_used <= 16'd0;
            dec_pend <= 1'b0;
            cnt_d_exit <= 8'd0; cnt_d_esc <= 8'd0; cnt_d_acc <= 8'd0; cnt_d_skip <= 8'd0;
        end else begin
            if (post_start && !post_busy) dec_pend <= 1'b1;
            else if (dec_valid) dec_pend <= 1'b0;
            if (cnt_clear && COUNTERS != 0) begin
                cnt_d_exit <= 8'd0; cnt_d_esc <= 8'd0; cnt_d_acc <= 8'd0; cnt_d_skip <= 8'd0;
            end
            if (cfg_exec) begin
                bp_phase <= PH_OFF;
            end else if (bp_start) begin
                lvl_used <= lvl_now;
                if (bp_skip_en && (lvl_now < skip_level)) begin
                    bp_phase <= PH_DONE; dec_code <= D_SKIP; dec_ok <= 1'b1;
                    if (COUNTERS != 0) cnt_d_skip <= cnt_d_skip + 8'd1;
                end else begin
                    bp_phase <= PH_HI; dec_ok <= 1'b0;
                end
            end else if (dec_valid && bp_phase == PH_HI) begin
                dec_code <= dec_hi; dec_ok <= 1'b1;
                bp_phase <= (dec_hi == D_ESC) ? PH_LO : PH_DONE;
                if (COUNTERS != 0) begin
                    case (dec_hi)
                        D_EXIT:  cnt_d_exit <= cnt_d_exit + 8'd1;
                        D_ESC:   cnt_d_esc  <= cnt_d_esc  + 8'd1;
                        default: cnt_d_acc  <= cnt_d_acc  + 8'd1;
                    endcase
                end
            end else if (dec_valid && bp_phase == PH_LO) begin
                bp_phase <= PH_DONE;
            end
        end
    end
    // BP_START clears the accumulators (merged with CLEAR_ACC)
    wire acc_clr = acc_clear | (bp_start & ~(bp_skip_en & (lvl_now < skip_level)));

    // ------------------------------------------------------- VMM core
    wire [NC*32-1:0] y_out;
    wire             core_busy;
    /* verilator lint_off UNUSEDSIGNAL */
    wire [9:0]       lane_ops;           // unused when COUNTERS = 0 (baseline)
    wire [31:0]      c_cyc, c_macs, c_gz, c_gr, c_msw;   // core counters compiled out
    /* verilator lint_on UNUSEDSIGNAL */
    nrv_vmm_core #(.N(N), .ADAPTIVE(ADAPTIVE), .COUNTERS(0),
                   .PIPE_RECOMB(PIPE_RECOMB), .DP_RESET(DP_RESET)) u_core (
        .clk(clk), .rst_n(rstn),
        .mode_w4(core_w4), .bp_hi(bp_hi), .zskip_en(cfg_zs), .row_en(row_en), .x_zp(x_zp),
        .w_we(w_we), .w_row(w_row), .w_data(w_data), .w_be({N{1'b1}}),
        .x_valid(x_valid), .x_data(x_data), .acc_clear(acc_clr),
        .y_out(y_out), .busy(core_busy), .lane_ops(lane_ops),
        .cnt_clear(cnt_clear), .cnt_en(1'b0), .cnt_cycles(c_cyc), .cnt_macs(c_macs),
        .cnt_gzero(c_gz), .cnt_grow(c_gr), .cnt_modesw(c_msw)
    );

    // ------------------------------------------------------- minimal counters
    // lane-ops issued (all passes) and lane-ops of BP lo (escalation) passes:
    // with the golden model's dense MAC count this gives energy/MAC on silicon.
    reg [31:0] cnt_lops, cnt_lops_lo;
    generate
        if (COUNTERS != 0) begin : g_cnt
            always @(posedge clk or negedge rstn) begin
                if (!rstn) begin
                    cnt_lops <= 32'd0; cnt_lops_lo <= 32'd0;
                end else if (cnt_clear) begin
                    cnt_lops <= 32'd0; cnt_lops_lo <= 32'd0;
                end else if (x_valid) begin
                    cnt_lops <= cnt_lops + {22'd0, lane_ops};
                    if (bp_phase == PH_LO) cnt_lops_lo <= cnt_lops_lo + {22'd0, lane_ops};
                end
            end
        end else begin : g_nocnt
            always @(posedge clk or negedge rstn) begin
                if (!rstn) begin
                    cnt_lops <= 32'd0; cnt_lops_lo <= 32'd0;
                end else begin
                    cnt_lops <= 32'd0; cnt_lops_lo <= 32'd0;
                end
            end
        end
    endgenerate

    // ------------------------------------------------------- post-processing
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

    // confidence feed (1-stage pipeline register cuts rq_q / iq_acc -> nrv_confidence critical path)
    wire        cf_valid_w = cfg_csrc ? iq_valid : rq_valid;
    wire [31:0] cf_data_w  = cfg_csrc ? iq_acc : {{24{rq_q[7]}}, rq_q};
    wire        cf_last_w  = cfg_csrc ? iq_last : (rq_tag[3:0] == (nout - 4'd1));
    reg         cf_valid_r, cf_last_r, cf_esc_r;
    reg  [31:0] cf_data_r;
    always @(posedge clk or negedge rstn) begin
        if (!rstn) begin
            cf_valid_r <= 1'b0;
            cf_last_r  <= 1'b0;
            cf_esc_r   <= 1'b0;
            cf_data_r  <= 32'd0;
        end else begin
            cf_valid_r <= cf_valid_w;
            cf_last_r  <= cf_last_w;
            cf_esc_r   <= cfg_esc & ~bp_on;
            if (cf_valid_w) cf_data_r <= cf_data_w;
        end
    end
    nrv_confidence #(.DEC_PIPE(1)) u_conf (
        .clk(clk), .rst_n(rstn),
        .cfg_we(pol_we), .cfg_addr(pol_addr), .cfg_wdata(pol_data),
        .threshold(c_thr), .budget(c_bud), .min_level(c_min), .esc_cost(c_cost),
        .in_valid(cf_valid_r), .in_data(cf_data_r), .in_last(cf_last_r), .esc_en(cf_esc_r),
        .dec_valid(dec_valid), .exit_flag(c_exit), .escalate(c_esc),
        .margin(c_margin), .top1_idx(c_t1i), .top1_val(c_t1), .top2_val(c_t2)
    );

    // ------------------------------------------------------- read port
    wire [7:0] status = {bp_on, bench_busy, core_w4, core_busy, c_esc, c_exit, done, post_busy};
    wire [7:0] decb   = {dec_ok, 1'b0, bp_phase, 2'b00, dec_code};
    wire [7:0] bpcfgb = {4'd0, bp_lvl_src, bp_skip_en, bp_auto, bp_full};
    wire [7:0] feat   = {3'd0, COUNTERS[0], DP_RESET[0], PIPE_RECOMB[0], BP[0], ADAPTIVE[0]};
    reg [31:0] rword;
    always @* begin
        case (ra[7:2])
            6'd0, 6'd1, 6'd2, 6'd3, 6'd4, 6'd5, 6'd6, 6'd7:
                     rword = y_out[32*ra[4:2] +: 32];
            6'd8:    rword = {out8[3], out8[2], out8[1], out8[0]};
            6'd9:    rword = {out8[7], out8[6], out8[5], out8[4]};
            6'd10:   rword = {6'd0, elvl_s1, bpcfgb, decb, status};
            6'd11:   rword = c_margin;
            6'd12:   rword = {16'd0, c_t1i};
            6'd13:   rword = c_t1;
            6'd14:   rword = c_t2;
            6'd15:   rword = c_bud;
            6'd16:   rword = cnt_lops;
            6'd17:   rword = cnt_lops_lo;
            6'd18:   rword = {cnt_d_skip, cnt_d_acc, cnt_d_esc, cnt_d_exit};
            6'd19:   rword = {lvl_used, e_level};
            6'd20:   rword = {16'd0, skip_level};
            6'd21:   rword = 32'h5456_524E;              // bytes 'N','R','V','T'
            6'd22:   rword = {8'h21, feat, N[7:0], NC[7:0]};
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
    wire pin_exit = bp_on ? (dec_ok & (dec_code == D_EXIT)) : c_exit;
    wire pin_esc  = bp_on ? (dec_ok & (dec_code == D_ESC))  : c_esc;
    assign uio_out = {pin_esc, pin_exit, done,
                      (post_busy | dec_pend | core_busy | bench_busy | in_cmd), 4'b0000};
    assign uio_oe  = 8'hF0;

    /* verilator lint_off UNUSEDSIGNAL */
    wire _unused = &{1'b0, ena, pbuf[7:0], uio_in[7:4], rq_tag[7:4],
                     c_thr, c_cost};
    /* verilator lint_on UNUSEDSIGNAL */
endmodule

`default_nettype wire
