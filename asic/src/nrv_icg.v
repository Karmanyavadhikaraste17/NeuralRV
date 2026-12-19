// =============================================================================
// Module Name:   nrv_icg  (ASIC variant of rtl/npu_v2/nrv_icg.v, same ports)
// Purpose:       Integrated clock gate for the per-row clock of nrv_vmm_row
//                (only instantiated when `NRV_ASIC is defined).
//                `NRV_ICG_SKY130 -> sky130_fd_sc_hd__sdlclkp_1 (latch + AND)
//                `NRV_ICG_GF180  -> gf180mcu_fd_sc_mcu7t5v0__icgtp_1
//                otherwise       -> behavioural latch model (RTL simulation)
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module nrv_icg (
    input  wire clk,
    input  wire en,
    input  wire test_en,
    output wire gclk
);
`ifdef NRV_ICG_SKY130
    sky130_fd_sc_hd__sdlclkp_1 u_icg (.CLK(clk), .GATE(en), .SCE(test_en), .GCLK(gclk));
`elsif NRV_ICG_GF180
    gf180mcu_fd_sc_mcu7t5v0__icgtp_1 u_icg (.CLK(clk), .E(en), .TE(test_en), .Q(gclk));
`else
    reg en_latched;
    /* verilator lint_off LATCH */
    /* verilator lint_off COMBDLY */
    always @(clk or en or test_en) begin
        if (!clk)
            en_latched <= en | test_en;
    end
    /* verilator lint_on COMBDLY */
    /* verilator lint_on LATCH */
    assign gclk = clk & en_latched;
`endif
endmodule

`default_nettype wire
