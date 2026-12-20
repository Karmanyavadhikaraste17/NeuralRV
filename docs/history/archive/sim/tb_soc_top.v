// -----------------------------------------------------------------------
// tb_soc_top.v - simulation testbench for soc_top.
// Run with (from the rtl/ and sim/ dirs, program.hex must be visible):
//   iverilog -o sim.out -I ../rtl ../rtl/*.v tb_soc_top.v
//   vvp sim.out
//   gtkwave wave.vcd   (optional, to view signals)
// -----------------------------------------------------------------------
`timescale 1ns/1ps

module tb_soc_top;
    reg clk = 0;
    reg rst_n = 0;
    wire [31:0] gpio_oe;
    wire [31:0] gpio_out;
    wire [31:0] gpio_in;

    reg sensor_val = 1'b1;
    assign gpio_in = {23'd0, sensor_val, 8'd0};
    wire [3:0] leds = gpio_out[3:0];

    soc_top #(
        .IMEM_WORDS(256),
        .DMEM_WORDS(256),
        .GPIO_WIDTH(32),
        .FIRMWARE_HEX("../sw/program.hex")
    ) dut (
        .clk(clk),
        .rst_n(rst_n),
        .gpio_oe(gpio_oe),
        .gpio_out(gpio_out),
        .gpio_in(gpio_in)
    );

    // 100 MHz-equivalent clock (period arbitrary in sim)
    always #5 clk = ~clk;

    initial begin
        $dumpfile("wave.vcd");
        $dumpvars(0, tb_soc_top);

        rst_n = 0;
        repeat (4) @(posedge clk);
        rst_n = 1;

        // let it run with sensor high, expect LEDs (leds) = 0x3
        repeat (20000) @(posedge clk);
        if (leds !== 4'h3)
            $display("FAIL: expected LEDs=0x3 with sensor=1, got %h", leds);
        else
            $display("PASS: LEDs=0x3 with sensor=1");

        // flip the sensor, expect LEDs to follow on the next poll
        sensor_val = 1'b0;
        repeat (3500000) @(posedge clk);
        if (leds !== 4'hC)
            $display("FAIL: expected LEDs=0xC with sensor=0, got %h", leds);
        else
            $display("PASS: LEDs=0xC with sensor=0");

        $display("Simulation complete.");
        $finish;
    end

    // safety timeout
    initial begin
        #80_000_000;
        $display("TIMEOUT");
        $finish;
    end
endmodule
