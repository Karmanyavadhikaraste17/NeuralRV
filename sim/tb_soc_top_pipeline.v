`timescale 1ns/1ps

module tb_soc_top_pipeline;
    reg clk;
    reg rst_n;

    // GPIO output
    wire [31:0] gpio_out;
    
    // UART signals
    wire uart_tx;
    reg  uart_rx;

    // Instantiate Top
    soc_top_pipeline #(
        .CLK_FREQ(12500000)
    ) dut (
        .clk(clk),
        .rst_n(rst_n),
        .gpio_in(32'd0),
        .gpio_out(gpio_out),
        .uart_tx(uart_tx),
        .uart_rx(uart_rx)
    );

    // Clock gen: 12.5 MHz -> 80ns period (40ns half-period)
    initial clk = 0;
    always #40 clk = ~clk;

    // Load DMEM with rodata mirror
    initial begin
        #1;
        $readmemh("program.hex", dut.u_dmem.u_mem.mem);
        $display("CHECK: mem[547] = %h", dut.u_dmem.u_mem.mem[547]);
    end

    // Dump VCD
    initial begin
        $dumpfile("wave_nn_inference.vcd");
        $dumpvars(0, tb_soc_top_pipeline);
    end

    // ASCII Decoder for UART TX
    reg [7:0] rx_byte;
    integer bit_idx;
    real BAUD_BIT_PERIOD = 8640.0; // 115200 baud for 12.5MHz
    
    initial begin
        rx_byte = 0;
        forever begin
            @(negedge uart_tx);
            #(BAUD_BIT_PERIOD + BAUD_BIT_PERIOD/2.0); // start bit + half
            for (bit_idx=0; bit_idx<8; bit_idx=bit_idx+1) begin
                rx_byte[bit_idx] = uart_tx;
                #(BAUD_BIT_PERIOD);
            end
            if (rx_byte == 8'h0A || rx_byte == 8'h0D) begin
                // Ignore newline in simulation log if you want, or print
                $write("\n# [UART TX] ");
            end else begin
                $write("[%02h]", rx_byte);
            end
        end
    end

    // Main sequence
    initial begin
        rst_n = 0;
        uart_rx = 1;
        repeat (10) @(posedge clk);
        rst_n = 1;

        $display("==========================================================");
        $display(" RISC-V SoC + NPU -> Neural Network Inference Test");
        $display("==========================================================");

        // Wait for firmware to assert ALL LEDS ON
        wait(gpio_out == 32'h0000000F);
        
        $display("\n\n==========================================================");
        $display(" RESULT: PASS -> Neural Network inference is WORKING!");
        $display("==========================================================");
        $finish;
    end
    
    // Timeout
    initial begin
        #100_000_000;
        $display("\n\nTIMEOUT!");
        $finish;
    end
endmodule
