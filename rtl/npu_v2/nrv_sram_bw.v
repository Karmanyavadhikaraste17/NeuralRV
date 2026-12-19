// =============================================================================
// Module Name:   nrv_sram_bw
// Subsystem:     NeuralRV NPU v2
// Purpose:       Simple dual-port (1W + 1R) synchronous SRAM with byte-write
//                enables. Infers block/distributed RAM on FPGA; replace with a
//                compiled SRAM macro (e.g. OpenRAM / sky130 sram) for ASIC.
//                Read data is registered (1-cycle latency) and HOLDS its value
//                while re_ is low (the sequencer relies on this).
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module nrv_sram_bw #(
    parameter integer DEPTH  = 256,
    parameter integer NBYTES = 4,
    parameter integer AW     = 8
) (
    input  wire                  clk,
    input  wire [NBYTES-1:0]     we,       // byte write enables
    input  wire [AW-1:0]         waddr,
    input  wire [8*NBYTES-1:0]   wdata,
    input  wire                  re,
    input  wire [AW-1:0]         raddr,
    output reg  [8*NBYTES-1:0]   rdata
);
    reg [8*NBYTES-1:0] mem [0:DEPTH-1];
    integer b;
    // power-on contents = 0 (FPGA BRAM init value; ignored by ASIC macros)
    integer ii;
    initial begin
        for (ii = 0; ii < DEPTH; ii = ii + 1) mem[ii] = {8*NBYTES{1'b0}};
        rdata = {8*NBYTES{1'b0}};
    end
    always @(posedge clk) begin
        for (b = 0; b < NBYTES; b = b + 1)
            if (we[b]) mem[waddr][8*b +: 8] <= wdata[8*b +: 8];
        if (re) rdata <= mem[raddr];
    end
endmodule

`default_nettype wire
