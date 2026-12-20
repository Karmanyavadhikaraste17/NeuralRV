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
    output wire [31:0] dout_A, // 32-bit registered read data payload (holds until the next read)
    
    // =========================================================================
    // Port B: NPU Compute & Hardware Controller Channel
    // =========================================================================
    input  wire        ena_B,  // Port B clock enable strobe
    input  wire        we_B,   // Port B write enable (1=Write, 0=Read)
    input  wire [8:0]  addr_B, // 9-bit word address (0 to 511 words)
    input  wire [31:0] din_B,  // 32-bit write data payload
    output wire [31:0] dout_B  // 32-bit registered read data payload (holds until the next read)
);

    // -------------------------------------------------------------------------
    // Dual-Port Embedded Memory Array: 512 words x 32 bits = 2048 bytes (2 KB)
    // Inferred as dedicated Block RAM (Altera M9K / Xilinx BRAM) during synthesis.
    // -------------------------------------------------------------------------
    reg [31:0] ram [0:511];

    // -------------------------------------------------------------------------
    // FIX (Dec 2026, found by the first Quartus compile of the DE2-115 top):
    // the read used to be "if (ena) if (we) write else dout <= ram[addr]", i.e. a
    // read *enable* folded into the RAM output register. Quartus 24.1 did not map
    // that to an M9K output register (the array became logic + an asynchronous
    // read). Now each port reads unconditionally and synchronously (plain block-RAM
    // template), and the "dout only changes on a read" behaviour of the old
    // module is rebuilt outside the RAM: rd_* remembers that the last cycle was a
    // read, hold_* keeps the last read value. Cycle-for-cycle identical outputs.
    // -------------------------------------------------------------------------
    reg [31:0] q_A, q_B, hold_A, hold_B;
    reg        rd_A, rd_B;

    always @(posedge clk) begin                 // Port A (CPU / AXI4 / DMA)
        if (ena_A && we_A)
            ram[addr_A] <= din_A;
        q_A <= ram[addr_A];
    end

    always @(posedge clk) begin                 // Port B (NPU engine)
        if (ena_B && we_B)
            ram[addr_B] <= din_B;
        q_B <= ram[addr_B];
    end

    always @(posedge clk) begin                 // hold registers (outside the RAM)
        rd_A <= ena_A & ~we_A;
        rd_B <= ena_B & ~we_B;
        if (rd_A) hold_A <= q_A;
        if (rd_B) hold_B <= q_B;
    end

    assign dout_A = rd_A ? q_A : hold_A;
    assign dout_B = rd_B ? q_B : hold_B;

endmodule
