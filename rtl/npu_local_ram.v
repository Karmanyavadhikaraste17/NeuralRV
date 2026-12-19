// =============================================================================
// Module Name:   npu_local_ram
// Subsystem:     Neural Processing Unit (NPU) / Acceleration Subsystem
// Architecture:  True Dual-Port Synchronous Embedded RAM (Ping-Pong Buffer)
// Purpose:       Provides 2 KB (512 x 32-bit words) of high-speed on-chip SRAM
//                storage partitioned into two 1 KB ping-pong buffers:
//                  - Buffer 0: Word Addresses 0x000 - 0x0FF (Offsets 0x000 - 0x3FC)
//                  - Buffer 1: Word Addresses 0x100 - 0x1FF (Offsets 0x400 - 0x7FC)
//                Enables continuous compute/load concurrency: while Port A handles
//                DMA transfers or CPU register accesses, Port B simultaneously feeds
//                weights and activations to the systolic array and writes back
//                quantized accumulation results without bus contention.
// Read Latency:  1 clock cycle.
// Clock/Reset:   - clk: Synchronous core clock
//                - No hardware reset on memory array cells.
// Interfaces:    - Port A: Connected to AXI4 Slave / DMA Engine (ena_A, we_A, addr_A, din_A, dout_A)
//                - Port B: Connected to NPU Compute Engine (ena_B, we_B, addr_B, din_B, dout_B)
// Parameters:    None
// =============================================================================

`timescale 1ns/1ps

module npu_local_ram (
    input  wire        clk,    // Core system clock
    
    // =========================================================================
    // Port A: CPU / AXI4 Slave & DMA Memory Channel
    // =========================================================================
    input  wire        ena_A,  // Port A clock enable strobe
    input  wire        we_A,   // Port A write enable (1=Write, 0=Read)
    input  wire [8:0]  addr_A, // 9-bit word address (0 to 511 words)
    input  wire [31:0] din_A,  // 32-bit write data payload
    output wire [31:0] dout_A, // 32-bit registered read data payload
    
    // =========================================================================
    // Port B: NPU Compute & Hardware Controller Channel
    // =========================================================================
    input  wire        ena_B,  // Port B clock enable strobe
    input  wire        we_B,   // Port B write enable (1=Write, 0=Read)
    input  wire [8:0]  addr_B, // 9-bit word address (0 to 511 words)
    input  wire [31:0] din_B,  // 32-bit write data payload
    output wire [31:0] dout_B  // 32-bit registered read data payload
);

    // -------------------------------------------------------------------------
    // Dual-Port Embedded Memory Array: 512 words x 32 bits = 2048 bytes (2 KB)
    // Inferred as dedicated Block RAM (Altera M9K / Xilinx BRAM) during synthesis.
    // Unconditional synchronous read per port + external read-hold mux ensures
    // Quartus Cyclone IV infers altsyncram M9K while preserving exact ena_A/B
    // read-data hold semantics.
    // -------------------------------------------------------------------------
    reg [31:0] ram [0:511];
    reg [31:0] q_A, q_B;
    reg        rd_A_d, rd_B_d;
    reg [31:0] hold_A, hold_B;

    // Port A Synchronous Process (CPU / AXI4 / DMA)
    always @(posedge clk) begin
        if (ena_A && we_A) begin
            ram[addr_A] <= din_A;
        end
        q_A <= ram[addr_A];
    end

    // Port B Synchronous Process (NPU Systolic Compute Engine)
    always @(posedge clk) begin
        if (ena_B && we_B) begin
            ram[addr_B] <= din_B;
        end
        q_B <= ram[addr_B];
    end

    always @(posedge clk) begin
        rd_A_d <= ena_A && !we_A;
        if (rd_A_d) hold_A <= q_A;
        rd_B_d <= ena_B && !we_B;
        if (rd_B_d) hold_B <= q_B;
    end

    assign dout_A = rd_A_d ? q_A : hold_A;
    assign dout_B = rd_B_d ? q_B : hold_B;

endmodule
