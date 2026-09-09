// -----------------------------------------------------------------------
// fpga_top.v - top-level wrapper for real hardware.
//
// Maps physical FPGA pins onto the SoC's generic gpio_pins bus:
//   gpio_pins[3:0] -> 4 onboard LEDs        (outputs, set by firmware)
//   gpio_pins[8]   -> sensor / switch input (input, read by firmware)
// All other gpio_pins[] bits are left unconnected (available for you to
// wire to more LEDs, buttons, or a digital sensor as needed).
//
// Example: Digilent Basys3 (Artix-7, 100 MHz clock, active-low btn rst).
// See constraints/basys3.xdc for the matching pin assignments.
// -----------------------------------------------------------------------
module fpga_top (
    input  wire clk_100mhz,
    input  wire btn_rst_n,       // active-low reset button
    output wire [3:0] led,       // physical LEDs
    input  wire sensor_in        // digital sensor / switch input
);
    // ---------------------------------------------------------------
    // This is the one place in the whole design where a physical pin
    // is allowed to be resolved. Every bit of the GPIO peripheral's
    // OE/OUT/IN triplet is bound here according to what is ACTUALLY
    // wired on this board - not according to what firmware promises
    // to do.
    // ---------------------------------------------------------------
    wire [31:0] gpio_oe;
    wire [31:0] gpio_out;
    wire [31:0] gpio_in;

    // LEDs (bits [3:0]): dedicated physical output-only pins. Driven
    // straight from gpio_out. There is no external driver on this
    // net, so gpio_oe isn't even needed here - a genuine multi-driver
    // conflict is structurally impossible.
    assign led = gpio_out[3:0];

    // Sensor (bit [8]): dedicated physical input-only pin. Only
    // gpio_in[8] is connected; gpio_out[8]/gpio_oe[8] are left
    // deliberately unconnected because no physical driver exists for
    // this bit on this board. Even if firmware were to (incorrectly)
    // set DIR[8]=1, there is nothing at the pad for it to drive -
    // the conflict is eliminated by construction, not by convention.
    // All other bits have no physical pin on this board wrapper, so
    // their gpio_in is simply tied off.
    assign gpio_in = {23'd0, sensor_in, 8'd0};

    soc_top #(
        .FIRMWARE_HEX("program.hex")
    ) u_soc (
        .clk(clk_100mhz),
        .rst_n(btn_rst_n),
        .gpio_oe(gpio_oe),
        .gpio_out(gpio_out),
        .gpio_in(gpio_in)
    );

endmodule
