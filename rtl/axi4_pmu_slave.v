// =============================================================================
// Module Name:   axi4_pmu_slave
// Subsystem:     Power-management unit (PMU), AXI4 slave S14 @ 0x8000_5000 (Dec 2026)
// Purpose:       * per-block clock enables: NPU, DMA, 7-segment, CPU1 (halt)
//                * duty-cycle accounting: CPU0 sleep / active cycles, wake-ups,
//                  CPU0 cycles with the core clock gated, per-block clock-on cycles
//                * ENERGY_LEVEL / POLICY registers fed by firmware (battery or
//                  harvester state); read by the always-on application's cascade
//                  policy (CONTRACTS.md section 5: EXIT / ESCALATE / ACCEPT_CHEAP / SKIP)
//                * MARK register: firmware phase marker (testbench / logic analyser)
//
// Auto-wake: a block whose CLK_EN bit is 0 still gets its clock while any AXI
//            channel towards it is active (valid on AW/W/AR, or its B/R
//            response pending) and for KEEPALIVE cycles afterwards, so a stray
//            register access to a gated block never hangs the bus. The DMA is
//            also kept alive while its master port is active or a custom-0
//            npu.start pulse arrives. Computation is NOT protected: gate a block
//            only when it is idle.
//
// Register map (offsets, all 32-bit; byte strobes ignored except ENERGY/POLICY/MARK):
//   0x00 ID            RO  0x504D5531 ("PMU1")
//   0x04 CLK_EN        RW  reset 0xF. b0 NPU, b1 DMA, b2 SEG7, b3 CPU1 (0 = halt hart 1)
//   0x08 STATUS        RO  b0 CPU0 sleeping, b1 CPU1 sleeping/halted, b2 CPU0 clock gated,
//                          b3 CPU1 clock gated, b[11:8] effective block clock enables
//   0x0C CTRL          RW  b0 CNT_EN (reset 1); write b1 = 1 clears every counter
//   0x10 SLEEP_LO      RO  CPU0 cycles in WFI sleep [31:0]  (reading LO latches the HI word)
//   0x14 SLEEP_HI      RO  latched [63:32]
//   0x18 ACTIVE_LO     RO  CPU0 cycles not sleeping [31:0] (reading LO latches the HI word)
//   0x1C ACTIVE_HI     RO  latched [63:32]
//   0x20 WAKEUPS       RO  number of CPU0 sleep -> run transitions
//   0x24 GATED_CYC     RO  CPU0 cycles with its core clock enable low (deep part of the sleep)
//   0x28 ENERGY_LEVEL  RW  firmware-fed energy state (convention: 0..100 %), reset 100
//   0x2C POLICY        RW  b[7:0] MIN_LEVEL (escalate if level >= MIN), b[15:8] SKIP_LEVEL
//                          (skip inference if level < SKIP); reset 0x0A1E (MIN 30, SKIP 10)
//   0x30 NPU_ON_CYC    RO  cycles the NPU clock was enabled
//   0x34 DMA_ON_CYC    RO  cycles the DMA clock was enabled
//   0x38 SEG7_ON_CYC   RO  cycles the 7-segment clock was enabled
//   0x3C CPU1_ON_CYC   RO  cycles CPU1's core clock was enabled
//   0x40 MARK          RW  phase marker (no hardware effect; mark_o for the testbench)
//   other offsets read 0.
// =============================================================================
`timescale 1ns/1ps

module axi4_pmu_slave #(
    parameter ID_WIDTH  = 4,
    parameter KEEPALIVE = 16      // auto-wake hold time in cycles (>= slave response latency)
) (
    input  wire                clk,
    input  wire                rst_n,
    // AXI4 slave
    input  wire [ID_WIDTH-1:0] S_AWID,
    input  wire [31:0]         S_AWADDR,
    input  wire [7:0]          S_AWLEN,
    input  wire [2:0]          S_AWSIZE,
    input  wire [1:0]          S_AWBURST,
    input  wire                S_AWLOCK,
    input  wire [3:0]          S_AWCACHE,
    input  wire [2:0]          S_AWPROT,
    input  wire [3:0]          S_AWQOS,
    input  wire                S_AWVALID,
    output reg                 S_AWREADY,
    input  wire [31:0]         S_WDATA,
    input  wire [3:0]          S_WSTRB,
    input  wire                S_WLAST,
    input  wire                S_WVALID,
    output reg                 S_WREADY,
    output reg  [ID_WIDTH-1:0] S_BID,
    output wire [1:0]          S_BRESP,
    output reg                 S_BVALID,
    input  wire                S_BREADY,
    input  wire [ID_WIDTH-1:0] S_ARID,
    input  wire [31:0]         S_ARADDR,
    input  wire [7:0]          S_ARLEN,
    input  wire [2:0]          S_ARSIZE,
    input  wire [1:0]          S_ARBURST,
    input  wire                S_ARLOCK,
    input  wire [3:0]          S_ARCACHE,
    input  wire [2:0]          S_ARPROT,
    input  wire [3:0]          S_ARQOS,
    input  wire                S_ARVALID,
    output reg                 S_ARREADY,
    output reg  [ID_WIDTH-1:0] S_RID,
    output reg  [31:0]         S_RDATA,
    output wire [1:0]          S_RRESP,
    output wire                S_RLAST,
    output reg                 S_RVALID,
    input  wire                S_RREADY,
    // core status
    input  wire                cpu0_sleeping,
    input  wire                cpu1_sleeping,
    input  wire                cpu0_gated,
    input  wire                cpu1_gated,
    // block activity (for auto-wake): b0 NPU, b1 DMA, b2 SEG7
    input  wire [2:0]          blk_activity,
    // outputs
    output wire [2:0]          blk_clk_en,    // effective clock enables b0 NPU, b1 DMA, b2 SEG7
    output wire                cpu1_halt,     // CLK_EN.CPU1 == 0
    output wire [31:0]         energy_level_o,
    output wire [31:0]         mark_o
);
    // ------------------------------------------------------------ AXI write
    reg        aw_got, w_got, we_pulse;
    reg [7:0]  waddr;
    reg [31:0] wdata;
    reg [3:0]  wstrb;
    reg [ID_WIDTH-1:0] wid;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            S_AWREADY <= 1'b0; S_WREADY <= 1'b0; S_BVALID <= 1'b0; S_BID <= {ID_WIDTH{1'b0}};
            aw_got <= 1'b0; w_got <= 1'b0; we_pulse <= 1'b0;
            waddr <= 8'd0; wdata <= 32'd0; wstrb <= 4'd0; wid <= {ID_WIDTH{1'b0}};
        end else begin
            S_AWREADY <= 1'b0;
            S_WREADY  <= 1'b0;
            we_pulse  <= 1'b0;
            if (S_AWVALID && !S_AWREADY && !aw_got) begin
                S_AWREADY <= 1'b1; aw_got <= 1'b1; waddr <= S_AWADDR[7:0]; wid <= S_AWID;
            end
            if (S_WVALID && !S_WREADY && !w_got) begin
                S_WREADY <= 1'b1; w_got <= 1'b1; wdata <= S_WDATA; wstrb <= S_WSTRB;
            end
            if (aw_got && w_got && !we_pulse && !S_BVALID) we_pulse <= 1'b1;
            if (we_pulse) begin
                S_BVALID <= 1'b1; S_BID <= wid; aw_got <= 1'b0; w_got <= 1'b0;
            end else if (S_BVALID && S_BREADY) begin
                S_BVALID <= 1'b0;
            end
        end
    end
    assign S_BRESP = 2'b00;

    // ------------------------------------------------------------ registers
    localparam [31:0] PMU_ID = 32'h504D_5531;
    reg  [3:0]  clk_en_r;
    reg         cnt_en;
    reg  [63:0] sleep_cyc, active_cyc;
    reg  [31:0] wakeups, gated_cyc, energy_level, policy, mark;
    reg  [31:0] on_cyc [0:3];
    reg         cpu0_sleep_d;
    wire        clr = we_pulse && waddr[7:2] == 6'h03 && wstrb[0] && wdata[1];
    wire [3:0]  on_now;

    function [31:0] bmerge(input [31:0] old, input [31:0] nw, input [3:0] be);
        bmerge = {be[3] ? nw[31:24] : old[31:24], be[2] ? nw[23:16] : old[23:16],
                  be[1] ? nw[15:8]  : old[15:8],  be[0] ? nw[7:0]   : old[7:0]};
    endfunction

    integer i;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            clk_en_r <= 4'hF; cnt_en <= 1'b1;
            sleep_cyc <= 64'd0; active_cyc <= 64'd0; wakeups <= 32'd0; gated_cyc <= 32'd0;
            energy_level <= 32'd100; policy <= 32'h0000_0A1E; mark <= 32'd0;
            for (i = 0; i < 4; i = i + 1) on_cyc[i] <= 32'd0;
            cpu0_sleep_d <= 1'b0;
        end else begin
            cpu0_sleep_d <= cpu0_sleeping;
            if (we_pulse) begin
                case (waddr[7:2])
                    6'h01: if (wstrb[0]) clk_en_r <= wdata[3:0];
                    6'h03: if (wstrb[0]) cnt_en   <= wdata[0];
                    6'h0A: energy_level <= bmerge(energy_level, wdata, wstrb);
                    6'h0B: policy       <= bmerge(policy, wdata, wstrb);
                    6'h10: mark         <= bmerge(mark, wdata, wstrb);
                    default: ;
                endcase
            end
            if (clr) begin
                sleep_cyc <= 64'd0; active_cyc <= 64'd0; wakeups <= 32'd0; gated_cyc <= 32'd0;
                for (i = 0; i < 4; i = i + 1) on_cyc[i] <= 32'd0;
            end else if (cnt_en) begin
                if (cpu0_sleeping) sleep_cyc  <= sleep_cyc + 64'd1;
                else               active_cyc <= active_cyc + 64'd1;
                if (cpu0_sleep_d && !cpu0_sleeping) wakeups <= wakeups + 32'd1;
                if (cpu0_gated) gated_cyc <= gated_cyc + 32'd1;
                for (i = 0; i < 4; i = i + 1) if (on_now[i]) on_cyc[i] <= on_cyc[i] + 32'd1;
            end
        end
    end

    // ------------------------------------------------------------ auto-wake
    reg [4:0] ka [0:2];
    genvar g;
    generate for (g = 0; g < 3; g = g + 1) begin : g_ka
        always @(posedge clk or negedge rst_n) begin
            if (!rst_n) ka[g] <= 5'd0;
            else if (blk_activity[g]) ka[g] <= KEEPALIVE[4:0];
            else if (ka[g] != 5'd0) ka[g] <= ka[g] - 5'd1;
        end
        assign blk_clk_en[g] = clk_en_r[g] | blk_activity[g] | (ka[g] != 5'd0);
    end endgenerate
    assign cpu1_halt = ~clk_en_r[3];
    assign on_now    = {~cpu1_gated, blk_clk_en};
    assign energy_level_o = energy_level;
    assign mark_o    = mark;

    // ------------------------------------------------------------ AXI read
    reg [31:0] sleep_hi_l, active_hi_l;
    reg [7:0]  raddr;
    reg        ar_got;
    wire [31:0] status = {20'd0, ~cpu1_gated, blk_clk_en, 4'd0,
                          cpu1_gated, cpu0_gated, cpu1_sleeping, cpu0_sleeping};
    reg [31:0] rmux;
    always @(*) begin
        case (raddr[7:2])
            6'h00: rmux = PMU_ID;
            6'h01: rmux = {28'd0, clk_en_r};
            6'h02: rmux = status;
            6'h03: rmux = {31'd0, cnt_en};
            6'h04: rmux = sleep_cyc[31:0];
            6'h05: rmux = sleep_hi_l;
            6'h06: rmux = active_cyc[31:0];
            6'h07: rmux = active_hi_l;
            6'h08: rmux = wakeups;
            6'h09: rmux = gated_cyc;
            6'h0A: rmux = energy_level;
            6'h0B: rmux = policy;
            6'h0C: rmux = on_cyc[0];
            6'h0D: rmux = on_cyc[1];
            6'h0E: rmux = on_cyc[2];
            6'h0F: rmux = on_cyc[3];
            6'h10: rmux = mark;
            default: rmux = 32'd0;
        endcase
    end
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            S_ARREADY <= 1'b0; S_RVALID <= 1'b0; S_RID <= {ID_WIDTH{1'b0}}; S_RDATA <= 32'd0;
            ar_got <= 1'b0; raddr <= 8'd0; sleep_hi_l <= 32'd0; active_hi_l <= 32'd0;
        end else begin
            S_ARREADY <= 1'b0;
            if (S_ARVALID && !S_ARREADY && !ar_got && !S_RVALID) begin
                S_ARREADY <= 1'b1; ar_got <= 1'b1; raddr <= S_ARADDR[7:0]; S_RID <= S_ARID;
            end else if (ar_got) begin
                ar_got   <= 1'b0;
                S_RVALID <= 1'b1;
                S_RDATA  <= rmux;
                if (raddr[7:2] == 6'h04) sleep_hi_l  <= sleep_cyc[63:32];
                if (raddr[7:2] == 6'h06) active_hi_l <= active_cyc[63:32];
            end else if (S_RVALID && S_RREADY) begin
                S_RVALID <= 1'b0;
            end
        end
    end
    assign S_RRESP = 2'b00;
    assign S_RLAST = 1'b1;

    wire _unused_ok = &{1'b0, S_AWLEN, S_AWSIZE, S_AWBURST, S_AWLOCK, S_AWCACHE, S_AWPROT, S_AWQOS,
                        S_AWADDR[31:8], S_WLAST, S_ARLEN, S_ARSIZE, S_ARBURST, S_ARLOCK, S_ARCACHE,
                        S_ARPROT, S_ARQOS, S_ARADDR[31:8], 1'b0};
endmodule
