// =============================================================================
// Module Name:   data_mem
// Subsystem:     Memory Subsystem / On-Chip Data Memory (SRAM/BRAM)
// Architecture:  Synchronous Single-Port RAM with Byte-Write Enables
// Purpose:       Provides fast on-chip random access memory storage for CPU data
//                loads and stores. Features independent per-byte write enables
//                (wstrb[3:0]) to support standard byte, halfword, and word store
//                instructions (SB, SH, SW). Inferred as true dual-port or single-port
//                embedded Block RAM on FPGA target architectures.
// Read Latency:  1 clock cycle.
// Clock/Reset:   - clk: Synchronous bus clock
//                - No hardware reset on memory cells (uninitialized at synthesis).
// Interfaces:    - we:    Synchronous write enable strobe
//                - re:    Synchronous read enable strobe
//                - wstrb: 4-bit byte-enable write mask
//                - addr:  32-bit byte address from CPU or AXI slave
//                - wdata: 32-bit write data payload
//                - rdata: 32-bit synchronous read data output
// Parameters:    - DEPTH_WORDS: Memory size in 32-bit words (default 1024 = 4KB)
// =============================================================================

`timescale 1ns/1ps

module data_mem #(
    parameter DEPTH_WORDS = 1024, // Storage capacity in 32-bit words
    parameter INIT_HEX    = ""    // Optional initial image (synthesizable $readmemh)
) (
    input  wire        clk,   // Core memory clock
    input  wire        we,    // Synchronous memory write enable strobe
    input  wire        re,    // Synchronous memory read enable strobe
    input  wire [3:0]  wstrb, // Per-byte write enable mask (from AXI WSTRB)
    input  wire [31:0] addr,  // 32-bit byte-addressed memory pointer
    input  wire [31:0] wdata, // 32-bit store data word
    output reg  [31:0] rdata  // 32-bit registered read data word
);

    // -------------------------------------------------------------------------
    // Memory Storage Array: DEPTH_WORDS x 32 bits
    // -------------------------------------------------------------------------
`ifdef NEURALRV_QUARTUS_BRAM
    // Cyclone IV Quartus Verilog-2001 does not infer byte-enabled M9K from
    // partial-slice writes into a single reg [31:0] array; four 8-bit banks
    // infer 4x altsyncram M9Ks with 0 logic registers.
    reg [7:0] mem0 [0:DEPTH_WORDS-1];
    reg [7:0] mem1 [0:DEPTH_WORDS-1];
    reg [7:0] mem2 [0:DEPTH_WORDS-1];
    reg [7:0] mem3 [0:DEPTH_WORDS-1];
    reg [31:0] init_buf [0:DEPTH_WORDS-1];
    integer i, chunk;

    generate
        if (INIT_HEX != "") begin : g_init
            initial begin
                $readmemh(INIT_HEX, init_buf);
                for (chunk = 0; chunk < DEPTH_WORDS; chunk = chunk + 4096) begin
                    for (i = 0; i < 4096; i = i + 1) begin
                        if (chunk + i < DEPTH_WORDS) begin
                            mem0[chunk + i] = init_buf[chunk + i][ 7: 0];
                            mem1[chunk + i] = init_buf[chunk + i][15: 8];
                            mem2[chunk + i] = init_buf[chunk + i][23:16];
                            mem3[chunk + i] = init_buf[chunk + i][31:24];
                        end
                    end
                end
            end
        end
    endgenerate

    wire [$clog2(DEPTH_WORDS)-1:0] windex = addr[$clog2(DEPTH_WORDS)+1:2];

    always @(posedge clk) begin
        if (we && wstrb[0]) mem0[windex] <= wdata[ 7: 0];
        if (we && wstrb[1]) mem1[windex] <= wdata[15: 8];
        if (we && wstrb[2]) mem2[windex] <= wdata[23:16];
        if (we && wstrb[3]) mem3[windex] <= wdata[31:24];
        if (re) rdata <= {mem3[windex], mem2[windex], mem1[windex], mem0[windex]};
    end
`else
    reg [31:0] mem [0:DEPTH_WORDS-1];
    integer i;

    // Initialization: zero in simulation, then optionally load INIT_HEX.
    // Quartus/Vivado honour $readmemh in an initial block for BRAM init, which
    // is needed because .rodata and the .data load image are fetched through
    // the data port (see docs/MEMORY_MAP.md "rodata mirror").
    // (a single initial block per branch avoids initial-block ordering races)
    generate
        if (INIT_HEX != "") begin : g_init
            initial $readmemh(INIT_HEX, mem);
        end else begin : g_zero
            // synthesis translate_off
            initial begin
                for (i = 0; i < DEPTH_WORDS; i = i + 1)
                    mem[i] = 32'd0;
            end
            // synthesis translate_on
        end
    endgenerate

    // Word address calculation (word-aligned from byte address)
    wire [$clog2(DEPTH_WORDS)-1:0] windex = addr[$clog2(DEPTH_WORDS)+1:2];

    // -------------------------------------------------------------------------
    // Synchronous Read and Byte-Masked Write Process
    // -------------------------------------------------------------------------
    always @(posedge clk) begin
        if (we) begin
            if (wstrb[0]) mem[windex][ 7: 0] <= wdata[ 7: 0];
            if (wstrb[1]) mem[windex][15: 8] <= wdata[15: 8];
            if (wstrb[2]) mem[windex][23:16] <= wdata[23:16];
            if (wstrb[3]) mem[windex][31:24] <= wdata[31:24];
        end
        if (re) begin
            rdata <= mem[windex];
        end
    end
`endif

endmodule
