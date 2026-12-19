// tb_nrv_dot4 -- random self-check of all 6 ops of nrv_dot4_core through the CFU wrapper.
// iverilog -g2012 -o t tb_nrv_dot4.v ../../rtl/nrv_dot4_core.v ../../rtl/cfu.v && vvp t
`timescale 1ns/1ps
module tb;
  reg clk = 0, rst = 1; always #5 clk = ~clk;
  reg cmd_valid = 0; wire cmd_ready; reg [9:0] fid; reg [31:0] a, b;
  wire rsp_valid; wire [31:0] out;
  Cfu dut(.cmd_valid(cmd_valid), .cmd_ready(cmd_ready), .cmd_payload_function_id(fid),
          .cmd_payload_inputs_0(a), .cmd_payload_inputs_1(b), .rsp_valid(rsp_valid), .rsp_ready(1'b1),
          .rsp_payload_outputs_0(out), .clk(clk), .reset(rst));
  integer acc = 0, off = 0, i, k, exp, errors = 0, dot;
  function integer sdot(input [31:0] x, input [31:0] w, input integer o);
    integer j; begin sdot = 0;
      for (j = 0; j < 4; j = j + 1) sdot = sdot + ($signed(x[8*j +: 8]) + o) * $signed(w[8*j +: 8]); end
  endfunction
  initial begin
    repeat (3) @(posedge clk); rst = 0;
    for (i = 0; i < 20000; i = i + 1) begin
      @(negedge clk);
      k = $urandom % 6; a = $urandom; b = $urandom;
      if (k == 4) a = ($urandom % 256) - 127;         // off in [-127,128]
      fid = k; cmd_valid = 1;
      dot = sdot(a, b, off);
      case (k)
        0: begin acc = acc + dot; exp = acc; end
        1: begin acc = dot; exp = acc; end
        2: exp = acc;
        3: begin acc = a; exp = acc; end
        4: begin exp = acc; off = $signed(a[8:0]); end
        5: exp = dot;
      endcase
      @(posedge clk); #1 cmd_valid = 0;
      if (!rsp_valid || out !== exp[31:0]) begin
        errors = errors + 1;
        if (errors < 10) $display("MISMATCH op=%0d a=%h b=%h got=%h exp=%h", k, a, b, out, exp);
      end
    end
    if (errors == 0) $display("TEST PASSED (20000 random CFU ops)"); else $display("TEST FAILED (%0d errors)", errors);
    $finish;
  end
endmodule
