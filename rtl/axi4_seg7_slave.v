// -----------------------------------------------------------------------
// axi4_seg7_slave.v — AXI4 slave wrapper for 7-segment display controller
//
// Memory-mapped at 0x8000_4xxx in the SoC memory map.
// Uses decoupled AW/W acceptance like all other AXI slaves.
// -----------------------------------------------------------------------
module axi4_seg7_slave #(
    parameter ID_WIDTH = 4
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
    output reg  [ID_WIDTH-1:0] S_RID, output reg [31:0] S_RDATA,
    output wire [1:0] S_RRESP, output wire S_RLAST,
    output reg  S_RVALID, input wire S_RREADY,
    // 7-segment outputs
    output wire [6:0] hex0, hex1, hex2, hex3,
    output wire [6:0] hex4, hex5, hex6, hex7
);
    assign S_BRESP = 2'b00;
    assign S_RRESP = 2'b00;
    assign S_RLAST = 1'b1;

    // ---- Decoupled write tracking ----
    reg        aw_received, w_received;
    reg [31:0] aw_addr_r, w_data_r;
    wire       do_write = aw_received && w_received;

    assign S_AWREADY = !S_BVALID && !aw_received;
    assign S_WREADY  = !S_BVALID && !w_received;

    // ---- seg7_driver interface ----
    wire        seg7_we = do_write;
    wire        seg7_re = S_ARVALID && S_ARREADY;
    wire [4:0]  seg7_addr = seg7_we ? aw_addr_r[4:0] : S_ARADDR[4:0];
    wire [31:0] seg7_rdata;

    seg7_driver u_seg7 (
        .clk(clk), .rst_n(rst_n),
        .we(seg7_we), .re(seg7_re),
        .addr(seg7_addr), .wdata(w_data_r),
        .rdata(seg7_rdata),
        .hex0(hex0), .hex1(hex1), .hex2(hex2), .hex3(hex3),
        .hex4(hex4), .hex5(hex5), .hex6(hex6), .hex7(hex7)
    );

    // ---- Write FSM ----
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            aw_received <= 1'b0;  w_received <= 1'b0;
            aw_addr_r   <= 32'd0; w_data_r   <= 32'd0;
            S_BID       <= {ID_WIDTH{1'b0}};
            S_BVALID    <= 1'b0;
        end else begin
            if (S_AWVALID && S_AWREADY) begin
                aw_received <= 1'b1;
                aw_addr_r   <= S_AWADDR;
                S_BID       <= S_AWID;
            end
            if (S_WVALID && S_WREADY) begin
                w_received <= 1'b1;
                w_data_r   <= S_WDATA;
            end
            if (do_write) begin
                aw_received <= 1'b0;
                w_received  <= 1'b0;
                S_BVALID    <= 1'b1;
            end
            if (S_BVALID && S_BREADY) S_BVALID <= 1'b0;
        end
    end

    // ---- Read FSM ----
    assign S_ARREADY = !S_RVALID || S_RREADY;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            S_RVALID <= 1'b0;
            S_RID    <= {ID_WIDTH{1'b0}};
            S_RDATA  <= 32'd0;
        end else begin
            if (S_ARVALID && S_ARREADY) begin
                S_RVALID <= 1'b1;
                S_RID    <= S_ARID;
                S_RDATA  <= seg7_rdata;
            end else if (S_RVALID && S_RREADY) begin
                S_RVALID <= 1'b0;
            end
        end
    end
endmodule
