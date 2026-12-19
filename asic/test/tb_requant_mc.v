// Equivalence-by-simulation: nrv_requant_mc (multi-cycle) vs nrv_requant
// (rtl/npu_v2, pipelined, verified against golden.py). Random + corner cases.
//   iverilog -g2012 -o t tb_requant_mc.v ../src/nrv_requant.v ../src/nrv_requant_mc.v && vvp t +n=200000
`timescale 1ns / 1ps
module tb_requant_mc;
  reg clk = 0, rst_n = 0;
  always #5 clk = ~clk;
  reg        v;
  reg [31:0] acc, bias, m0;
  reg [5:0]  sh;
  reg [7:0]  yzp, mn, mx;
  wire rv, mv, mrdy;
  wire [7:0] rq, mq, rt, mt;
  nrv_requant    #(.TAGW(8)) ref_ (.clk(clk), .rst_n(rst_n), .in_valid(v), .in_acc(acc), .in_bias(bias),
      .in_m0(m0), .in_shift(sh), .in_yzp(yzp), .in_min(mn), .in_max(mx), .in_tag(8'h5A),
      .out_valid(rv), .out_q(rq), .out_tag(rt));
  nrv_requant_mc #(.TAGW(8)) dut (.clk(clk), .rst_n(rst_n), .in_valid(v), .in_ready(mrdy), .in_acc(acc),
      .in_bias(bias), .in_m0(m0), .in_shift(sh), .in_yzp(yzp), .in_min(mn), .in_max(mx), .in_tag(8'hA5),
      .out_valid(mv), .out_q(mq), .out_tag(mt));
  integer i, n, err = 0, k;
  reg [7:0] rq_s;
  function [31:0] pick32(input integer sel);
    case (sel % 8)
      0: pick32 = 32'h8000_0000; 1: pick32 = 32'h7FFF_FFFF; 2: pick32 = 32'h0;
      3: pick32 = 32'hFFFF_FFFF; 4: pick32 = 32'h4000_0000; default: pick32 = $random;
    endcase
  endfunction
  initial begin
    if (!$value$plusargs("n=%d", n)) n = 100000;
    v = 0; acc = 0; bias = 0; m0 = 0; sh = 0; yzp = 0; mn = 0; mx = 0;
    repeat (3) @(posedge clk); rst_n = 1;
    for (i = 0; i < n; i = i + 1) begin
      @(negedge clk);
      k = $random;
      acc  = (k[3:0] == 0) ? pick32($random) : $random;
      bias = (k[5:4] == 0) ? 32'd0 : ((k[7:6] == 0) ? pick32($random) : ($random % 4096));
      m0   = (k[10:8] < 2) ? pick32($random) : $random;
      sh   = $random;
      yzp  = $random;
      mn   = (k[12:11] == 0) ? $random : 8'h80;
      mx   = (k[14:13] == 0) ? $random : 8'h7F;
      v = 1;
      @(negedge clk); v = 0;
      // reference result 3 cycles later, multi-cycle 7 cycles later
      @(posedge rv); rq_s = rq;
      @(posedge mv);
      #1 if (mq !== rq_s || mt !== 8'hA5) begin
        err = err + 1;
        if (err < 10) $display("MISMATCH acc=%h bias=%h m0=%h sh=%0d zp=%h mn=%h mx=%h ref=%h mc=%h",
                               acc, bias, m0, $signed(sh), yzp, mn, mx, rq_s, mq);
      end
      wait (mrdy);
    end
    $display("tb_requant_mc: %0d vectors, %0d mismatches -> %s", n, err, err ? "FAIL" : "PASS");
    $finish;
  end
endmodule
