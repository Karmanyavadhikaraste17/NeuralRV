module fpga_top_de2_115 (
    input  wire CLOCK_50,
    input  wire [0:0] KEY,    // KEY[0] is reset
    
    // UART
    output wire UART_TXD,
    input  wire UART_RXD,
    
    // LEDs
    output wire [3:0] LEDG,
    inout  wire DHT_PIN
);

    wire clk = CLOCK_50;
    wire rst_n = KEY[0];
    
    wire [31:0] gpio_out;
    wire [31:0] gpio_oe;
    wire [31:0] gpio_in;

    soc_top_pipeline #(
        .ID_WIDTH(4),
        .CACHE_SETS(2),
        .CACHE_WAYS(2),
        .DMEM_WORDS(128)
    ) u_soc (
        .clk(clk),
        .rst_n(rst_n),
        .uart_tx(UART_TXD),
        .uart_rx(UART_RXD),
        
        .gpio_in(gpio_in),
        .gpio_oe(gpio_oe),
        .gpio_out(gpio_out),
        
        // Tied off Peripherals
        .seg7_seg(), .seg7_an(),
        .sdram_clk(), .sdram_cke(), .sdram_cs_n(), .sdram_ras_n(), .sdram_cas_n(), .sdram_we_n(),
        .sdram_ba(), .sdram_addr(), .sdram_dq(), .sdram_dqm()
    );

    assign LEDG = gpio_out[3:0];
    
    assign DHT_PIN = gpio_oe[4] ? gpio_out[4] : 1'bz;
    assign gpio_in = {27'd0, DHT_PIN, 4'd0};

endmodule





