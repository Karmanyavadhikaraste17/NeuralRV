// -----------------------------------------------------------------------
// axi4lite_data_master.v
//
// Genuine handshake-driven AXI4-Lite read/write master (same protocol
// logic as the data port of axi4lite_master_bridge.v from Phase 2,
// extracted into its own module so the pipelined CPU's MEM stage can
// drive it directly). One outstanding transaction at a time - which is
// exactly right here, since only one instruction occupies MEM stage at
// any moment in this single-issue pipeline.
// -----------------------------------------------------------------------
module axi4lite_data_master (
    input  wire        clk,
    input  wire        rst_n,

    input  wire [31:0] mem_addr,
    input  wire [31:0] mem_wdata,
    input  wire        mem_we,
    input  wire        mem_re,
    output reg  [31:0] mem_rdata,
    output reg          mem_done,

    output reg  [31:0] M_AWADDR,
    output wire [7:0]  M_AWLEN,     // burst length - 1; this master always issues single-beat (0)
    output wire [2:0]  M_AWSIZE,    // 3'b010 = 4 bytes/beat (this SoC's only word size)
    output wire [1:0]  M_AWBURST,   // 2'b01 = INCR
    output reg          M_AWVALID,
    input  wire         M_AWREADY,

    output reg  [31:0] M_WDATA,
    output wire [3:0]  M_WSTRB,
    output wire         M_WLAST,     // always 1: every beat this master sends is the last (single-beat)
    output reg          M_WVALID,
    input  wire         M_WREADY,

    input  wire [1:0]  M_BRESP,
    input  wire         M_BVALID,
    output reg          M_BREADY,

    output reg  [31:0] M_ARADDR,
    output wire [7:0]  M_ARLEN,     // burst length - 1; always single-beat (0) from this master
    output wire [2:0]  M_ARSIZE,
    output wire [1:0]  M_ARBURST,
    output reg          M_ARVALID,
    input  wire         M_ARREADY,

    input  wire [31:0] M_RDATA,
    input  wire [1:0]  M_RRESP,
    input  wire         M_RLAST,     // unused here - a single-beat burst is trivially its own last beat
    input  wire         M_RVALID,
    output reg          M_RREADY
);
    assign M_WSTRB  = 4'hF;
    // This master issues only ever single-beat, word-aligned INCR
    // transactions - the burst fields are tied to their "1 beat" case so
    // the slave's general burst engine handles it correctly without any
    // special-casing, and this master is drop-in-ready the day it needs
    // to become burst-capable itself.
    assign M_AWLEN   = 8'd0;
    assign M_AWSIZE  = 3'b010;
    assign M_AWBURST = 2'b01;
    assign M_WLAST   = 1'b1;
    assign M_ARLEN   = 8'd0;
    assign M_ARSIZE  = 3'b010;
    assign M_ARBURST = 2'b01;

    localparam D_IDLE = 3'd0,
               D_AW_W  = 3'd1,
               D_B     = 3'd2,
               D_AR    = 3'd3,
               D_R     = 3'd4;

    reg [2:0] d_state;
    reg       aw_done, w_done;

    always @(*) begin
        M_AWADDR  = mem_addr;
        M_WDATA   = mem_wdata;
        M_ARADDR  = mem_addr;

        M_AWVALID = (d_state == D_AW_W) && !aw_done;
        M_WVALID  = (d_state == D_AW_W) && !w_done;
        M_BREADY  = (d_state == D_B);
        M_ARVALID = (d_state == D_AR);
        M_RREADY  = (d_state == D_R);
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            d_state   <= D_IDLE;
            aw_done   <= 1'b0;
            w_done    <= 1'b0;
            mem_done  <= 1'b0;
            mem_rdata <= 32'd0;
        end else begin
            mem_done <= 1'b0;
            case (d_state)
                D_IDLE: begin
                    aw_done <= 1'b0;
                    w_done  <= 1'b0;
                    if (mem_we)      d_state <= D_AW_W;
                    else if (mem_re) d_state <= D_AR;
                end

                D_AW_W: begin
                    if (M_AWVALID && M_AWREADY) aw_done <= 1'b1;
                    if (M_WVALID  && M_WREADY)  w_done  <= 1'b1;
                    if ((aw_done || (M_AWVALID && M_AWREADY)) &&
                        (w_done  || (M_WVALID  && M_WREADY)))
                        d_state <= D_B;
                end

                D_B: begin
                    if (M_BVALID) begin
                        mem_done <= 1'b1;
                        d_state  <= D_IDLE;
                    end
                end

                D_AR: begin
                    if (M_ARVALID && M_ARREADY)
                        d_state <= D_R;
                end

                D_R: begin
                    if (M_RVALID) begin
                        mem_rdata <= M_RDATA;
                        mem_done  <= 1'b1;
                        d_state   <= D_IDLE;
                    end
                end

                default: d_state <= D_IDLE;
            endcase
        end
    end
endmodule
