// -----------------------------------------------------------------------
// data_mem.v — word-addressable data RAM with byte-enable (BRAM)
//
// Standard single-port BRAM with per-byte write strobes for SB/SH/SW
// support. Xilinx/Intel tools infer byte-write-enable BRAMs natively.
// Read-during-write: "old data" (safe — CPU never reads+writes same addr).
// -----------------------------------------------------------------------
module data_mem #(
    parameter DEPTH_WORDS = 1024
) (
    input  wire        clk,
    input  wire        we,
    input  wire        re,
    input  wire [3:0]  wstrb,    // per-byte write enable (from AXI WSTRB)
    input  wire [31:0] addr,
    input  wire [31:0] wdata,
    output reg  [31:0] rdata
);
    reg [31:0] mem [0:DEPTH_WORDS-1];
    integer i;
    initial for (i = 0; i < DEPTH_WORDS; i = i + 1) mem[i] = 32'd0;

    wire [$clog2(DEPTH_WORDS)-1:0] windex = addr[$clog2(DEPTH_WORDS)+1:2];

    always @(posedge clk) begin
        if (we) begin
            if (wstrb[0]) mem[windex][ 7: 0] <= wdata[ 7: 0];
            if (wstrb[1]) mem[windex][15: 8] <= wdata[15: 8];
            if (wstrb[2]) mem[windex][23:16] <= wdata[23:16];
            if (wstrb[3]) mem[windex][31:24] <= wdata[31:24];
        end
        if (re) rdata <= mem[windex];
    end
endmodule
