// -----------------------------------------------------------------------
// fpga_top_pipeline.v — FPGA pin-level wrapper with reset synchronizer
//                       and clock divider for timing closure
//
// 50 MHz input → 12.5 MHz system clock (divide by 4)
// This ensures the pipelined CPU meets timing requirements.
// -----------------------------------------------------------------------
module fpga_top_pipeline (
    input  wire       clk_50mhz,
    input  wire       btn_rst_n,       // active-low reset button (KEY0)
    output wire [3:0] led,             // physical LEDs (active high)
    input  wire       sensor_in,       // digital sensor / switch
    output wire       uart_txd,        // UART TX
    input  wire       uart_rxd,        // UART RX
    // 7-Segment Displays
    output wire [6:0] HEX0, HEX1, HEX2, HEX3,
    output wire [6:0] HEX4, HEX5, HEX6, HEX7
);

    // Synchronize reset release before it reaches the divider.  The button
    // can assert reset asynchronously, but it is released on clk_50mhz so
    // the generated system clock cannot start in an indeterminate state.
    wire rst_50_n;
    rst_sync #(.STAGES(3)) u_rst_50 (
        .clk(clk_50mhz), .rst_n_in(btn_rst_n), .rst_n_out(rst_50_n)
    );

    // ---- Clock Divider: 50 MHz → 12.5 MHz (÷4) ----
    reg [1:0] clk_div;
    always @(posedge clk_50mhz or negedge rst_50_n) begin
        if (!rst_50_n) clk_div <= 2'd0;
        else            clk_div <= clk_div + 2'd1;
    end
    wire clk_sys = clk_div[1]; // 12.5 MHz

    // Synchronize the async reset button on the SYSTEM clock domain
    wire rst_n_sync;
    rst_sync #(.STAGES(3)) u_rst_sys (
        .clk(clk_sys), .rst_n_in(rst_50_n), .rst_n_out(rst_n_sync)
    );

    wire [31:0] gpio_oe, gpio_out, gpio_in;

    assign led     = gpio_out[3:0];
    assign gpio_in = {23'd0, sensor_in, 8'd0};

    // Unused outputs — just declare so synth doesn't warn
    wire        uart_irq, timer_irq, npu_irq;
    wire [63:0] cycle_count, instr_count;

    soc_top_pipeline #(
        .FIRMWARE_HEX("../sim/program.hex"),
        .CLK_FREQ(12_500_000),     // ← Updated for 12.5 MHz
        .BAUD_RATE(115200)
    ) u_soc (
        .clk(clk_sys),             // ← Slow clock instead of 50 MHz
        .rst_n(rst_n_sync),
        .gpio_oe(gpio_oe),
        .gpio_out(gpio_out),
        .gpio_in(gpio_in),
        .uart_tx(uart_txd),
        .uart_rx(uart_rxd),
        .hex0(HEX0), .hex1(HEX1), .hex2(HEX2), .hex3(HEX3),
        .hex4(HEX4), .hex5(HEX5), .hex6(HEX6), .hex7(HEX7),
        .uart_irq(uart_irq),
        .timer_irq(timer_irq),
        .npu_irq(npu_irq),
        .cycle_count(cycle_count),
        .instr_count(instr_count)
    );

endmodule
