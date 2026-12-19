`timescale 1ps/1ps
// Behavioural stand-in for the Intel altera_mf 'altpll' primitive, used ONLY
// by the open-source regression to exercise the NEURALRV_USE_ALTPLL path of
// fpga_top_pipeline (parameter plumbing, lock-gated reset, CLK_HZ -> UART).
// clk[0] = inclk[0] * clk0_multiply_by / clk0_divide_by, free-running,
// 'locked' rises after 64 output cycles. Not a timing model.
module altpll #(
    parameter bandwidth_type = "AUTO",
    parameter integer clk0_multiply_by = 1,
    parameter integer clk0_divide_by = 1,
    parameter integer clk0_duty_cycle = 50,
    parameter clk0_phase_shift = "0",
    parameter compensate_clock = "CLK0",
    parameter integer inclk0_input_frequency = 20000,   // ps
    parameter intended_device_family = "Cyclone IV E",
    parameter lpm_hint = "",
    parameter lpm_type = "altpll",
    parameter operation_mode = "NORMAL",
    parameter pll_type = "AUTO",
    parameter integer width_clock = 5
) (
    input  wire [1:0]             inclk,
    input  wire                   areset,
    output wire [width_clock-1:0] clk,
    output reg                    locked
);
    localparam real HALF_PS = (inclk0_input_frequency * 1.0 * clk0_divide_by) / (2.0 * clk0_multiply_by);
    reg c0 = 1'b0;
    integer n = 0;
    initial begin
        locked = 1'b0;
        @(posedge inclk[0]);
        forever #(HALF_PS) c0 = ~c0;
    end
    always @(posedge c0 or posedge areset)
        if (areset) begin n <= 0; locked <= 1'b0; end
        else if (n < 64) n <= n + 1;
        else locked <= 1'b1;
    assign clk = {{(width_clock-1){1'b0}}, c0};
endmodule
