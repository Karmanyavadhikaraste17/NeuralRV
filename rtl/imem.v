// =============================================================================
// Module Name:   imem
// Subsystem:     Memory Subsystem / Instruction Memory (ROM/BRAM)
// Architecture:  Synchronous Single-Port FPGA Block RAM / ROM Architecture
// Purpose:       Provides on-chip instruction storage for the RISC-V processor.
//                Implements synchronous, registered-output memory designed to infer
//                dedicated embedded Block RAM (M9K / BRAM) across Altera/Intel
//                and Xilinx synthesis toolchains. Initialized with firmware binary
//                hex image via $readmemh.
// Read Latency:  1 clock cycle (address sampled on cycle N, rdata valid on cycle N+1).
// Clock/Reset:   - clk: System clock
//                - Pure synchronous memory array; no reset on array cells.
// Interfaces:    - en:    Synchronous read enable gate
//                - addr:  32-bit byte address from CPU fetch / AXI slave
//                - rdata: 32-bit synchronous instruction word output
// Parameters:    - DEPTH_WORDS: Memory capacity in 32-bit words (default 1024 = 4KB)
//                - HEXFILE:     Initial firmware hex image filename (default "program.hex")
// =============================================================================

`timescale 1ns/1ps

module imem #(
    parameter DEPTH_WORDS = 1024,          // Memory capacity in 32-bit words
    parameter HEXFILE     = "program.hex"  // Path to firmware initialization hex file
) (
    input  wire        clk,   // Core memory clock
    input  wire        en,    // Synchronous memory access enable strobe
    input  wire [31:0] addr,  // 32-bit byte-addressed memory pointer
    output reg  [31:0] rdata  // 32-bit registered instruction payload output
);

    // -------------------------------------------------------------------------
    // Architectural Storage Array
    // -------------------------------------------------------------------------
    reg [31:0] mem [0:DEPTH_WORDS-1];

    // Load initial program contents from hexadecimal image file
    initial begin
        $readmemh(HEXFILE, mem);
    end

    // -------------------------------------------------------------------------
    // Synchronous Read Process (Infers FPGA Dedicated Block RAM)
    // -------------------------------------------------------------------------
    // The read access is strictly gated by 'en'. This ensures the output register
    // only updates when a request is accepted by the AXI slave wrapper, preventing
    // inflight or unaccepted read transactions from corrupting pending data.
    always @(posedge clk) begin
        if (en)
            rdata <= mem[addr[$clog2(DEPTH_WORDS)+1:2]];
    end

endmodule
