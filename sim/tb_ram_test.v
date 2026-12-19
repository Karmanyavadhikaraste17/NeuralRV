`timescale 1ns/1ps
// Self-checking test for npu_local_ram (rewritten Dec 2026): independent
// ports, 1-cycle read latency, read-during-other-port-write, full range.
module tb_ram_test;
    reg clk = 1'b0;
    always #5 clk = ~clk;
    reg        ena_A = 0, we_A = 0, ena_B = 0, we_B = 0;
    reg  [8:0] addr_A = 0, addr_B = 0;
    reg  [31:0] din_A = 0, din_B = 0;
    wire [31:0] dout_A, dout_B;
    integer errors = 0, i;

    npu_local_ram u_ram (.clk(clk),
        .ena_A(ena_A), .we_A(we_A), .addr_A(addr_A), .din_A(din_A), .dout_A(dout_A),
        .ena_B(ena_B), .we_B(we_B), .addr_B(addr_B), .din_B(din_B), .dout_B(dout_B));

    function [31:0] pat(input integer a, input integer s); pat = (a * 32'h9E3779B9) ^ (s * 32'h85EBCA6B); endfunction

    initial begin
        // Port A writes even words, port B writes odd words (same cycles)
        for (i = 0; i < 512; i = i + 2) begin
            @(negedge clk);
            ena_A = 1; we_A = 1; addr_A = i;     din_A = pat(i, 1);
            ena_B = 1; we_B = 1; addr_B = i + 1; din_B = pat(i + 1, 1);
        end
        @(negedge clk); we_A = 0; we_B = 0;
        // Cross read-back: A reads odd, B reads even; data valid 1 cycle later
        for (i = 0; i < 512; i = i + 2) begin
            ena_A = 1; addr_A = i + 1; ena_B = 1; addr_B = i;
            @(negedge clk);
            if (dout_A !== pat(i + 1, 1)) begin errors = errors + 1; $display("A[%0d]=%h", i + 1, dout_A); end
            if (dout_B !== pat(i, 1))     begin errors = errors + 1; $display("B[%0d]=%h", i, dout_B); end
        end
        // dout holds when ena is low
        ena_A = 0; ena_B = 0; addr_A = 3; @(negedge clk);
        if (dout_A !== pat(511, 1)) begin errors = errors + 1; $display("dout_A not held"); end
        // Ping-pong: B overwrites buffer-1 word while A reads buffer-0 word
        ena_A = 1; we_A = 0; addr_A = 9'h005; ena_B = 1; we_B = 1; addr_B = 9'h105; din_B = 32'hCAFEF00D;
        @(negedge clk);
        if (dout_A !== pat(5, 1)) begin errors = errors + 1; $display("ping-pong read disturbed"); end
        we_B = 0; addr_B = 9'h105; @(negedge clk);
        if (dout_B !== 32'hCAFEF00D) begin errors = errors + 1; $display("buffer B write lost"); end
        if (errors == 0) $display("TEST PASSED"); else $display("TEST FAILED: %0d errors", errors);
        $finish;
    end
endmodule
