// =============================================================================
// Module Name:   nrv_vmm_axil
// Subsystem:     NeuralRV NPU v2 - confidence/energy-adaptive VMM accelerator
// Purpose:       AXI4-Lite memory-mapped wrapper around nrv_vmm_core with
//                local weight (WMEM) and activation (XMEM) SRAMs, a tile
//                sequencer, per-channel bit-exact requantization, the
//                confidence/energy-budget unit, optional automatic hardware
//                escalation (cheap W4A8 / reduced-width pass -> W8A8 pass) and
//                activity counters for energy accounting.
//                Full register map: rtl/npu_v2/README.md.
//
// Address window (byte offsets, MEMWIN = max(1 KB, WMEM_BYTES, XMEM_BYTES)):
//   [0      , MEMWIN)   registers (only offsets 0x000-0x3FF decoded)
//   [MEMWIN , 2MEMWIN)  WMEM  (32-bit access, byte strobes honoured)
//   [2MEMWIN, 3MEMWIN)  XMEM
//   [3MEMWIN, 4MEMWIN)  reserved (reads 0)
//   Default 1 KB memories -> 4 KB window (fits one SoC crossbar slot).
//
// Memory layouts (word = N bytes):
//   XMEM word (XBASE + kt)              : x[kt*N + j] in byte j
//   WMEM word (WBASE + kt*N + r)        : W8A8: W[r][kt*N + j] in byte j
//                                         W4A8: pack(W[2r][k], W[2r+1][k]) in byte j
// Sequencer (per pass): for kt in 0..KT-1 { read x word; if zero-skip and all
//   bytes == x_zp -> skip the whole tile (no weight reads); else read the
//   enabled weight rows only, then issue x to the core }. Then (CTRL.POST)
//   requantize NOUT outputs and run the confidence unit on them. If
//   CTRL.AUTO_ESC and the policy says "escalate", a second pass B in W8A8 is
//   run automatically with WBASE_B / ROW_EN_B / NOUT_B / POFF_B (legacy v2.0
//   cascade: full recompute).
// v2.1 BIT-PLANE job (CTRL.BP, CONTRACTS.md s.5, partial-sum reuse):
//   C = NOUT_A outputs (<= PD = max(2N, MAXOUT)) in T = ceil(C/2N) output
//   tiles of 2N channels (rows auto-masked for the last tile).
//   0. SKIP_EN and level < SKIP_LEVEL -> decision SKIP, nothing computed.
//   1. cheap pass, every tile: hi plane at WBASE_A (+ t*KT*N words), products
//      x16, requant (same M0/shift as the INT8 layer, index c + POFF_A),
//      accumulator -> ACCRAM[c], OUT8[c], value -> confidence (last = C-1).
//   2. EXIT (margin >= THRESH) | ESCALATE (BP_FULL, or AUTO_ESC and
//      level >= MIN_LEVEL) | ACCEPT_CHEAP.
//   3. ESCALATE: lo plane at WBASE_B, accumulated ON TOP of the kept hi
//      partial sums: T == 1 -> in the core accumulators (no clear);
//      T > 1  -> core cleared per tile and ACCRAM[c] added at post-processing.
//      Result == exact W8A8 layer; requant + confidence again (final top-1).
//   level = CTRL.LVL_SRC ? energy_level_in : ENERGY_LEVEL register.
// SRAM accesses from AXI are stalled while the sequencer is busy.
// Register writes ignore WSTRB (full-word); memory writes honour WSTRB.
// Clocking: FPGA = clock enables only. `NRV_ASIC: ICG cells gate the
//   parameter/config register bank (enabled by register writes), the
//   activity counters (CNT_OFF / idle), the core row/control/counter banks,
//   the requantizer and the confidence unit (idle).
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module nrv_vmm_axil #(
    parameter integer N           = 4,      // 4, 8 or 16 (power of two)
    parameter integer WMEM_BYTES  = 1024,   // power of two, >= 4*N
    parameter integer XMEM_BYTES  = 1024,   // power of two, >= 4*N
    parameter integer MAXOUT      = 16,     // BP layer outputs (power of two, <= 32)
    parameter integer COUNTERS    = 1,      // activity counters (core + wrapper)
    parameter integer PIPE_RECOMB = 1,      // core pipeline stage before recombination
    parameter integer DP_RESET    = 0       // 1 = reset every datapath register (v2.0)
) (
    input  wire        clk,
    input  wire        rst_n,
    // AXI4-Lite slave
    input  wire [31:0] s_axil_awaddr,
    input  wire        s_axil_awvalid,
    output wire        s_axil_awready,
    input  wire [31:0] s_axil_wdata,
    input  wire [3:0]  s_axil_wstrb,
    input  wire        s_axil_wvalid,
    output wire        s_axil_wready,
    output wire [1:0]  s_axil_bresp,
    output reg         s_axil_bvalid,
    input  wire        s_axil_bready,
    input  wire [31:0] s_axil_araddr,
    input  wire        s_axil_arvalid,
    output wire        s_axil_arready,
    output reg  [31:0] s_axil_rdata,
    output wire [1:0]  s_axil_rresp,
    output reg         s_axil_rvalid,
    input  wire        s_axil_rready,
    output wire        irq,
    // energy level from an external comparator / ADC block (synchronous to
    // clk; used when CTRL.LVL_SRC = 1). Tie to 0 if unused.
    input  wire [15:0] energy_level_in
);
    // -------------------------------------------------------------------------
    // Derived parameters
    // -------------------------------------------------------------------------
    localparam integer NC     = 2 * N;                    // max channels / pass
    localparam integer CW     = $clog2(NC);
    localparam integer PD     = (MAXOUT > NC) ? MAXOUT : NC;   // table / BP depth
    localparam integer PW     = $clog2(PD);
    localparam integer LN     = $clog2(N);
    localparam integer WDEPTH = WMEM_BYTES / N;
    localparam integer XDEPTH = XMEM_BYTES / N;
    localparam integer WAW    = $clog2(WDEPTH);
    localparam integer XAW    = $clog2(XDEPTH);
    localparam integer MW0    = (WMEM_BYTES > XMEM_BYTES) ? WMEM_BYTES : XMEM_BYTES;
    localparam integer MEMWIN = (MW0 > 1024) ? MW0 : 1024;
    localparam integer RB     = $clog2(MEMWIN);
    localparam integer SUBW   = (N > 4) ? (LN - 2) : 1;   // sub-word select width

    localparam [5:0]  NC6    = NC[5:0];
    localparam [5:0]  PD6    = PD[5:0];
    localparam [31:0] ID_VALUE = 32'h4E52_5632;           // "NRV2"
    localparam [31:0] FEATURES = {8'h21, 2'b00, PD6, 12'd0,
                                  (DP_RESET != 0) ? 1'b1 : 1'b0, (COUNTERS != 0) ? 1'b1 : 1'b0,
                                  (PIPE_RECOMB != 0) ? 1'b1 : 1'b0, 1'b1};
    localparam [1:0]  D_EXIT = 2'd0, D_ESC = 2'd1, D_ACCEPT = 2'd2, D_SKIP = 2'd3;

    // -------------------------------------------------------------------------
    // Configuration registers
    // -------------------------------------------------------------------------
    reg         c_mode_w4, c_clear, c_zskip, c_auto, c_src, c_irqen, c_post;
    reg         c_bp, c_bpfull, c_skipen, c_lvlsrc, c_cntoff;
    reg [N-1:0] r_rowen_a, r_rowen_b;
    reg [15:0]  r_kt;
    reg [15:0]  r_wbase_a, r_wbase_b, r_xbase;
    reg [5:0]   r_nout_a, r_nout_b;
    reg [PW-1:0] r_poff_a, r_poff_b;
    reg [7:0]   r_xzp, r_yzp, r_amin, r_amax;
    reg [15:0]  r_energy, r_skiplvl;
    reg [31:0]  t_bias  [0:PD-1];
    reg [31:0]  t_m0    [0:PD-1];
    reg [5:0]   t_shift [0:PD-1];
    reg [7:0]   t_out8  [0:PD-1];
    reg [31:0]  accram  [0:PD-1];     // BP: per-output partial sums / final acc

    // status
    reg         st_done, st_escalated;
    reg [1:0]   dec_code;
    reg         dec_valid;

    // -------------------------------------------------------------------------
    // AXI4-Lite handshake
    // -------------------------------------------------------------------------
    localparam [3:0] S_IDLE = 4'd0, S_XRD = 4'd1, S_XCHK = 4'd2, S_WRD = 4'd3, S_WLAST = 4'd4,
                     S_XGO = 4'd5, S_DRAIN = 4'd6, S_POST = 4'd7, S_PWAIT = 4'd8, S_DONE = 4'd9;
    reg [3:0] state;
    wire seq_idle = (state == S_IDLE);

    wire [1:0] aw_region = s_axil_awaddr[RB+1:RB];
    wire [1:0] ar_region = s_axil_araddr[RB+1:RB];
    wire aw_is_mem = (aw_region == 2'd1) || (aw_region == 2'd2);
    wire ar_is_mem = (ar_region == 2'd1) || (ar_region == 2'd2);

    wire wr_fire = s_axil_awvalid & s_axil_wvalid & ~s_axil_bvalid & (~aw_is_mem | seq_idle);
    reg  rd_pend;
    reg  [31:0] rd_addr;
    wire rd_fire = s_axil_arvalid & ~s_axil_rvalid & ~rd_pend & (~ar_is_mem | seq_idle);

    assign s_axil_awready = wr_fire;
    assign s_axil_wready  = wr_fire;
    assign s_axil_arready = rd_fire;
    assign s_axil_bresp   = 2'b00;
    assign s_axil_rresp   = 2'b00;

    wire [7:0] aw_idx = s_axil_awaddr[9:2];
    // SYNCASYNCNET waivers (wr_reg, core_busy): under NRV_ASIC these nets also
    // drive ICG enables, which Verilator models as latches (intentional).
    /* verilator lint_off SYNCASYNCNET */
    wire       wr_reg = wr_fire && (aw_region == 2'd0);
    /* verilator lint_on SYNCASYNCNET */
    wire       start_req = wr_reg && (aw_idx == 8'h02) && s_axil_wdata[0] && seq_idle;
    wire       cnt_clear = wr_reg && (aw_idx == 8'h02) && s_axil_wdata[8];

    // effective energy level (register or external port)
    wire [15:0] lvl = c_lvlsrc ? energy_level_in : r_energy;

    // -------------------------------------------------------------------------
    // Local SRAMs
    // -------------------------------------------------------------------------
    wire [SUBW-1:0] aw_sub;
    wire [SUBW-1:0] ar_sub;
    generate
        if (N > 4) begin : g_sub
            assign aw_sub = s_axil_awaddr[LN-1:2];
            assign ar_sub = s_axil_araddr[LN-1:2];
        end else begin : g_nosub
            assign aw_sub = 1'b0;
            assign ar_sub = 1'b0;
        end
    endgenerate
    reg  [N-1:0]   axi_be;
    integer bi;
    always @* begin
        axi_be = {N{1'b0}};
        for (bi = 0; bi < N; bi = bi + 1)
            if ((N <= 4) || ((bi / 4) == {{(32-SUBW){1'b0}}, aw_sub})) axi_be[bi] = s_axil_wstrb[bi % 4];
    end
    wire [N*8-1:0] axi_wd = {(N/4){s_axil_wdata}};

    wire [WAW-1:0] aw_wword = s_axil_awaddr[LN +: WAW];
    wire [XAW-1:0] aw_xword = s_axil_awaddr[LN +: XAW];
    wire           ar_wmem  = rd_fire && (ar_region == 2'd1);
    wire           ar_xmem  = rd_fire && (ar_region == 2'd2);

    wire           sq_wre, sq_xre;
    wire [WAW-1:0] sq_waddr;
    wire [XAW-1:0] sq_xaddr;

    wire [N*8-1:0] w_rdata, x_rdata;
    nrv_sram_bw #(.DEPTH(WDEPTH), .NBYTES(N), .AW(WAW)) u_wmem (
        .clk(clk), .we((wr_fire && aw_region == 2'd1) ? axi_be : {N{1'b0}}),
        .waddr(aw_wword), .wdata(axi_wd),
        .re(sq_wre | ar_wmem), .raddr(ar_wmem ? s_axil_araddr[LN +: WAW] : sq_waddr),
        .rdata(w_rdata));
    nrv_sram_bw #(.DEPTH(XDEPTH), .NBYTES(N), .AW(XAW)) u_xmem (
        .clk(clk), .we((wr_fire && aw_region == 2'd2) ? axi_be : {N{1'b0}}),
        .waddr(aw_xword), .wdata(axi_wd),
        .re(sq_xre | ar_xmem), .raddr(ar_xmem ? s_axil_araddr[LN +: XAW] : sq_xaddr),
        .rdata(x_rdata));

    // -------------------------------------------------------------------------
    // Core
    // -------------------------------------------------------------------------
    reg            cur_mode;
    reg [N-1:0]    cur_rowen;
    reg [15:0]     cur_wbase;
    reg [5:0]      cur_nout;
    reg [CW-1:0]   cur_poff;
    reg            pass_b;
    reg            core_clr;
    reg            wwe_d;
    reg [3:0]      wrow_d;
    // bit-plane job state
    reg            bp, bp_lo, bp_multi, last_bp;
    reg [5:0]      bp_c;          // outputs of the BP layer
    reg [5:0]      tcb;           // first channel of the current output tile
    reg [5:0]      last_ch;       // channel index that closes the confidence vector
    wire           core_xv = (state == S_XGO);
    wire [2*N*32-1:0] y_out;
    /* verilator lint_off SYNCASYNCNET */
    wire           core_busy;
    /* verilator lint_on SYNCASYNCNET */
    wire [9:0]     core_lops;
    wire [31:0]    cc_cyc, cc_mac, cc_gz, cc_gr, cc_ms;
    reg  [N-1:0]   core_wbe;

    nrv_vmm_core #(.N(N), .ADAPTIVE(1), .COUNTERS(COUNTERS), .PIPE_RECOMB(PIPE_RECOMB),
                   .DP_RESET(DP_RESET)) u_core (
        .clk(clk), .rst_n(rst_n), .mode_w4(cur_mode), .bp_hi(bp & ~bp_lo), .zskip_en(c_zskip),
        .row_en(cur_rowen), .x_zp(r_xzp), .w_we(wwe_d), .w_row(wrow_d), .w_data(w_rdata), .w_be(core_wbe),
        .x_valid(core_xv), .x_data(x_rdata), .acc_clear(core_clr),
        .y_out(y_out), .busy(core_busy), .lane_ops(core_lops), .cnt_clear(cnt_clear), .cnt_en(~c_cntoff),
        .cnt_cycles(cc_cyc), .cnt_macs(cc_mac), .cnt_gzero(cc_gz), .cnt_grow(cc_gr), .cnt_modesw(cc_ms));

    // -------------------------------------------------------------------------
    // Requantizer (tag = {acc32, channel})
    // -------------------------------------------------------------------------
    reg  [CW-1:0]  pc;            // post-processing channel counter (within the pass/tile)
    wire [5:0]     pc6   = {{(6-CW){1'b0}}, pc};
    wire [5:0]     gch6  = bp ? (tcb + pc6) : pc6;               // global channel
    wire [PW-1:0]  gch   = gch6[PW-1:0];
    wire [CW-1:0]  lidx  = pc + cur_poff;                       // legacy: mod 2N
    wire [PW-1:0]  bidx  = gch + r_poff_a;                       // BP: mod PD
    wire [PW-1:0]  pidx  = bp ? bidx : {{(PW-CW){1'b0}}, lidx};
    wire           addram = bp & bp_lo & bp_multi;
    wire           rq_iv = (state == S_POST);
    wire [31:0]    rq_acc = y_out[32*pc +: 32] + (addram ? accram[gch] : 32'd0);
    wire           rq_ov;
    wire [7:0]     rq_q;
    wire [32+PW-1:0] rq_tag;
    nrv_requant #(.TAGW(32 + PW), .DP_RESET(DP_RESET)) u_rq (
        .clk(clk), .rst_n(rst_n), .in_valid(rq_iv), .in_acc(rq_acc),
        .in_bias(t_bias[pidx]), .in_m0(t_m0[pidx]), .in_shift(t_shift[pidx]),
        .in_yzp(r_yzp), .in_min(r_amin), .in_max(r_amax), .in_tag({rq_acc, gch}),
        .out_valid(rq_ov), .out_q(rq_q), .out_tag(rq_tag));
    wire [PW-1:0] rq_ch = rq_tag[PW-1:0];
    wire [5:0]    rq_ch6 = {{(6-PW){1'b0}}, rq_ch};

    // BP accumulator RAM (no reset: datapath memory; zero power-on for sim/FPGA)
    integer ai;
    initial begin
        for (ai = 0; ai < PD; ai = ai + 1) accram[ai] = 32'd0;
    end
    always @(posedge clk) begin
        if (rq_iv && bp) accram[gch] <= rq_acc;
    end

    // -------------------------------------------------------------------------
    // Confidence unit
    // -------------------------------------------------------------------------
    wire push_w  = wr_reg && seq_idle && ((aw_idx == 8'h18) || (aw_idx == 8'h19));
    wire cf_iv   = seq_idle ? push_w : rq_ov;
    wire [31:0] cf_d = seq_idle ? s_axil_wdata :
                       (c_src ? rq_tag[32+PW-1:PW] : {{24{rq_q[7]}}, rq_q});
    wire cf_last = seq_idle ? (aw_idx == 8'h19) : (rq_ch6 == last_ch);
    wire cf_esc_en = seq_idle ? 1'b1 : (~pass_b & ~bp);   // BP: policy decided below
    wire cf_cfg_we = wr_reg && (aw_idx[7:2] == 6'b000100);   // 0x040-0x04C
    wire [31:0] cf_thr, cf_bud, cf_min, cf_cost, cf_margin, cf_t1, cf_t2;
    wire        cf_dv, cf_exit, cf_esc;
    wire [15:0] cf_idx;
    nrv_confidence u_conf (
        .clk(clk), .rst_n(rst_n), .cfg_we(cf_cfg_we), .cfg_addr(aw_idx[1:0]), .cfg_wdata(s_axil_wdata),
        .threshold(cf_thr), .budget(cf_bud), .min_level(cf_min), .esc_cost(cf_cost),
        .in_valid(cf_iv), .in_data(cf_d), .in_last(cf_last), .esc_en(cf_esc_en),
        .dec_valid(cf_dv), .exit_flag(cf_exit), .escalate(cf_esc), .margin(cf_margin),
        .top1_idx(cf_idx), .top1_val(cf_t1), .top2_val(cf_t2));

    // -------------------------------------------------------------------------
    // BP policy + tile helpers
    // -------------------------------------------------------------------------
    wire [5:0] nout_a_eff = (r_nout_a > NC6) ? NC6 : r_nout_a;
    wire [5:0] nout_b_eff = (r_nout_b > NC6) ? NC6 : r_nout_b;
    wire [5:0] bpc_req    = (r_nout_a > PD6) ? PD6 : r_nout_a;     // BP outputs
    // SKIP is evaluated in the START cycle with the CTRL bits being written
    wire [15:0] lvl_start = s_axil_wdata[12] ? energy_level_in : r_energy;
    wire       skip_now   = s_axil_wdata[11] && (lvl_start < r_skiplvl);
    // decision at the end of the cheap pass (cf_exit valid with cf_dv)
    wire [1:0] bp_code    = c_bpfull ? D_ESC :
                            cf_exit  ? D_EXIT :
                            (c_auto && ({16'd0, lvl} >= cf_min)) ? D_ESC : D_ACCEPT;
    wire       bp_decide  = (state == S_PWAIT) && cf_dv && bp && !bp_lo;
    wire       bp_skip_ev = start_req && s_axil_wdata[9] && (bpc_req != 6'd0) && skip_now;

    function [5:0] f_tnt;            // channels in the tile starting at base
        input [5:0] c, base;
        reg   [5:0] rem;
        begin
            rem   = c - base;
            f_tnt = (rem > NC6) ? NC6 : rem;
        end
    endfunction
    function [N-1:0] f_rmask;        // rows needed for nt channels (2 per row)
        input [5:0] nt;
        integer fi;
        begin
            for (fi = 0; fi < N; fi = fi + 1)
                f_rmask[fi] = ((2 * fi) < nt);
        end
    endfunction
    wire [5:0] tcb_next   = tcb + NC6;
    wire       more_tiles = bp && (tcb_next < bp_c);

    // -------------------------------------------------------------------------
    // Sequencer
    // -------------------------------------------------------------------------
    reg [15:0]  kt;
    reg [N-1:0] rows_left;
    wire [15:0] kt_next = kt + 16'd1;

    // lowest set bit of rows_left
    reg [3:0]   prow;
    integer pi;
    always @* begin
        prow = 4'd0;
        for (pi = N - 1; pi >= 0; pi = pi - 1)
            if (rows_left[pi]) prow = pi[3:0];
    end
    wire [N-1:0] rows_after = rows_left & ~({{(N-1){1'b0}}, 1'b1} << prow);

    integer oi;
    // weight-operand isolation: with zero-skip on, do not load weights into
    // lanes whose activation in the current chunk equals x_zp
    reg allzero;
    integer bz;
    always @* begin
        for (bz = 0; bz < N; bz = bz + 1)
            core_wbe[bz] = ~(c_zskip & (x_rdata[8*bz +: 8] == r_xzp));
    end
    integer zi;
    always @* begin
        allzero = 1'b1;
        for (zi = 0; zi < N; zi = zi + 1)
            if (x_rdata[8*zi +: 8] != r_xzp) allzero = 1'b0;
    end

    wire [15:0] wrow_addr = cur_wbase + (kt << LN) + {12'd0, prow};
    wire        xgo_more  = (state == S_XGO) && (kt_next != r_kt);
    wire        tskip_now = (state == S_XCHK) && ((c_zskip && allzero) || (cur_rowen == {N{1'b0}}));
    assign sq_xre   = (state == S_XRD) | xgo_more;
    assign sq_xaddr = r_xbase[XAW-1:0] + ((state == S_XGO) ? kt_next[XAW-1:0] : kt[XAW-1:0]);
    assign sq_wre   = (state == S_WRD);
    assign sq_waddr = wrow_addr[WAW-1:0];
    wire [5:0]  tnt0 = f_tnt(bpc_req, 6'd0);
    wire [5:0]  tntn = f_tnt(bp_c, tcb_next);
    wire [5:0]  tntb = f_tnt(bp_c, 6'd0);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= S_IDLE; kt <= 16'd0; rows_left <= {N{1'b0}};
            cur_mode <= 1'b0; cur_rowen <= {N{1'b1}}; cur_wbase <= 16'd0; cur_nout <= 6'd0;
            cur_poff <= {CW{1'b0}}; pass_b <= 1'b0; core_clr <= 1'b0;
            wwe_d <= 1'b0; wrow_d <= 4'd0; pc <= {CW{1'b0}};
            for (oi = 0; oi < PD; oi = oi + 1) t_out8[oi] <= 8'd0;
            st_done <= 1'b0; st_escalated <= 1'b0;
            bp <= 1'b0; bp_lo <= 1'b0; bp_multi <= 1'b0; last_bp <= 1'b0;
            bp_c <= 6'd0; tcb <= 6'd0; last_ch <= 6'd0;
            dec_code <= D_EXIT; dec_valid <= 1'b0;
        end else begin
            core_clr <= 1'b0;
            wwe_d    <= sq_wre;
            // STATUS.done write-1-to-clear
            if (wr_reg && aw_idx == 8'h03 && s_axil_wdata[1]) st_done <= 1'b0;
            if (rq_ov) t_out8[rq_ch] <= rq_q;

            case (state)
                S_IDLE: if (start_req) begin
                    st_done      <= 1'b0;
                    st_escalated <= 1'b0;
                    pass_b       <= 1'b0;
                    kt           <= 16'd0;
                    last_bp      <= s_axil_wdata[9];
                    bp_lo        <= 1'b0;
                    if (s_axil_wdata[9]) begin
                        // ---------------- bit-plane job: cheap (hi-plane) pass
                        bp        <= 1'b1;
                        bp_c      <= bpc_req;
                        bp_multi  <= (bpc_req > NC6);
                        last_ch   <= bpc_req - 6'd1;
                        tcb       <= 6'd0;
                        cur_mode  <= 1'b1;
                        cur_wbase <= r_wbase_a;
                        cur_nout  <= tnt0;
                        cur_rowen <= f_rmask(tnt0);
                        dec_valid <= 1'b0;
                        if (bpc_req == 6'd0) begin
                            state <= S_DONE;                       // nothing to do
                        end else if (skip_now) begin
                            dec_code  <= D_SKIP;
                            dec_valid <= 1'b1;
                            state     <= S_DONE;
                        end else begin
                            core_clr <= 1'b1;
                            state    <= (r_kt == 16'd0) ? S_DRAIN : S_XRD;
                        end
                    end else begin
                        // ---------------- legacy job (pass A)
                        bp        <= 1'b0;
                        cur_mode  <= s_axil_wdata[2];
                        cur_rowen <= r_rowen_a;
                        cur_wbase <= r_wbase_a;
                        cur_nout  <= nout_a_eff;
                        cur_poff  <= r_poff_a[CW-1:0];
                        last_ch   <= nout_a_eff - 6'd1;
                        core_clr  <= s_axil_wdata[1];
                        state     <= (r_kt == 16'd0) ? S_DRAIN : S_XRD;
                    end
                end
                S_XRD: state <= S_XCHK;
                S_XCHK: begin
                    if (tskip_now) begin
                        if (kt_next == r_kt) state <= S_DRAIN;
                        else begin kt <= kt_next; state <= S_XRD; end
                    end else begin
                        rows_left <= cur_rowen;
                        state     <= S_WRD;
                    end
                end
                S_WRD: begin
                    wrow_d    <= prow;
                    rows_left <= rows_after;
                    if (rows_after == {N{1'b0}}) state <= S_WLAST;
                end
                S_WLAST: state <= S_XGO;
                S_XGO: begin
                    if (kt_next == r_kt) state <= S_DRAIN;
                    else begin
                        kt    <= kt_next;
                        state <= S_XCHK;
                    end
                end
                S_DRAIN: if (!core_busy && !core_clr) begin
                    pc <= {CW{1'b0}};
                    if (bp || (c_post && cur_nout != 6'd0)) state <= S_POST;
                    else                                    state <= S_DONE;
                end
                S_POST: begin
                    if (pc6 == cur_nout - 6'd1) begin
                        if (more_tiles) begin
                            // next output tile of the same BP pass
                            tcb       <= tcb_next;
                            cur_wbase <= cur_wbase + (r_kt << LN);
                            cur_nout  <= tntn;
                            cur_rowen <= f_rmask(tntn);
                            core_clr  <= 1'b1;
                            kt        <= 16'd0;
                            state     <= (r_kt == 16'd0) ? S_DRAIN : S_XRD;
                        end else begin
                            state <= S_PWAIT;
                        end
                    end else pc <= pc + {{(CW-1){1'b0}}, 1'b1};
                end
                S_PWAIT: if (cf_dv) begin
                    if (bp) begin
                        if (!bp_lo) begin
                            dec_code  <= bp_code;
                            dec_valid <= 1'b1;
                        end
                        if (!bp_lo && bp_code == D_ESC) begin
                            // escalation: lo plane on top of the kept partial sums
                            bp_lo        <= 1'b1;
                            st_escalated <= 1'b1;
                            tcb          <= 6'd0;
                            cur_wbase    <= r_wbase_b;
                            cur_nout     <= tntb;
                            cur_rowen    <= f_rmask(tntb);
                            core_clr     <= bp_multi;        // T == 1: keep acc in the core
                            kt           <= 16'd0;
                            state        <= (r_kt == 16'd0) ? S_DRAIN : S_XRD;
                        end else begin
                            state <= S_DONE;
                        end
                    end else if (cf_esc && c_auto && !pass_b) begin
                        pass_b       <= 1'b1;
                        st_escalated <= 1'b1;
                        cur_mode     <= 1'b0;            // escalate to full W8A8
                        cur_rowen    <= r_rowen_b;
                        cur_wbase    <= r_wbase_b;
                        cur_nout     <= nout_b_eff;
                        cur_poff     <= r_poff_b[CW-1:0];
                        last_ch      <= nout_b_eff - 6'd1;
                        core_clr     <= 1'b1;
                        kt           <= 16'd0;
                        state        <= (r_kt == 16'd0) ? S_DRAIN : S_XRD;
                    end else begin
                        state <= S_DONE;
                    end
                end
                S_DONE: begin
                    st_done <= 1'b1;
                    state   <= S_IDLE;
                end
                default: state <= S_IDLE;
            endcase
        end
    end

    assign irq = st_done & c_irqen;

    // -------------------------------------------------------------------------
    // Activity counters (wrapper level). COUNTERS=0 removes them (read 0).
    // -------------------------------------------------------------------------
    wire [31:0] k_cycles, k_wreads, k_xreads, k_tskip, k_escal, k_dec;
    wire [31:0] k_mhi, k_mlo, k_besc, k_bexit, k_bacc, k_bskip;
    generate
        if (COUNTERS != 0) begin : g_kcnt
            reg [31:0] q_cycles, q_wreads, q_xreads, q_tskip, q_escal, q_dec;
            reg [31:0] q_mhi, q_mlo, q_besc, q_bexit, q_bacc, q_bskip;
            wire [31:0] lops2 = {21'd0, core_lops, 1'b0};    // 2 x 4-bit MACs per lane-op
            wire kclk;
`ifdef NRV_ASIC
            nrv_icg u_icg_k (.clk(clk), .en(cnt_clear | (~c_cntoff & (~seq_idle | cf_dv | start_req))),
                             .test_en(1'b0), .gclk(kclk));
`else
            assign kclk = clk;
`endif
            always @(posedge kclk or negedge rst_n) begin
                if (!rst_n) begin
                    q_cycles <= 32'd0; q_wreads <= 32'd0; q_xreads <= 32'd0; q_tskip <= 32'd0;
                    q_escal <= 32'd0; q_dec <= 32'd0;
                    q_mhi <= 32'd0; q_mlo <= 32'd0; q_besc <= 32'd0; q_bexit <= 32'd0;
                    q_bacc <= 32'd0; q_bskip <= 32'd0;
                end else if (cnt_clear) begin
                    q_cycles <= 32'd0; q_wreads <= 32'd0; q_xreads <= 32'd0; q_tskip <= 32'd0;
                    q_escal <= 32'd0; q_dec <= 32'd0;
                    q_mhi <= 32'd0; q_mlo <= 32'd0; q_besc <= 32'd0; q_bexit <= 32'd0;
                    q_bacc <= 32'd0; q_bskip <= 32'd0;
                end else begin
                  // the SKIP event happens in the START cycle: use the CNT_OFF bit being written
                  if (bp_skip_ev && !s_axil_wdata[13]) q_bskip <= q_bskip + 32'd1;
                  if (!c_cntoff) begin
                    if (!seq_idle)  q_cycles <= q_cycles + 32'd1;
                    if (sq_xre)     q_xreads <= q_xreads + 32'd1;
                    if (sq_wre)     q_wreads <= q_wreads + 32'd1;
                    if (tskip_now)  q_tskip  <= q_tskip + 32'd1;
                    if (cf_dv) begin
                        q_dec <= q_dec + 32'd1;
                        if (cf_esc) q_escal <= q_escal + 32'd1;
                    end
                    if (core_xv && bp && !bp_lo) q_mhi <= q_mhi + lops2;
                    if (core_xv && bp &&  bp_lo) q_mlo <= q_mlo + lops2;
                    if (bp_decide) begin
                        if (bp_code == D_ESC)    q_besc  <= q_besc + 32'd1;
                        if (bp_code == D_EXIT)   q_bexit <= q_bexit + 32'd1;
                        if (bp_code == D_ACCEPT) q_bacc  <= q_bacc + 32'd1;
                    end
                  end
                end
            end
            assign k_cycles = q_cycles; assign k_wreads = q_wreads; assign k_xreads = q_xreads;
            assign k_tskip = q_tskip;   assign k_escal = q_escal;   assign k_dec = q_dec;
            assign k_mhi = q_mhi;       assign k_mlo = q_mlo;       assign k_besc = q_besc;
            assign k_bexit = q_bexit;   assign k_bacc = q_bacc;     assign k_bskip = q_bskip;
        end else begin : g_nokcnt
            assign k_cycles = 32'd0; assign k_wreads = 32'd0; assign k_xreads = 32'd0;
            assign k_tskip = 32'd0;  assign k_escal = 32'd0;  assign k_dec = 32'd0;
            assign k_mhi = 32'd0;    assign k_mlo = 32'd0;    assign k_besc = 32'd0;
            assign k_bexit = 32'd0;  assign k_bacc = 32'd0;   assign k_bskip = 32'd0;
            /* verilator lint_off UNUSEDSIGNAL */
            wire unused_k = &{1'b0, core_lops, bp_decide, bp_skip_ev, tskip_now, cf_esc};
            /* verilator lint_on UNUSEDSIGNAL */
        end
    endgenerate

    // -------------------------------------------------------------------------
    // Register writes (parameter/config bank: ICG-gated by writes under ASIC)
    // -------------------------------------------------------------------------
    wire gclk_cfg;
`ifdef NRV_ASIC
    nrv_icg u_icg_cfg (.clk(clk), .en(wr_reg), .test_en(1'b0), .gclk(gclk_cfg));
`else
    assign gclk_cfg = clk;
`endif
    integer ti;
    always @(posedge gclk_cfg or negedge rst_n) begin
        if (!rst_n) begin
            c_mode_w4 <= 1'b0; c_clear <= 1'b0; c_zskip <= 1'b0; c_auto <= 1'b0;
            c_src <= 1'b0; c_irqen <= 1'b0; c_post <= 1'b0;
            c_bp <= 1'b0; c_bpfull <= 1'b0; c_skipen <= 1'b0; c_lvlsrc <= 1'b0; c_cntoff <= 1'b0;
            r_rowen_a <= {N{1'b1}}; r_rowen_b <= {N{1'b1}};
            r_kt <= 16'd0; r_wbase_a <= 16'd0; r_wbase_b <= 16'd0; r_xbase <= 16'd0;
            r_nout_a <= N[5:0]; r_nout_b <= N[5:0];
            r_poff_a <= {PW{1'b0}}; r_poff_b <= {PW{1'b0}};
            r_xzp <= 8'd0; r_yzp <= 8'd0; r_amin <= 8'h80; r_amax <= 8'h7F;
            r_energy <= 16'd0; r_skiplvl <= 16'd0;
            for (ti = 0; ti < PD; ti = ti + 1) begin
                t_bias[ti] <= 32'd0; t_m0[ti] <= 32'h4000_0000; t_shift[ti] <= 6'd0;
            end
        end else if (wr_reg) begin
            if (aw_idx[7:6] == 2'b00) begin
                case (aw_idx[5:0])
                    6'h02: begin
                        c_clear <= s_axil_wdata[1]; c_mode_w4 <= s_axil_wdata[2];
                        c_zskip <= s_axil_wdata[3]; c_auto <= s_axil_wdata[4];
                        c_src <= s_axil_wdata[5]; c_irqen <= s_axil_wdata[6]; c_post <= s_axil_wdata[7];
                        c_bp <= s_axil_wdata[9]; c_bpfull <= s_axil_wdata[10];
                        c_skipen <= s_axil_wdata[11]; c_lvlsrc <= s_axil_wdata[12];
                        c_cntoff <= s_axil_wdata[13];
                    end
                    6'h04: r_rowen_a <= s_axil_wdata[N-1:0];
                    6'h05: r_kt      <= s_axil_wdata[15:0];
                    6'h06: r_wbase_a <= s_axil_wdata[15:0];
                    6'h07: r_wbase_b <= s_axil_wdata[15:0];
                    6'h08: r_xbase   <= s_axil_wdata[15:0];
                    6'h09: r_nout_a  <= s_axil_wdata[5:0];
                    6'h0A: r_xzp     <= s_axil_wdata[7:0];
                    6'h0B: r_yzp     <= s_axil_wdata[7:0];
                    6'h0C: r_amin    <= s_axil_wdata[7:0];
                    6'h0D: r_amax    <= s_axil_wdata[7:0];
                    6'h0E: r_rowen_b <= s_axil_wdata[N-1:0];
                    6'h0F: r_nout_b  <= s_axil_wdata[5:0];
                    6'h1A: r_poff_a  <= s_axil_wdata[PW-1:0];
                    6'h1B: r_poff_b  <= s_axil_wdata[PW-1:0];
                    6'h1C: r_energy  <= s_axil_wdata[15:0];
                    6'h1D: r_skiplvl <= s_axil_wdata[15:0];
                    default: ;
                endcase
            end
            if (aw_idx[7:5] == 3'b100 && {1'b0, aw_idx[4:0]} < PD6) t_bias[aw_idx[PW-1:0]]  <= s_axil_wdata;
            if (aw_idx[7:5] == 3'b101 && {1'b0, aw_idx[4:0]} < PD6) t_m0[aw_idx[PW-1:0]]    <= s_axil_wdata;
            if (aw_idx[7:5] == 3'b110 && {1'b0, aw_idx[4:0]} < PD6) t_shift[aw_idx[PW-1:0]] <= s_axil_wdata[5:0];
        end
    end

    // -------------------------------------------------------------------------
    // Register reads
    // -------------------------------------------------------------------------
    reg  [31:0] reg_rd;
    wire [7:0]  ridx = rd_addr[9:2];
    wire [1:0]  rreg = rd_addr[RB+1:RB];
    wire [CW-1:0] rch = ridx[CW-1:0];
    wire [PW-1:0] rcp = ridx[PW-1:0];
    wire        rch_ok = ({1'b0, ridx[4:0]} < NC6);
    wire        rcp_ok = ({1'b0, ridx[4:0]} < PD6);
    always @* begin
        reg_rd = 32'd0;
        case (ridx[7:5])
            3'b000, 3'b001: begin
                case (ridx[5:0])
                    6'h00: reg_rd = ID_VALUE;
                    6'h01: reg_rd = {N[7:0], WDEPTH[11:0], XDEPTH[11:0]};
                    6'h02: reg_rd = {18'd0, c_cntoff, c_lvlsrc, c_skipen, c_bpfull, c_bp, 1'b0,
                                     c_post, c_irqen, c_src, c_auto, c_zskip, c_mode_w4, c_clear, 1'b0};
                    6'h03: reg_rd = {23'd0, bp & bp_lo, last_bp, pass_b, cur_mode, st_escalated, cf_esc,
                                     cf_exit, st_done, ~seq_idle};
                    6'h04: reg_rd = {{(32-N){1'b0}}, r_rowen_a};
                    6'h05: reg_rd = {16'd0, r_kt};
                    6'h06: reg_rd = {16'd0, r_wbase_a};
                    6'h07: reg_rd = {16'd0, r_wbase_b};
                    6'h08: reg_rd = {16'd0, r_xbase};
                    6'h09: reg_rd = {26'd0, r_nout_a};
                    6'h0A: reg_rd = {{24{r_xzp[7]}}, r_xzp};
                    6'h0B: reg_rd = {{24{r_yzp[7]}}, r_yzp};
                    6'h0C: reg_rd = {{24{r_amin[7]}}, r_amin};
                    6'h0D: reg_rd = {{24{r_amax[7]}}, r_amax};
                    6'h0E: reg_rd = {{(32-N){1'b0}}, r_rowen_b};
                    6'h0F: reg_rd = {26'd0, r_nout_b};
                    6'h10: reg_rd = cf_thr;
                    6'h11: reg_rd = cf_bud;
                    6'h12: reg_rd = cf_min;
                    6'h13: reg_rd = cf_cost;
                    6'h14: reg_rd = cf_margin;
                    6'h15: reg_rd = {16'd0, cf_idx};
                    6'h16: reg_rd = cf_t1;
                    6'h17: reg_rd = cf_t2;
                    6'h1A: reg_rd = {{(32-PW){1'b0}}, r_poff_a};
                    6'h1B: reg_rd = {{(32-PW){1'b0}}, r_poff_b};
                    6'h1C: reg_rd = {16'd0, r_energy};
                    6'h1D: reg_rd = {16'd0, r_skiplvl};
                    6'h1E: reg_rd = {lvl, 7'd0, dec_valid, 6'd0, dec_code};
                    6'h1F: reg_rd = FEATURES;
                    6'h20: reg_rd = k_cycles;
                    6'h21: reg_rd = cc_cyc;
                    6'h22: reg_rd = cc_mac;
                    6'h23: reg_rd = cc_gz;
                    6'h24: reg_rd = cc_gr;
                    6'h25: reg_rd = cc_ms;
                    6'h26: reg_rd = k_wreads;
                    6'h27: reg_rd = k_xreads;
                    6'h28: reg_rd = k_tskip;
                    6'h29: reg_rd = k_escal;
                    6'h2A: reg_rd = k_dec;
                    6'h2B: reg_rd = k_mhi;
                    6'h2C: reg_rd = k_mlo;
                    6'h2D: reg_rd = k_besc;
                    6'h2E: reg_rd = k_bexit;
                    6'h2F: reg_rd = k_bacc;
                    6'h30: reg_rd = k_bskip;
                    default: reg_rd = 32'd0;
                endcase
            end
            3'b010: reg_rd = last_bp ? (rcp_ok ? accram[rcp] : 32'd0) : (rch_ok ? y_out[32*rch +: 32] : 32'd0);
            3'b011: reg_rd = rcp_ok ? {{24{t_out8[rcp][7]}}, t_out8[rcp]} : 32'd0;
            3'b100: reg_rd = rcp_ok ? t_bias[rcp] : 32'd0;
            3'b101: reg_rd = rcp_ok ? t_m0[rcp] : 32'd0;
            3'b110: reg_rd = rcp_ok ? {{26{t_shift[rcp][5]}}, t_shift[rcp]} : 32'd0;
            default: reg_rd = 32'd0;
        endcase
    end

    // memory read-back lane select
    reg [SUBW-1:0] rd_sub;
    wire [31:0] w_lane = w_rdata[32*rd_sub +: 32];
    wire [31:0] x_lane = x_rdata[32*rd_sub +: 32];

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s_axil_bvalid <= 1'b0; s_axil_rvalid <= 1'b0; s_axil_rdata <= 32'd0;
            rd_pend <= 1'b0; rd_addr <= 32'd0; rd_sub <= {SUBW{1'b0}};
        end else begin
            if (wr_fire) s_axil_bvalid <= 1'b1;
            else if (s_axil_bready) s_axil_bvalid <= 1'b0;

            if (rd_fire) begin
                rd_pend <= 1'b1;
                rd_addr <= s_axil_araddr;
                rd_sub  <= ar_sub;
            end
            if (rd_pend) begin
                rd_pend       <= 1'b0;
                s_axil_rvalid <= 1'b1;
                case (rreg)
                    2'd0:    s_axil_rdata <= reg_rd;
                    2'd1:    s_axil_rdata <= w_lane;
                    2'd2:    s_axil_rdata <= x_lane;
                    default: s_axil_rdata <= 32'd0;
                endcase
            end else if (s_axil_rready) begin
                s_axil_rvalid <= 1'b0;
            end
        end
    end

    // unused AXI address bits (window is decoded by the interconnect)
    /* verilator lint_off UNUSEDSIGNAL */
    wire unused_ok = &{1'b0, s_axil_awaddr, s_axil_araddr, rd_addr, c_mode_w4, c_clear, c_bp,
                       rq_tag, wrow_addr, r_xbase, kt, gch6, cc_cyc, cc_mac, cc_gz, cc_gr, cc_ms, r_poff_b};
    /* verilator lint_on UNUSEDSIGNAL */
endmodule

`default_nettype wire
