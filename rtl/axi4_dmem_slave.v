// -----------------------------------------------------------------------
// axi4_dmem_slave.v — Full AXI4 burst-capable read/write slave for data RAM
//
// Wraps data_mem.v (BRAM with byte-enable and 1-cycle read latency).
// Supports INCR bursts. WSTRB passed through for SB/SH/SW. ID echoed.
// -----------------------------------------------------------------------
module axi4_dmem_slave #(
    parameter DEPTH_WORDS = 1024,
    parameter ID_WIDTH    = 4
) (
    input  wire clk,
    input  wire rst_n,
    // AW
    input  wire [ID_WIDTH-1:0] S_AWID,   input wire [31:0] S_AWADDR,
    input  wire [7:0] S_AWLEN, input wire [2:0] S_AWSIZE, input wire [1:0] S_AWBURST,
    input  wire S_AWLOCK, input wire [3:0] S_AWCACHE, input wire [2:0] S_AWPROT, input wire [3:0] S_AWQOS,
    input  wire S_AWVALID, output wire S_AWREADY,
    // W
    input  wire [31:0] S_WDATA, input wire [3:0] S_WSTRB, input wire S_WLAST,
    input  wire S_WVALID, output wire S_WREADY,
    // B
    output reg  [ID_WIDTH-1:0] S_BID, output wire [1:0] S_BRESP,
    output reg  S_BVALID, input wire S_BREADY,
    // AR
    input  wire [ID_WIDTH-1:0] S_ARID, input wire [31:0] S_ARADDR,
    input  wire [7:0] S_ARLEN, input wire [2:0] S_ARSIZE, input wire [1:0] S_ARBURST,
    input  wire S_ARLOCK, input wire [3:0] S_ARCACHE, input wire [2:0] S_ARPROT, input wire [3:0] S_ARQOS,
    input  wire S_ARVALID, output wire S_ARREADY,
    // R
    output reg  [ID_WIDTH-1:0] S_RID, output wire [31:0] S_RDATA,
    output wire [1:0] S_RRESP, output reg S_RLAST, output reg S_RVALID, input wire S_RREADY
);
    assign S_BRESP = 2'b00;
    assign S_RRESP = 2'b00;

    // ---- Write burst engine ----
    localparam W_IDLE = 2'd0, W_DATA = 2'd1, W_RESP = 2'd2;
    reg  [1:0]  w_state;
    reg  [31:0] w_addr;

    assign S_AWREADY = (w_state == W_IDLE) && (!S_BVALID || S_BREADY);
    assign S_WREADY  = (w_state == W_DATA);
    wire   w_beat    = S_WVALID && S_WREADY;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            w_state  <= W_IDLE;
            w_addr   <= 32'd0;
            S_BID    <= {ID_WIDTH{1'b0}};
            S_BVALID <= 1'b0;
        end else begin
            if (S_BVALID && S_BREADY) S_BVALID <= 1'b0;
            case (w_state)
                W_IDLE: begin
                    if (S_AWVALID && S_AWREADY) begin
                        w_addr  <= S_AWADDR;
                        S_BID   <= S_AWID;
                        w_state <= W_DATA;
                    end
                end
                W_DATA: begin
                    if (w_beat) begin
                        w_addr <= w_addr + 32'd4;
                        if (S_WLAST) begin
                            S_BVALID <= 1'b1;
                            w_state  <= W_IDLE;
                        end
                    end
                end
                default: w_state <= W_IDLE;
            endcase
        end
    end

    // ---- Read burst engine ----
    localparam R_IDLE = 2'd0, R_ISSUE = 2'd1, R_DATA = 2'd2;
    reg  [1:0]  r_state;
    reg  [31:0] r_addr;
    reg  [7:0]  r_beats_left;

    assign S_ARREADY = (r_state == R_IDLE);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            r_state      <= R_IDLE;
            r_addr       <= 32'd0;
            r_beats_left <= 8'd0;
            S_RID        <= {ID_WIDTH{1'b0}};
            S_RVALID     <= 1'b0;
            S_RLAST      <= 1'b0;
        end else begin
            case (r_state)
                R_IDLE: begin
                    if (S_ARVALID && S_ARREADY) begin
                        S_RID        <= S_ARID;
                        r_addr       <= S_ARADDR;
                        r_beats_left <= S_ARLEN;
                        r_state      <= R_ISSUE;
                    end
                end
                R_ISSUE: begin
                    S_RVALID <= 1'b1;
                    S_RLAST  <= (r_beats_left == 8'd0);
                    r_state  <= R_DATA;
                end
                R_DATA: begin
                    if (S_RVALID && S_RREADY) begin
                        if (S_RLAST) begin
                            S_RVALID <= 1'b0;
                            S_RLAST  <= 1'b0;
                            r_state  <= R_IDLE;
                        end else begin
                            r_beats_left <= r_beats_left - 8'd1;
                            r_addr       <= r_addr + 32'd4;
                            S_RVALID     <= 1'b0;
                            r_state      <= R_ISSUE;
                        end
                    end
                end
                default: r_state <= R_IDLE;
            endcase
        end
    end

    // ---- Shared single-port BRAM ----
    wire        mem_we   = w_beat;
    wire        mem_re   = (r_state == R_IDLE && S_ARVALID) || (r_state == R_ISSUE);
    // On the acceptance cycle of a new read, r_addr still contains the
    // previous transaction.  Feed the just-accepted AR address to the BRAM
    // so the first returned beat belongs to this request (subsequent burst
    // beats use the registered r_addr as usual).
    wire [31:0] mem_addr = (w_state == W_DATA) ? w_addr :
                           ((r_state == R_IDLE) ? S_ARADDR : r_addr);
    wire [31:0] mem_rdata;

    data_mem #(.DEPTH_WORDS(DEPTH_WORDS)) u_mem (
        .clk(clk), .we(mem_we), .re(mem_re),
        .wstrb(S_WSTRB), .addr(mem_addr),
        .wdata(S_WDATA), .rdata(mem_rdata)
    );
    assign S_RDATA = mem_rdata;

endmodule
