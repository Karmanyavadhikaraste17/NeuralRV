// =============================================================================
// Module Name:   nrv_clk_gate
// Subsystem:     Low-power infrastructure (power-management unit, Dec 2026)
// Purpose:       Block-level clock gate controlled by the PMU (rtl/axi4_pmu_slave.v).
//
//   `NRV_ASIC defined : negative-level latch on the enable + AND gate, i.e. the
//                       structure of a standard-cell ICG (sky130_fd_sc_hd__dlclkp,
//                       gf180mcu_fd_sc_mcu7t5v0__icgtp, ...). For a real flow,
//                       replace the body by the library cell (keep the ports).
//   otherwise (FPGA)  : gclk = clk. A gated clock in the FPGA fabric would create
//                       a new, skewed clock domain, so on the DE2-115 the PMU
//                       clock enables only drive the activity accounting (and the
//                       CPU1 halt, which uses the pipeline stall = a real clock
//                       enable). Measured FPGA power therefore does NOT drop when
//                       a block is "gated"; see docs/ENERGY_METHOD.md. Cyclone IV
//                       global clock-control blocks (ALTCLKCTRL with ena) could
//                       gate a whole global net glitch-free; not done here.
// Ports:         clk  - free-running clock
//                en   - functional enable (sampled while clk is low on ASIC)
//                gclk - gated clock
// =============================================================================
`timescale 1ns/1ps

module nrv_clk_gate (
    input  wire clk,
    input  wire en,
    output wire gclk
);
`ifdef NRV_ASIC
    reg en_l;
    /* verilator lint_off LATCH */
    /* verilator lint_off COMBDLY */
    always @(clk or en) if (!clk) en_l <= en;
    /* verilator lint_on COMBDLY */
    /* verilator lint_on LATCH */
    assign gclk = clk & en_l;
`else
    assign gclk = clk;
    wire _unused_ok = &{1'b0, en, 1'b0};
`endif
endmodule
