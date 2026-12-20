// -----------------------------------------------------------------------
// data_mem_axi_slave.v - TRUE AXI4 burst-capable read/write slave around
// the plain data_mem.v Block-RAM module.
//
// Unlike the earlier AXI4-Lite version (single beat per transaction),
// this slave accepts a full AWLEN/ARLEN burst descriptor on the address
// channel and then streams the whole burst: address auto-increments by
// 4 bytes/beat (this SoC only ever uses word-aligned INCR bursts -
// AWSIZE/ARSIZE = 3'b010, AWBURST/ARBURST = 2'b01), WLAST/RLAST mark the
// final beat of each burst. A single-beat transaction is simply the
// AWLEN=0/ARLEN=0 special case of the same machinery - nothing special
// is needed for the CPU's existing single-word loads/stores.
//
//   Write burst : AW accepted once -> WLEN+1 W beats stream in back to
//                 back (1 beat/cycle - the BRAM write has no extra
//                 latency) -> B once WLAST is seen.
//   Read burst  : AR accepted once -> ARLEN+1 beats stream out. The
//                 underlying BRAM has ONE cycle of read latency and a
//                 single address port, so each beat here is issue ->
//                 wait one cycle -> present -> (once consumed) issue
//                 the next. A future optimization could overlap
//                 "issue next" with "present current" for full
//                 1 beat/cycle throughput once an accelerator actually
//                 needs it; this version is deliberately kept simple
//                 and easy to verify.
// -----------------------------------------------------------------------
module data_mem_axi_slave #(
    parameter DEPTH_WORDS = 1024
) (
    input  wire        clk,
    input  wire        rst_n,

    // write address channel
    input  wire [31:0] S_AWADDR,
    input  wire [7:0]  S_AWLEN,     // burst length - 1 (0 = single beat)
    input  wire [2:0]  S_AWSIZE,    // accepted but unused - this SoC only issues 3'b010 (4 bytes)
    input  wire [1:0]  S_AWBURST,   // accepted but unused - this SoC only issues 2'b01 (INCR)
    input  wire        S_AWVALID,
    output wire         S_AWREADY,

    // write data channel
    input  wire [31:0] S_WDATA,
    input  wire [3:0]  S_WSTRB,
    input  wire        S_WLAST,
    input  wire        S_WVALID,
    output wire         S_WREADY,

    // write response channel
    output wire [1:0]  S_BRESP,
    output reg          S_BVALID,
    input  wire         S_BREADY,

    // read address channel
    input  wire [31:0] S_ARADDR,
    input  wire [7:0]  S_ARLEN,
    input  wire [2:0]  S_ARSIZE,    // accepted but unused, see S_AWSIZE
    input  wire [1:0]  S_ARBURST,   // accepted but unused, see S_AWBURST
    input  wire        S_ARVALID,
    output wire         S_ARREADY,

    // read data channel
    output wire [31:0] S_RDATA,
    output wire [1:0]  S_RRESP,
    output reg          S_RLAST,
    output reg          S_RVALID,
    input  wire         S_RREADY
);
    assign S_BRESP = 2'b00;   // OKAY
    assign S_RRESP = 2'b00;   // OKAY

    // =====================================================================
    // WRITE burst engine
    // =====================================================================
    localparam W_IDLE = 1'b0, W_DATA = 1'b1;
    reg        w_state;
    reg [31:0] w_addr;

    assign S_AWREADY = (w_state == W_IDLE) && (!S_BVALID || S_BREADY);
    assign S_WREADY  = (w_state == W_DATA);

    wire w_beat_fire = S_WVALID && S_WREADY;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            w_state  <= W_IDLE;
            w_addr   <= 32'd0;
            S_BVALID <= 1'b0;
        end else begin
            case (w_state)
                W_IDLE: begin
                    if (S_BVALID && S_BREADY) S_BVALID <= 1'b0;
                    if (S_AWVALID && S_AWREADY) begin
                        w_addr  <= S_AWADDR;
                        w_state <= W_DATA;
                    end
                end
                W_DATA: begin
                    if (w_beat_fire) begin
                        w_addr <= w_addr + 32'd4;
                        // WLAST is authoritative for burst termination (as
                        // the AXI4 spec requires) - the master, not this
                        // slave, is the source of truth for beat count.
                        if (S_WLAST) begin
                            S_BVALID <= 1'b1;
                            w_state  <= W_IDLE;
                        end
                    end
                end
            endcase
        end
    end

    // =====================================================================
    // READ burst engine
    // =====================================================================
    localparam R_IDLE = 2'd0, R_ISSUE = 2'd1, R_DATA = 2'd2;
    reg [1:0]  r_state;
    reg [31:0] r_addr;
    reg [7:0]  r_beats_left;   // beats remaining AFTER the one in flight

    assign S_ARREADY = (r_state == R_IDLE);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            r_state      <= R_IDLE;
            r_addr       <= 32'd0;
            r_beats_left <= 8'd0;
            S_RVALID     <= 1'b0;
            S_RLAST      <= 1'b0;
        end else begin
            case (r_state)
                R_IDLE: begin
                    if (S_ARVALID && S_ARREADY) begin
                        r_addr       <= S_ARADDR;
                        r_beats_left <= S_ARLEN;
                        r_state      <= R_ISSUE;
                    end
                end

                R_ISSUE: begin
                    // mem_re fires combinationally this cycle (r_state ==
                    // R_ISSUE, see below); data_mem captures its rdata
                    // register on THIS same clock edge, so it's valid
                    // starting next cycle - exactly when RVALID below
                    // becomes visible to the master.
                    S_RVALID <= 1'b1;
                    S_RLAST  <= (r_beats_left == 8'd0);
                    r_state  <= R_DATA;
                end

                R_DATA: begin
                    if (S_RVALID && S_RREADY) begin
                        if (r_beats_left == 8'd0) begin
                            S_RVALID <= 1'b0;
                            S_RLAST  <= 1'b0;
                            r_state  <= R_IDLE;
                        end else begin
                            r_beats_left <= r_beats_left - 8'd1;
                            r_addr       <= r_addr + 32'd4;
                            S_RVALID     <= 1'b0;   // this beat consumed; next isn't ready until R_ISSUE completes
                            r_state      <= R_ISSUE;
                        end
                    end
                    // if RREADY is low, hold: RVALID/RDATA/RLAST all stay
                    // exactly as they are (mem_re is deasserted in R_DATA,
                    // so data_mem's rdata register naturally holds too).
                end
            endcase
        end
    end

    // =====================================================================
    // Shared single-port BRAM interface. Write and read bursts never
    // overlap in this SoC (the single master issues one complete
    // transaction at a time), so a simple priority mux is safe here -
    // exactly as in the original single-beat version.
    // =====================================================================
    wire [31:0] mem_rdata;
    wire        mem_we   = w_beat_fire;
    wire        mem_re   = (r_state == R_ISSUE);
    wire [31:0] mem_addr = (w_state == W_DATA) ? w_addr : r_addr;

    data_mem #(.DEPTH_WORDS(DEPTH_WORDS)) u_mem (
        .clk(clk),
        .we(mem_we),
        .re(mem_re),
        .wstrb(S_WSTRB),
        .addr(mem_addr),
        .wdata(S_WDATA),
        .rdata(mem_rdata)
    );
    assign S_RDATA = mem_rdata;
endmodule
