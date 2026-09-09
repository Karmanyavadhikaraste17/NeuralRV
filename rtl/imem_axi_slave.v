// -----------------------------------------------------------------------
// imem_axi_slave.v
//
// AXI4-Lite read-only slave wrapper around the plain imem.v Block-RAM
// module (unchanged from Phase 1). imem.v already has exactly one clock
// cycle of read latency (the standard Block-RAM template), which is
// exactly the AXI4-Lite AR-then-R timing this wrapper exposes: address
// accepted on cycle N -> RVALID/RDATA valid on cycle N+1.
// -----------------------------------------------------------------------
module imem_axi_slave #(
    parameter DEPTH_WORDS = 1024,
    parameter HEXFILE     = "program.hex"
) (
    input  wire        clk,
    input  wire        rst_n,

    input  wire [31:0] S_ARADDR,
    input  wire        S_ARVALID,
    output wire        S_ARREADY,

    output wire [31:0] S_RDATA,
    output wire [1:0]  S_RRESP,
    output reg          S_RVALID,
    input  wire         S_RREADY
);
    // Only accept a new address if we don't have an unconsumed response
    // sitting in S_RDATA already (or if it's being consumed this very
    // cycle) - protects against ever silently overwriting an
    // outstanding read result.
    assign S_ARREADY = !S_RVALID || S_RREADY;
    assign S_RRESP   = 2'b00;   // OKAY

    wire [31:0] mem_rdata;
    wire        mem_en = S_ARVALID && S_ARREADY;

    imem #(
        .DEPTH_WORDS(DEPTH_WORDS), .HEXFILE(HEXFILE)
    ) u_mem (
        .clk(clk), .en(mem_en), .addr(S_ARADDR), .rdata(mem_rdata)
    );

    // imem.v's internal register is gated by 'en' (only updates on a
    // genuinely accepted request) so it correctly HOLDS the right data
    // even if S_ARADDR (a live, pipelined-ahead address wire) moves on
    // to a new value before this response has actually been consumed.
    // That means a plain combinational passthrough here is correct and
    // sufficient - no extra register/latency needed in this wrapper.
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            S_RVALID <= 1'b0;
        end else if (S_ARVALID && S_ARREADY) begin
            // a new request was just accepted -> a fresh response will be
            // ready next cycle (checked BEFORE the "clear" case below, so
            // back-to-back pipelined requests - old response consumed the
            // very same cycle a new one is accepted - correctly keep
            // RVALID asserted instead of glitching low for a cycle).
            S_RVALID <= 1'b1;
        end else if (S_RVALID && S_RREADY) begin
            S_RVALID <= 1'b0;
        end
    end
    assign S_RDATA = mem_rdata;
endmodule
