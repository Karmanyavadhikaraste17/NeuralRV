// =============================================================================
// tb_power: switching-activity generator for power analysis of the hardened
// tt_um_neuralrv_vmm (RTL or post-layout gate-level netlist).
//
// The host protocol is the same as test.py (WR/RD strobes, 2 clk high/2 low).
// Weights come from +wfile (4 x 32-bit hex words = rows 0..3, byte j = lane j).
// The VCD covers ONLY the measurement window:
//   +work=bench : BENCH burst of +count back-to-back activation chunks from the
//                 on-chip PRNG (weights stationary), window = BUSY high
//   +work=idle  : +count cycles with the clock running and no activity
//   +work=job   : realistic byte-serial job from the MCU: +kt chunks, each =
//                 4 WROW + 1 XPUSH, then POST (requant + confidence)
//   +bp=1       : v2.1 bit-plane CHEAP pass: BPCFG(BP_FULL), BP_START, hi-plane
//                 weights (+wfile, packed nibbles), window = BENCH burst (x16)
//   +bp=2       : v2.1 ESCALATION pass: as bp=1, the hi BENCH burst + POST run
//                 OUTSIDE the window (decision ESCALATE), then the lo-plane
//                 weights (+wfile2) are loaded, the PRNG is re-seeded with the
//                 same seed, and the window covers the lo BENCH burst that
//                 accumulates on the kept partial sums.
//                 E(escalated layer) = E(bp=1 window) + E(bp=2 window).
// plusargs: +mode +zs +spars +rowen +seed +count +kt +bp +wfile2 +vcd=<file>
// The period is set with -DPERIOD_NS=<ns> (default 20 = 50 MHz).
// =============================================================================
`timescale 1ns / 1ps
`ifndef PERIOD_NS
 `define PERIOD_NS 20
`endif
module tb_power;
    reg clk = 1'b0;
    always #(`PERIOD_NS / 2.0) clk = ~clk;
    reg        rst_n = 1'b0, ena = 1'b1;
    reg  [7:0] ui_in = 8'd0, uio_in = 8'd0;
    wire [7:0] uo_out, uio_out, uio_oe;

    tt_um_neuralrv_vmm dut (
        .ui_in(ui_in), .uo_out(uo_out), .uio_in(uio_in), .uio_out(uio_out),
        .uio_oe(uio_oe), .ena(ena), .clk(clk), .rst_n(rst_n));

    task wr(input [7:0] b);
        begin
            @(negedge clk); ui_in = b; uio_in[0] = 1'b1;
            repeat (2) @(negedge clk);
            uio_in[0] = 1'b0;
            repeat (2) @(negedge clk);
        end
    endtask
    task wr32(input [7:0] op, input [31:0] v);
        begin wr(op); wr(v[7:0]); wr(v[15:8]); wr(v[23:16]); wr(v[31:24]); end
    endtask
    task wait_idle;
        begin
            repeat (4) @(posedge clk);
            while (uio_out[4] !== 1'b0) @(posedge clk);
        end
    endtask

    reg [31:0] wmem [0:3];
    reg [31:0] wmem2 [0:3];
    reg [1023:0] wfile, wfile2, vcd, work;
    integer mode, zs, spars, rowen, seed, count, kt, bp, i, r, t0, t1, ncyc;
    reg [31:0] xr;
    initial begin
        if (!$value$plusargs("mode=%d", mode))   mode = 0;
        if (!$value$plusargs("zs=%d", zs))       zs = 0;
        if (!$value$plusargs("spars=%d", spars)) spars = 0;
        if (!$value$plusargs("rowen=%d", rowen)) rowen = 15;
        if (!$value$plusargs("seed=%d", seed))   seed = 32'h1234_5678;
        if (!$value$plusargs("count=%d", count)) count = 2000;
        if (!$value$plusargs("kt=%d", kt))       kt = 16;
        if (!$value$plusargs("wfile=%s", wfile)) wfile = "weights.hex";
        if (!$value$plusargs("vcd=%s", vcd))     vcd = "power.vcd";
        if (!$value$plusargs("work=%s", work))   work = "bench";
        if (!$value$plusargs("bp=%d", bp))       bp = 0;
        if (!$value$plusargs("wfile2=%s", wfile2)) wfile2 = wfile;
        $readmemh(wfile, wmem);
        $readmemh(wfile2, wmem2);

        repeat (5) @(negedge clk); rst_n = 1'b1; repeat (5) @(negedge clk);
        wr(8'h07);                                   // counters clear
        wr(8'h02); wr(mode[0] | (zs[0] << 1));       // CFG
        wr(8'h03); wr(rowen[7:0]);
        wr(8'h0A); wr(spars[7:0]);
        wr32(8'h0B, seed);
        wr(8'h05); wr(8'd8);
        wr32(8'h41, 32'h5000_0000); wr(8'h42); wr(8'h38);   // M0, shift = -8
        wr32(8'h30, 32'd10); wr32(8'h31, 32'd5);           // THRESH, BUDGET
        wr(8'h06);                                          // CLEAR_ACC
        if (bp != 0) begin
            wr(8'h0C); wr(8'h01);                           // BPCFG: BP_FULL
            wr(8'h0F);                                      // BP_START (hi pass)
        end
        for (r = 0; r < 4; r = r + 1) begin
            wr(8'h10 + r[7:0]);
            wr(wmem[r][7:0]); wr(wmem[r][15:8]); wr(wmem[r][23:16]); wr(wmem[r][31:24]);
        end
        wait_idle;
        repeat (10) @(posedge clk);
        if (bp == 2) begin
            // hi pass outside the window, then POST -> ESCALATE -> lo pass
            wr(8'h09); wr(count[7:0]); wr(count[15:8]);
            wait_idle;
            wr(8'h08);
            wait_idle;
            for (r = 0; r < 4; r = r + 1) begin
                wr(8'h10 + r[7:0]);
                wr(wmem2[r][7:0]); wr(wmem2[r][15:8]); wr(wmem2[r][23:16]); wr(wmem2[r][31:24]);
            end
            wr32(8'h0B, seed);
            wait_idle;
            repeat (10) @(posedge clk);
        end

        if (work == "bench") begin
            wr(8'h09); wr(count[7:0]);
            // window opens with the strobe of the last payload byte (the burst
            // starts 3 cycles later) and closes when BUSY drops (+~3 cycles)
            @(negedge clk); ui_in = count[15:8]; uio_in[0] = 1'b1;
            $dumpfile(vcd); $dumpvars(0, tb_power.dut);
            t0 = $time;
            repeat (2) @(negedge clk); uio_in[0] = 1'b0;
            wait_idle;
            t1 = $time;
        end else if (work == "idle") begin
            $dumpfile(vcd); $dumpvars(0, tb_power.dut);
            t0 = $time;
            repeat (count) @(posedge clk);
            t1 = $time;
        end else begin
            $dumpfile(vcd); $dumpvars(0, tb_power.dut);
            t0 = $time;
            xr = seed;
            wr(8'h06);
            for (i = 0; i < kt; i = i + 1) begin
                for (r = 0; r < 4; r = r + 1) begin
                    wr(8'h10 + r[7:0]);
                    wr(wmem[r][7:0] ^ i[7:0]); wr(wmem[r][15:8] + i[7:0]);
                    wr(wmem[r][23:16]); wr(wmem[r][31:24] ^ (i[7:0] << 1));
                end
                xr = xr ^ (xr << 13); xr = xr ^ (xr >> 17); xr = xr ^ (xr << 5);
                wr(8'h20); wr(xr[7:0]); wr(xr[15:8]); wr(xr[23:16]); wr(xr[31:24]);
            end
            wait_idle;
            wr(8'h08);
            wait_idle;
            t1 = $time;
        end
        ncyc = (t1 - t0) / `PERIOD_NS;
        $display("WINDOW work=%0s t0=%0d t1=%0d ns cycles=%0d", work, t0, t1, ncyc);
        $dumpflush;
        $finish;
    end
endmodule
