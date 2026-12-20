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
    output reg  [31:0] rdata  // 32-bit read data word (registered: 1-cycle latency)
);

`ifdef NEURALRV_QUARTUS_BRAM
    // -------------------------------------------------------------------------
    // FPGA path (Quartus, `define NEURALRV_QUARTUS_BRAM in the .qsf; Dec 2026).
    // Quartus Prime 24.1 / Cyclone IV did NOT infer M9K block RAM from the single
    // 32-bit array with byte-slice writes below: the first DE2-115 compile turned
    // DMEM into ~262k flip-flops (286,003 FFs / 527,079 LEs, no fit). Four
    // independent 8-bit lanes, each a plain "write-enable + synchronous read" RAM,
    // infer cleanly (one M9K group per lane). Initial contents: one file per lane,
    // <INIT_HEX>.lane0 .. .lane3 (two hex digits per line, lane0 = bits 7:0),
    // written by scripts/elf2hex.py --lanes and sdk/tools/flash_jtag.py.
    // Behaviour (1-cycle read latency, byte enables, read-before-write) is the
    // same as the simulation path.
    // -------------------------------------------------------------------------
    localparam AW = $clog2(DEPTH_WORDS);
    (* ramstyle = "M9K" *) reg [7:0] mem_lane0 [0:DEPTH_WORDS-1];
    (* ramstyle = "M9K" *) reg [7:0] mem_lane1 [0:DEPTH_WORDS-1];
    (* ramstyle = "M9K" *) reg [7:0] mem_lane2 [0:DEPTH_WORDS-1];
    (* ramstyle = "M9K" *) reg [7:0] mem_lane3 [0:DEPTH_WORDS-1];
    generate
        if (INIT_HEX != "") begin : g_init_lanes
            initial begin
                $readmemh({INIT_HEX, ".lane0"}, mem_lane0);
                $readmemh({INIT_HEX, ".lane1"}, mem_lane1);
                $readmemh({INIT_HEX, ".lane2"}, mem_lane2);
                $readmemh({INIT_HEX, ".lane3"}, mem_lane3);
            end
        end
    endgenerate
    wire [AW-1:0] windex = addr[AW+1:2];
    reg  [7:0] q0, q1, q2, q3;
    always @(posedge clk) begin
        if (we && wstrb[0]) mem_lane0[windex] <= wdata[ 7: 0];
        if (re) q0 <= mem_lane0[windex];
    end
    always @(posedge clk) begin
        if (we && wstrb[1]) mem_lane1[windex] <= wdata[15: 8];
        if (re) q1 <= mem_lane1[windex];
    end
    always @(posedge clk) begin
        if (we && wstrb[2]) mem_lane2[windex] <= wdata[23:16];
        if (re) q2 <= mem_lane2[windex];
    end
    always @(posedge clk) begin
        if (we && wstrb[3]) mem_lane3[windex] <= wdata[31:24];
        if (re) q3 <= mem_lane3[windex];
    end
    always @(*) rdata = {q3, q2, q1, q0};
`else
    // -------------------------------------------------------------------------
    // Memory Storage Array: DEPTH_WORDS x 32 bits
    // -------------------------------------------------------------------------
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
