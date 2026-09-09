// -----------------------------------------------------------------------
// axi4_imem_slave.v — Full AXI4 read-only burst slave for instruction ROM
//
// Wraps imem.v (BRAM with 1-cycle read latency). Supports burst reads
// for future I-cache line fills. Write channels permanently reject.
// -----------------------------------------------------------------------
module axi4_imem_slave #(
    parameter DEPTH_WORDS = 1024,
    parameter HEXFILE     = "program.hex",
    parameter ID_WIDTH    = 4
) (
    input  wire clk,
    input  wire rst_n,
    // AW (rejected)
    input  wire [ID_WIDTH-1:0] S_AWID,   input wire [31:0] S_AWADDR,
    input  wire [7:0] S_AWLEN, input wire [2:0] S_AWSIZE, input wire [1:0] S_AWBURST,
    input  wire S_AWLOCK, input wire [3:0] S_AWCACHE, input wire [2:0] S_AWPROT, input wire [3:0] S_AWQOS,
    input  wire S_AWVALID, output wire S_AWREADY,
    // W (rejected)
    input  wire [31:0] S_WDATA, input wire [3:0] S_WSTRB, input wire S_WLAST,
    input  wire S_WVALID, output wire S_WREADY,
    // B (never issued)
    output wire [ID_WIDTH-1:0] S_BID, output wire [1:0] S_BRESP,
    output wire S_BVALID, input wire S_BREADY,
    // AR
    input  wire [ID_WIDTH-1:0] S_ARID, input wire [31:0] S_ARADDR,
    input  wire [7:0] S_ARLEN, input wire [2:0] S_ARSIZE, input wire [1:0] S_ARBURST,
    input  wire S_ARLOCK, input wire [3:0] S_ARCACHE, input wire [2:0] S_ARPROT, input wire [3:0] S_ARQOS,
    input  wire S_ARVALID, output wire S_ARREADY,
    // R
    output reg  [ID_WIDTH-1:0] S_RID, output wire [31:0] S_RDATA,
    output wire [1:0] S_RRESP, output reg S_RLAST, output reg S_RVALID, input wire S_RREADY
);
    // Read-only: permanently reject writes
    assign S_AWREADY = 1'b0;
    assign S_WREADY  = 1'b0;
    assign S_BVALID  = 1'b0;
    assign S_BID     = {ID_WIDTH{1'b0}};
    assign S_BRESP   = 2'b00;
    assign S_RRESP   = 2'b00;

    // Read burst state machine
    localparam R_IDLE = 2'd0, R_ISSUE = 2'd1, R_DATA = 2'd2;
    reg  [1:0]  r_state;
    reg  [31:0] r_addr;
    reg  [7:0]  r_beats_left;

    assign S_ARREADY = (r_state == R_IDLE);

    // BRAM: present address and assert en when issuing a read
    wire        mem_en   = (r_state == R_IDLE && S_ARVALID) ||
                           (r_state == R_ISSUE);
    wire [31:0] mem_addr = (r_state == R_IDLE) ? S_ARADDR : r_addr;
    wire [31:0] mem_rdata;

    imem #(.DEPTH_WORDS(DEPTH_WORDS), .HEXFILE(HEXFILE)) u_mem (
        .clk(clk), .en(mem_en), .addr(mem_addr), .rdata(mem_rdata)
    );
    assign S_RDATA = mem_rdata;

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
                    if (S_ARVALID) begin
                        S_RID        <= S_ARID;
                        r_addr       <= S_ARADDR;
                        r_beats_left <= S_ARLEN;
                        r_state      <= R_ISSUE;
                    end
                end
                R_ISSUE: begin
                    // BRAM captured addr last cycle, data valid now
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
endmodule
