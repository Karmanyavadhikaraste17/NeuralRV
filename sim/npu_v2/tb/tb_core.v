// Self-checking testbench for nrv_vmm_core (vectors from gen_vectors.py core)
`timescale 1ns / 1ps
module tb_core;
    parameter integer N        = 4;
    parameter integer ADAPTIVE = 1;
    parameter integer PIPE_RECOMB = 1;
    parameter integer DP_RESET = 0;
    localparam integer PAYW = 512;
    localparam integer MAXC = 200000;

    reg clk = 1'b0, rst_n = 1'b0;
    always #5 clk = ~clk;

    reg              bp_hi = 0, cnt_en = 1;
    wire [9:0]       lane_ops;
    reg              mode_w4 = 0, zskip_en = 0, w_we = 0, x_valid = 0, acc_clear = 0, cnt_clear = 0;
    reg [N-1:0]      row_en = {N{1'b1}};
    reg [7:0]        x_zp = 0;
    reg [3:0]        w_row = 0;
    reg [N*8-1:0]    w_data = 0, x_data = 0;
    reg [N-1:0]      w_be = {N{1'b1}};
    wire [2*N*32-1:0] y_out;
    wire             busy;
    wire [31:0]      c_cyc, c_mac, c_gz, c_gr, c_ms;

`ifdef GATE
    // gate-level netlist from yosys (parameters already elaborated)
    nrv_vmm_core dut (
`else
    nrv_vmm_core #(.N(N), .ADAPTIVE(ADAPTIVE), .COUNTERS(1), .PIPE_RECOMB(PIPE_RECOMB), .DP_RESET(DP_RESET)) dut (
`endif
        .clk(clk), .rst_n(rst_n), .mode_w4(mode_w4), .bp_hi(bp_hi), .lane_ops(lane_ops), .cnt_en(cnt_en),
        .zskip_en(zskip_en), .row_en(row_en),
        .x_zp(x_zp), .w_we(w_we), .w_row(w_row), .w_data(w_data), .w_be(w_be), .x_valid(x_valid),
        .x_data(x_data), .acc_clear(acc_clear), .y_out(y_out), .busy(busy),
        .cnt_clear(cnt_clear), .cnt_cycles(c_cyc), .cnt_macs(c_mac), .cnt_gzero(c_gz),
        .cnt_grow(c_gr), .cnt_modesw(c_ms));

    reg [PAYW+31:0] cmds [0:MAXC-1];
    reg [31:0]      hdr;
    reg [PAYW-1:0]  pay;
    reg [159:0]     cexp, cgot;
    integer i, ok, bad, nchk, c;
    reg done;

`ifdef DUMP
    initial begin
        $dumpfile("core.vcd");
        $dumpvars(0, tb_core.dut);
    end
`endif
    initial begin
        $readmemh("core_vec.hex", cmds);
        ok = 0; bad = 0; nchk = 0; done = 0;
        repeat (3) @(negedge clk);
        rst_n = 1'b1;
        i = 0;
        while (!done) begin
            @(negedge clk);
            hdr = cmds[i][PAYW+31:PAYW];
            pay = cmds[i][PAYW-1:0];
            w_we = 0; x_valid = 0; acc_clear = 0; cnt_clear = 0;
            mode_w4 = hdr[8]; zskip_en = hdr[9]; x_zp = hdr[17:10]; bp_hi = hdr[26]; cnt_en = ~hdr[27];
            case (hdr[3:0])
                4'd0: ;
                4'd1: row_en = pay[N-1:0];
                4'd2: begin w_we = 1; w_row = hdr[7:4]; w_data = pay[N*8-1:0]; w_be = hdr[18 +: N]; end
                4'd3: begin x_valid = 1; x_data = pay[N*8-1:0]; end
                4'd4: acc_clear = 1;
                4'd5: cnt_clear = 1;
                4'd6: begin
                    nchk = nchk + 1;
                    for (c = 0; c < 2*N; c = c + 1) begin
                        if (y_out[32*c +: 32] !== pay[32*c +: 32]) begin
                            bad = bad + 1;
                            if (bad < 10) $display("FAIL core y cmd=%0d ch=%0d got=%h exp=%h", i, c, y_out[32*c +: 32], pay[32*c +: 32]);
                        end else ok = ok + 1;
                    end
                end
                4'd7: begin
                    nchk = nchk + 1;
                    cexp = pay[159:0];
                    cgot = {c_ms, c_gr, c_gz, c_mac, c_cyc};
                    if (cgot !== cexp) begin
                        bad = bad + 1;
                        $display("FAIL core counters cmd=%0d got=%h exp=%h", i, cgot, cexp);
                    end else ok = ok + 1;
                end
                default: done = 1;
            endcase
            i = i + 1;
        end
        $display("RESULT tb_core N=%0d ADAPTIVE=%0d PIPE=%0d DP_RESET=%0d: checks=%0d compares_ok=%0d fails=%0d %s",
                 N, ADAPTIVE, PIPE_RECOMB, DP_RESET, nchk, ok, bad, (bad == 0 && ok > 0) ? "PASS" : "FAIL");
        $finish;
    end
endmodule
