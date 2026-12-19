// =============================================================================
// Module Name:   nrv_icg
// Subsystem:     NeuralRV NPU v2 (adaptive VMM) - low-power infrastructure
// Purpose:       Behavioral model of an integrated clock-gating (ICG) cell:
//                a negative-level latch on the enable followed by an AND gate
//                (glitch-free, the structure of e.g. a standard-cell CKLNQD /
//                sky130_fd_sc_hd__dlclkp). ONLY used when `NRV_ASIC is defined;
//                in the FPGA flow every register bank uses a clock ENABLE on the
//                free-running clock instead (never a gated clock on FPGA).
//                For a real ASIC flow, replace the body with the library ICG
//                cell (keep the port list) so STA/CTS recognise it.
// Ports:         clk     - free-running clock
//                en      - functional enable (sampled while clk is low)
//                test_en - scan/test override (tie 0 in functional mode)
//                gclk    - gated clock
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module nrv_icg (
    input  wire clk,
    input  wire en,
    input  wire test_en,
    output wire gclk
);
    reg en_latched;

    // Transparent-low latch: enable can only change while clk is low, so the
    // AND gate below never produces a glitch / truncated pulse.
    /* verilator lint_off LATCH */
    /* verilator lint_off COMBDLY */
    always @(clk or en or test_en) begin
        if (!clk)
            en_latched <= en | test_en;
    end
    /* verilator lint_on COMBDLY */
    /* verilator lint_on LATCH */

    assign gclk = clk & en_latched;
endmodule

`default_nettype wire
