// =============================================================================
// Module Name: fpga_top_pipeline
// Subsystem:   Board-level top for the Terasic DE2-115 (Cyclone IV E EP4CE115F29C7)
//
// Clocking (REWORKED Dec 2026):
//   The previous version derived clk_sys from bit 1 of a 2-bit counter on
//   CLOCK_50. A flip-flop output used as a clock is routed on general fabric
//   (not a global clock network), has unconstrained skew to everything clocked
//   by CLOCK_50, and Quartus treats it as an unconstrained generated clock
//   unless the .sdc says otherwise. It is now replaced by:
//
//   * NEURALRV_USE_ALTPLL defined (set in synth/NeuralRV_DE2_115.qsf):
//       an ALTPLL (Cyclone IV) generates clk_sys = CLK_HZ from CLOCK_50 on a
//       global network; reset is held until the PLL reports lock.
//   * not defined (simulation, Verilator/Yosys lint, other vendors):
//       clk_sys = CLOCK_50 directly. CLK_HZ must then equal CLK_IN_HZ;
//       a simulation-time error is raised otherwise.
//
//   CLK_HZ is propagated to the SoC so the UART baud divisor (and anything
//   else that depends on frequency) follows the real clock. Firmware must use
//   the same value (soc.h CLK_HZ / SystemCoreClock).
//
// Reset: KEY0 (active low) AND pll_locked -> 3-stage rst_sync in clk_sys.
//
// Parameters:
//   CLK_IN_HZ    board oscillator (50 MHz)
//   CLK_HZ       system clock produced by the PLL (default 25 MHz; must be
//                verified by Quartus STA -- see docs/BOARD_STEPS_QUARTUS.md)
//   CACHE_SETS   L1 I/D sets (16 = 512 B per cache). The caches are built from
//                registers, so lowering this is the quickest area/timing knob.
//   FIRMWARE_HEX $readmemh image for IMEM (and the DMEM rodata mirror)
// =============================================================================

`timescale 1ns/1ps

module fpga_top_pipeline #(
    parameter integer CLK_IN_HZ    = 50_000_000,
    parameter integer CLK_HZ       = 25_000_000,
    parameter integer BAUD_RATE    = 115200,
    parameter integer CACHE_SETS   = 16,          // L1 sets per cache (the archived DE2 top used 2)
    parameter         FIRMWARE_HEX = "program.hex"
) (
    input  wire       clk_50mhz,       // CLOCK_50
    input  wire       btn_rst_n,       // KEY0, active low
    output wire [3:0] led,             // LEDG[3:0]
    input  wire       sensor_in,       // digital sensor / switch input -> GPIO_IN[8]
    output wire       uart_txd,        // RS-232 TXD
    input  wire       uart_rxd,        // RS-232 RXD
    output wire [6:0] HEX0, HEX1, HEX2, HEX3,
    output wire [6:0] HEX4, HEX5, HEX6, HEX7
`ifdef NRV_BOARD_I2C
    // Sensor / power-monitor I2C bus (Dec 2026): open-drain, GPIO16 = SCL, GPIO17 = SDA.
    // Pins on the DE2-115 GPIO header: see synth/NeuralRV_DE2_115.qsf (NRV_BOARD_I2C block).
    , inout wire      i2c_scl,
    inout  wire       i2c_sda
`endif
);

    // -------------------------------------------------------------------------
    // Clock generation
    // -------------------------------------------------------------------------
    wire clk_sys;
    wire pll_locked;

`ifdef NEURALRV_USE_ALTPLL
    // Reduce CLK_HZ / CLK_IN_HZ to the smallest integer ratio
    function integer gcd(input integer a, input integer b);
        integer x, y, t;
        begin
            x = a; y = b;
            while (y != 0) begin t = x % y; x = y; y = t; end
            gcd = x;
        end
    endfunction
    localparam integer G       = gcd(CLK_HZ, CLK_IN_HZ);
    localparam integer PLL_MUL = CLK_HZ / G;
    localparam integer PLL_DIV = CLK_IN_HZ / G;
    localparam integer IN_PS   = 1_000_000_000 / (CLK_IN_HZ / 1000);   // 20000 ps for 50 MHz

    wire [4:0] pll_clk;
    altpll #(
        .bandwidth_type          ("AUTO"),
        .clk0_multiply_by        (PLL_MUL),
        .clk0_divide_by          (PLL_DIV),
        .clk0_duty_cycle         (50),
        .clk0_phase_shift        ("0"),
        .compensate_clock        ("CLK0"),
        .inclk0_input_frequency  (IN_PS),
        .intended_device_family  ("Cyclone IV E"),
        .lpm_hint                ("CBX_MODULE_PREFIX=neuralrv_pll"),
        .lpm_type                ("altpll"),
        .operation_mode          ("NORMAL"),
        .pll_type                ("AUTO"),
        .width_clock             (5)
    ) u_pll (
        .inclk  ({1'b0, clk_50mhz}),
        .areset (1'b0),
        .clk    (pll_clk),
        .locked (pll_locked)
    );
    assign clk_sys = pll_clk[0];
`else
    assign clk_sys    = clk_50mhz;
    assign pll_locked = 1'b1;
    // synthesis translate_off
    initial if (CLK_HZ != CLK_IN_HZ)
        $display("ERROR: fpga_top_pipeline: CLK_HZ=%0d needs the ALTPLL (define NEURALRV_USE_ALTPLL) or CLK_HZ=%0d",
                 CLK_HZ, CLK_IN_HZ);
    // synthesis translate_on
`endif

    // -------------------------------------------------------------------------
    // Reset: asynchronous assert, synchronous de-assert in clk_sys
    // -------------------------------------------------------------------------
    wire rst_n_sync;
    rst_sync #(.STAGES(3)) u_rst_sys (
        .clk      (clk_sys),
        .rst_n_in (btn_rst_n & pll_locked),
        .rst_n_out(rst_n_sync)
    );

    // -------------------------------------------------------------------------
    // GPIO pad mapping
    // -------------------------------------------------------------------------
    wire [31:0] gpio_oe, gpio_out, gpio_in;
    assign led     = gpio_out[3:0];
`ifdef NRV_BOARD_I2C
    // open drain: a pin is driven low only when DIR = 1 and OUT = 0, otherwise released
    // (pull-ups on the sensor boards). Its level is read back through GPIO.IN.
    assign i2c_scl = (gpio_oe[16] & ~gpio_out[16]) ? 1'b0 : 1'bz;
    assign i2c_sda = (gpio_oe[17] & ~gpio_out[17]) ? 1'b0 : 1'bz;
    assign gpio_in = {14'd0, i2c_sda, i2c_scl, 7'd0, sensor_in, 8'd0};
`else
    assign gpio_in = {23'd0, sensor_in, 8'd0};   // sensor_in is synchronised inside gpio.v
`endif

    wire        uart_irq, timer_irq, npu_irq;
    wire [63:0] cycle_count, instr_count;

    soc_top_pipeline #(
        .FIRMWARE_HEX (FIRMWARE_HEX),
        .CLK_FREQ     (CLK_HZ),
        .BAUD_RATE    (BAUD_RATE),
        .CACHE_SETS   (CACHE_SETS)
    ) u_soc (
        .clk(clk_sys), .rst_n(rst_n_sync),
        .gpio_oe(gpio_oe), .gpio_out(gpio_out), .gpio_in(gpio_in),
        .uart_tx(uart_txd), .uart_rx(uart_rxd),
        .hex0(HEX0), .hex1(HEX1), .hex2(HEX2), .hex3(HEX3),
        .hex4(HEX4), .hex5(HEX5), .hex6(HEX6), .hex7(HEX7),
        .uart_irq(uart_irq), .timer_irq(timer_irq), .npu_irq(npu_irq),
        .cycle_count(cycle_count), .instr_count(instr_count)
    );

    wire _unused_ok = &{1'b0, gpio_oe, gpio_out[31:4], uart_irq, timer_irq, npu_irq,
                        cycle_count, instr_count, 1'b0};

endmodule
