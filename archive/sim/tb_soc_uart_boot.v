`timescale 1ns/1ps

module tb_soc_uart_boot;
    reg clk;
    reg rst_n;
    
    wire uart_tx;
    reg  uart_rx;

    // Instantiate Top Level SoC
    soc_top_pipeline #(
        .ID_WIDTH(4)
    ) dut (
        .clk(clk),
        .rst_n(rst_n),
        .uart_tx(uart_tx),
        .uart_rx(uart_rx),
        
        // Tie off other physical interfaces for simulation
        .gpio_in(32'h0),
        .gpio_out(),
        .seg7_seg(),
        .seg7_an(),
        
        .sdram_clk(), .sdram_cke(), .sdram_cs_n(), .sdram_ras_n(), .sdram_cas_n(), .sdram_we_n(),
        .sdram_ba(), .sdram_addr(), .sdram_dq(), .sdram_dqm()
    );

    // Clock generation (50 MHz)
    initial begin
        clk = 0;
        forever #10 clk = ~clk;
    end

    // UART Bit-Banging Task (115200 Baud @ 50MHz = ~434 clks per bit)
    localparam BAUD_DELAY = 8680; // in ns
    task send_byte;
        input [7:0] data;
        integer i;
        begin
            uart_rx = 0; // Start bit
            #BAUD_DELAY;
            for (i=0; i<8; i=i+1) begin
                uart_rx = data[i];
                #BAUD_DELAY;
            end
            uart_rx = 1; // Stop bit
            #BAUD_DELAY;
        end
    endtask

    // File descriptor and binary buffer
    integer fd;
    integer file_size, i;
    reg [7:0] payload_mem [0:65535]; // Max 64KB test payload

    initial begin
        // Reset
        rst_n = 0;
        uart_rx = 1;
        #100;
        rst_n = 1;
        
        $display("[%0t] System Reset Released. BootROM should be running...", $time);
        
        // Wait a bit for BootROM to init
        #100000;
        
        // Read the binary payload from disk
        fd = $fopen("sw/payload.bin", "rb");
        if (fd == 0) begin
            $display("[%0t] ERROR: Could not open sw/payload.bin! Did you run make in sw/?", $time);
            $stop;
        end
        
        file_size = $fread(payload_mem, fd);
        $fclose(fd);
        $display("[%0t] Loaded %0d bytes from payload.bin", $time, file_size);
        
        $display("[%0t] Emulating flash_uart.py...", $time);
        
        // Send Magic 0xDEADBEEF (Little Endian)
        send_byte(8'hEF);
        send_byte(8'hBE);
        send_byte(8'hAD);
        send_byte(8'hDE);
        $display("[%0t] Sent Magic", $time);
        
        // Send Size (Little Endian)
        send_byte(file_size[7:0]);
        send_byte(file_size[15:8]);
        send_byte(file_size[23:16]);
        send_byte(file_size[31:24]);
        $display("[%0t] Sent Size", $time);
        
        // Send Payload
        $display("[%0t] Streaming Payload...", $time);
        for (i = 0; i < file_size; i = i + 1) begin
            send_byte(payload_mem[i]);
            if (i % 256 == 0 && i > 0) $display("[%0t] Sent %0d bytes...", $time, i);
        end
        
        $display("[%0t] Transmission complete. AI Model is now executing on SoC!", $time);
        
        // Let it run for a while
        #5000000;
        $display("[%0t] Testbench finished.", $time);
        $stop;
    end

    // Monitor UART TX from SoC
    reg [7:0] rx_byte;
    integer bit_idx;
    initial begin
        forever begin
            @(negedge uart_tx); // Wait for start bit
            #(BAUD_DELAY/2); // Sample at middle of bit
            if (uart_tx == 0) begin
                #(BAUD_DELAY);
                for (bit_idx=0; bit_idx<8; bit_idx=bit_idx+1) begin
                    rx_byte[bit_idx] = uart_tx;
                    #(BAUD_DELAY);
                end
                // Only print valid ASCII chars to avoid simulation console spam
                if (rx_byte >= 32 && rx_byte <= 126 || rx_byte == 10 || rx_byte == 13)
                    $write("%c", rx_byte);
            end
        end
    end

endmodule
