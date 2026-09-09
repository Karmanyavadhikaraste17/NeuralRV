// -----------------------------------------------------------------------
// imem.v - instruction ROM (SYNCHRONOUS read -> infers FPGA Block RAM)
// Loaded from a $readmemh hex file (one 32-bit word per line, hex, no
// leading 0x). The registered-output template below is the standard
// pattern every FPGA toolchain (Quartus, Vivado, Yosys) recognizes and
// maps onto dedicated Block RAM hardware instead of flip-flops/LUTs.
//
// NOTE: this gives a ONE clock cycle of read latency (address in on
// cycle N -> data out registered, visible on cycle N+1). cpu_core.v's
// fetch stage is built to account for this latency.
// -----------------------------------------------------------------------
module imem #(
    parameter DEPTH_WORDS = 1024,
    parameter HEXFILE     = "program.hex"
) (
    input  wire        clk,
    input  wire        en,
    input  wire [31:0] addr,
    output reg  [31:0] rdata
);
    reg [31:0] mem [0:DEPTH_WORDS-1];

    initial begin
        $readmemh(HEXFILE, mem);
    end

    // Gated by 'en' so the registered output only updates on a genuine
    // accepted request - it must NOT keep silently re-sampling whatever
    // 'addr' happens to be every cycle, since a pipelined master may
    // advance addr ahead while an earlier response is still pending
    // (waiting on the consumer's READY). Without this gate, that
    // still-pending response would get silently overwritten/corrupted
    // by the newer address before ever being collected.
    always @(posedge clk) begin
        if (en)
            rdata <= mem[addr[$clog2(DEPTH_WORDS)+1:2]];
    end
endmodule
