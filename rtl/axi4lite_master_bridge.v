// -----------------------------------------------------------------------
// axi4lite_master_bridge.v
//
// A GENUINE AXI4 master (two independent ports: instruction read-only
// AXI4-Lite, data read/write true AXI4). Unlike a "wired-through"
// shortcut, this module actually runs a proper handshake state machine
// on every channel - it waits for AWREADY/WREADY/ARREADY before
// considering an address/data phase accepted, and waits for BVALID/
// RVALID before considering a transaction complete. It will work
// correctly against ANY compliant AXI4 slave, including one that stalls
// (deasserts READY) or delays its response by many cycles - not just
// the always-ready Block-RAM slaves in this particular SoC.
//
// Data port upgraded from AXI4-Lite to true AXI4 (matching the
// pipelined SoC's axi4lite_data_master.v) so this Phase-2 non-pipelined
// SoC drives the same burst-capable data_mem_axi_slave /
// axi4lite_interconnect. cpu_core only ever has ONE outstanding request
// at a time here too, so - exactly like the pipelined master - every
// transaction it issues is a single beat (AWLEN/ARLEN tied to 0); the ID
// field is included so the bus stays compatible with a future
// burst-issuing master (DMA/accelerator) without touching the slave or
// interconnect again.
// -----------------------------------------------------------------------
module axi4lite_master_bridge #(
    parameter ID_WIDTH = 4
) (
    input  wire        clk,
    input  wire        rst_n,

    // ---- plain request/response interface to cpu_core ----
    input  wire [31:0] imem_addr,
    output reg  [31:0] imem_rdata,
    output reg          imem_valid,

    input  wire [31:0] dmem_addr,
    input  wire [31:0] dmem_wdata,
    input  wire        dmem_we,
    input  wire        dmem_re,
    output reg  [31:0] dmem_rdata,
    output reg          dmem_done,

    // ================= AXI4-Lite INSTRUCTION master (read-only) =================
    output reg  [31:0] M_I_ARADDR,
    output reg          M_I_ARVALID,
    input  wire         M_I_ARREADY,
    input  wire [31:0] M_I_RDATA,
    input  wire [1:0]  M_I_RRESP,
    input  wire         M_I_RVALID,
    output reg          M_I_RREADY,

    // ================= true AXI4 DATA master (read + write) =================
    output reg  [31:0]         M_D_AWADDR,
    output wire [ID_WIDTH-1:0] M_D_AWID,
    output wire [7:0]          M_D_AWLEN,
    output wire [2:0]          M_D_AWSIZE,
    output wire [1:0]          M_D_AWBURST,
    output reg                 M_D_AWVALID,
    input  wire                M_D_AWREADY,

    output reg  [31:0] M_D_WDATA,
    output wire [3:0]  M_D_WSTRB,
    output wire         M_D_WLAST,
    output reg          M_D_WVALID,
    input  wire         M_D_WREADY,

    input  wire [ID_WIDTH-1:0] M_D_BID,
    input  wire [1:0]          M_D_BRESP,
    input  wire                M_D_BVALID,
    output reg                 M_D_BREADY,

    output reg  [31:0]         M_D_ARADDR,
    output wire [ID_WIDTH-1:0] M_D_ARID,
    output wire [7:0]          M_D_ARLEN,
    output wire [2:0]          M_D_ARSIZE,
    output wire [1:0]          M_D_ARBURST,
    output reg                 M_D_ARVALID,
    input  wire                M_D_ARREADY,

    input  wire [31:0]         M_D_RDATA,
    input  wire [ID_WIDTH-1:0] M_D_RID,
    input  wire [1:0]          M_D_RRESP,
    input  wire                M_D_RLAST,
    input  wire                M_D_RVALID,
    output reg                 M_D_RREADY
);
    assign M_D_WSTRB = 4'hF;   // this SoC only ever does full-word accesses

    // Single-outstanding, single-beat master: every burst it issues is
    // exactly 1 beat of 4 bytes, INCR (the only burst type that matters
    // when there's only ever one beat).
    assign M_D_AWID    = {ID_WIDTH{1'b0}};
    assign M_D_AWLEN   = 8'd0;
    assign M_D_AWSIZE  = 3'b010;
    assign M_D_AWBURST = 2'b01;
    assign M_D_ARID    = {ID_WIDTH{1'b0}};
    assign M_D_ARLEN   = 8'd0;
    assign M_D_ARSIZE  = 3'b010;
    assign M_D_ARBURST = 2'b01;
    assign M_D_WLAST   = M_D_WVALID;   // the only beat is always the last beat

    // =====================================================================
    // Instruction port FSM: fetch a NEW address only when imem_addr has
    // actually changed since the last completed fetch (avoids spamming
    // redundant AXI transactions while cpu_core is busy in S_EXEC/
    // S_MEM_WAIT executing the instruction we already fetched).
    // =====================================================================
    localparam I_AR = 1'b0, I_R = 1'b1;
    reg        i_state;
    reg [31:0] last_fetch_addr;
    reg        last_fetch_valid;   // 0 until the very first fetch completes

    wire i_need_fetch = (!last_fetch_valid) || (imem_addr != last_fetch_addr);

    always @(*) begin
        M_I_ARADDR  = imem_addr;
        M_I_ARVALID = (i_state == I_AR) && i_need_fetch;
        M_I_RREADY  = (i_state == I_R);
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            i_state           <= I_AR;
            last_fetch_valid  <= 1'b0;
            last_fetch_addr   <= 32'd0;
            imem_valid        <= 1'b0;
            imem_rdata        <= 32'd0;
        end else begin
            imem_valid <= 1'b0;  // default: 1-cycle pulse only
            case (i_state)
                I_AR: begin
                    if (M_I_ARVALID && M_I_ARREADY) begin
                        last_fetch_addr <= imem_addr;
                        i_state         <= I_R;
                    end
                end
                I_R: begin
                    if (M_I_RVALID) begin
                        imem_rdata       <= M_I_RDATA;
                        imem_valid       <= 1'b1;
                        last_fetch_valid <= 1'b1;
                        i_state          <= I_AR;
                    end
                end
            endcase
        end
    end

    // =====================================================================
    // Data port FSM: handles both write (AW+W independently tracked, then
    // B) and read (AR, then R) transactions, triggered by a one-cycle
    // dmem_we/dmem_re pulse from cpu_core. dmem_addr/dmem_wdata are read
    // continuously from cpu_core - they stay stable for as long as this
    // FSM needs them (cpu_core doesn't move on until dmem_done pulses).
    // =====================================================================
    localparam D_IDLE = 3'd0,
               D_AW_W  = 3'd1,   // write address + write data phase (independent ready tracking)
               D_B     = 3'd2,   // write response phase
               D_AR    = 3'd3,   // read address phase
               D_R     = 3'd4;   // read data phase

    reg [2:0] d_state;
    reg       aw_done, w_done;

    always @(*) begin
        M_D_AWADDR  = dmem_addr;
        M_D_WDATA   = dmem_wdata;
        M_D_ARADDR  = dmem_addr;

        M_D_AWVALID = (d_state == D_AW_W) && !aw_done;
        M_D_WVALID  = (d_state == D_AW_W) && !w_done;
        M_D_BREADY  = (d_state == D_B);
        M_D_ARVALID = (d_state == D_AR);
        M_D_RREADY  = (d_state == D_R);
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            d_state    <= D_IDLE;
            aw_done    <= 1'b0;
            w_done     <= 1'b0;
            dmem_done  <= 1'b0;
            dmem_rdata <= 32'd0;
        end else begin
            dmem_done <= 1'b0;  // default: 1-cycle pulse only
            case (d_state)
                D_IDLE: begin
                    aw_done <= 1'b0;
                    w_done  <= 1'b0;
                    if (dmem_we)      d_state <= D_AW_W;
                    else if (dmem_re) d_state <= D_AR;
                end

                D_AW_W: begin
                    if (M_D_AWVALID && M_D_AWREADY) aw_done <= 1'b1;
                    if (M_D_WVALID  && M_D_WREADY)  w_done  <= 1'b1;
                    if ((aw_done || (M_D_AWVALID && M_D_AWREADY)) &&
                        (w_done  || (M_D_WVALID  && M_D_WREADY)))
                        d_state <= D_B;
                end

                D_B: begin
                    if (M_D_BVALID) begin
                        dmem_done <= 1'b1;
                        d_state   <= D_IDLE;
                    end
                end

                D_AR: begin
                    if (M_D_ARVALID && M_D_ARREADY)
                        d_state <= D_R;
                end

                D_R: begin
                    if (M_D_RVALID) begin
                        dmem_rdata <= M_D_RDATA;
                        dmem_done  <= 1'b1;
                        d_state    <= D_IDLE;
                    end
                end

                default: d_state <= D_IDLE;
            endcase
        end
    end

endmodule
