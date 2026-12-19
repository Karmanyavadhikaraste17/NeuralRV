`timescale 1ns/1ps
// =============================================================================
// tb_fpga_top_pipeline -- board-wrapper smoke test (added Dec 2026)
// Drives a 50 MHz CLOCK_50 into fpga_top_pipeline, runs ./program.hex
// (sim/fw/soc_smoke.c) and checks LEDG[3:0] == 4'hF and the UART line
// "NRV OK" at 115200 baud. Compile twice in the regression:
//   * default            : no PLL, CLK_HZ = 50 MHz
//   * +define+NEURALRV_USE_ALTPLL with sim/altpll_sim_stub.v, CLK_HZ = 25 MHz
//     (checks the PLL plumbing, lock-gated reset and CLK_HZ -> UART divisor)
// =============================================================================
module tb_fpga_top_pipeline;
`ifdef NEURALRV_USE_ALTPLL
    localparam integer CLK_HZ = 25_000_000;
`else
    localparam integer CLK_HZ = 50_000_000;
`endif
    reg clk50 = 1'b0, key0 = 1'b0, rxd = 1'b1;
    wire [3:0] led; wire txd;
    always #10 clk50 = ~clk50;

    fpga_top_pipeline #(.CLK_HZ(CLK_HZ), .FIRMWARE_HEX("program.hex")) dut (
        .clk_50mhz(clk50), .btn_rst_n(key0), .led(led), .sensor_in(1'b0),
        .uart_txd(txd), .uart_rxd(rxd),
        .HEX0(), .HEX1(), .HEX2(), .HEX3(), .HEX4(), .HEX5(), .HEX6(), .HEX7());

    localparam real BIT_NS = 1.0e9 / 115200;
    reg [8*16-1:0] line = 0; reg [7:0] ch; integer b;
    initial forever begin
        @(negedge txd); #(BIT_NS * 1.5);
        for (b = 0; b < 8; b = b + 1) begin ch[b] = txd; #(BIT_NS); end
        line = {line[8*15-1:0], ch};
    end

    initial begin
        #200 key0 = 1'b1;
        fork : w
            begin wait (led == 4'hF || led == 4'hA); disable w; end
            begin #20_000_000; $display("TEST FAILED: timeout, led=%h", led); $finish; end
        join
        #1_500_000;    // let "NRV OK\n" finish
        $display("CLK_HZ=%0d led=%h uart tail=\"%0s\"", CLK_HZ, led, line);
        if (led == 4'hF && line[8*7-1:0] == "NRV OK\n") $display("TEST PASSED");
        else $display("TEST FAILED");
        $finish;
    end
endmodule
