module axi4_data_master #(
    parameter ID_WIDTH = 4
) (
    input wire clk, rst_n,
    // CPU side
    input  wire [31:0] mem_addr,
    input  wire [31:0] mem_wdata,
    input  wire [3:0]  mem_wstrb,
    input  wire        mem_we,
    input  wire        mem_re,
    output reg  [31:0] mem_rdata,
    output reg         mem_done,
    // Full AXI4 master port (all signals)
    output wire [ID_WIDTH-1:0] M_AWID,
    output reg  [31:0]         M_AWADDR,
    output wire [7:0]          M_AWLEN,
    output wire [2:0]          M_AWSIZE,
    output wire [1:0]          M_AWBURST,
    output wire                M_AWLOCK,
    output wire [3:0]          M_AWCACHE,
    output wire [2:0]          M_AWPROT,
    output wire [3:0]          M_AWQOS,
    output reg                 M_AWVALID,
    input  wire                M_AWREADY,
    output reg  [31:0]         M_WDATA,
    output reg  [3:0]          M_WSTRB,
    output wire                M_WLAST,
    output reg                 M_WVALID,
    input  wire                M_WREADY,
    input  wire [ID_WIDTH-1:0] M_BID,
    input  wire [1:0]          M_BRESP,
    input  wire                M_BVALID,
    output reg                 M_BREADY,
    output wire [ID_WIDTH-1:0] M_ARID,
    output reg  [31:0]         M_ARADDR,
    output wire [7:0]          M_ARLEN,
    output wire [2:0]          M_ARSIZE,
    output wire [1:0]          M_ARBURST,
    output wire                M_ARLOCK,
    output wire [3:0]          M_ARCACHE,
    output wire [2:0]          M_ARPROT,
    output wire [3:0]          M_ARQOS,
    output reg                 M_ARVALID,
    input  wire                M_ARREADY,
    input  wire [ID_WIDTH-1:0] M_RID,
    input  wire [31:0]         M_RDATA,
    input  wire [1:0]          M_RRESP,
    input  wire                M_RLAST,
    input  wire                M_RVALID,
    output reg                 M_RREADY
);

    // Fixed single-beat AXI4 master settings
    assign M_AWID    = {ID_WIDTH{1'b0}};
    assign M_AWLEN   = 8'h00;
    assign M_AWSIZE  = 3'b010;
    assign M_AWBURST = 2'b01;
    assign M_AWLOCK  = 1'b0;
    assign M_AWCACHE = 4'b0011;
    assign M_AWPROT  = 3'b000;
    assign M_AWQOS   = 4'h0;
    assign M_WLAST   = 1'b1;

    assign M_ARID    = {ID_WIDTH{1'b0}};
    assign M_ARLEN   = 8'h00;
    assign M_ARSIZE  = 3'b010;
    assign M_ARBURST = 2'b01;
    assign M_ARLOCK  = 1'b0;
    assign M_ARCACHE = 4'b0011;
    assign M_ARPROT  = 3'b000;
    assign M_ARQOS   = 4'h0;

    localparam D_IDLE = 3'd0, D_AW_W = 3'd1, D_B = 3'd2, D_AR = 3'd3, D_R = 3'd4;
    reg [2:0] state;
    reg aw_done, w_done;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state     <= D_IDLE;
            M_AWADDR  <= 32'd0;
            M_WDATA   <= 32'd0;
            M_WSTRB   <= 4'd0;
            M_ARADDR  <= 32'd0;
            M_AWVALID <= 1'b0;
            M_WVALID  <= 1'b0;
            M_BREADY  <= 1'b0;
            M_ARVALID <= 1'b0;
            M_RREADY  <= 1'b0;
            aw_done   <= 1'b0;
            w_done    <= 1'b0;
            mem_rdata <= 32'd0;
            mem_done  <= 1'b0;
        end else begin
            mem_done <= 1'b0; // Default pulse
            case (state)
                D_IDLE: begin
                    aw_done <= 1'b0;
                    w_done  <= 1'b0;
                    if (mem_we) begin
                        M_AWADDR  <= mem_addr;
                        M_WDATA   <= mem_wdata;
                        M_WSTRB   <= mem_wstrb;
                        M_AWVALID <= 1'b1;
                        M_WVALID  <= 1'b1;
                        state     <= D_AW_W;
                    end else if (mem_re) begin
                        M_ARADDR  <= mem_addr;
                        M_ARVALID <= 1'b1;
                        state     <= D_AR;
                    end
                end
                D_AW_W: begin
                    if (M_AWREADY && M_AWVALID) begin
                        M_AWVALID <= 1'b0;
                        aw_done   <= 1'b1;
                    end
                    if (M_WREADY && M_WVALID) begin
                        M_WVALID <= 1'b0;
                        w_done   <= 1'b1;
                    end
                    if ((aw_done || (M_AWREADY && M_AWVALID)) && 
                        (w_done  || (M_WREADY && M_WVALID))) begin
                        M_BREADY <= 1'b1;
                        state    <= D_B;
                    end
                end
                D_B: begin
                    if (M_BVALID && M_BREADY) begin
                        M_BREADY <= 1'b0;
                        mem_done <= 1'b1;
                        state    <= D_IDLE;
                    end
                end
                D_AR: begin
                    if (M_ARREADY && M_ARVALID) begin
                        M_ARVALID <= 1'b0;
                        M_RREADY  <= 1'b1;
                        state     <= D_R;
                    end
                end
                D_R: begin
                    if (M_RVALID && M_RREADY) begin
                        M_RREADY  <= 1'b0;
                        mem_rdata <= M_RDATA;
                        mem_done  <= 1'b1;
                        if (M_RLAST) state <= D_IDLE;
                    end
                end
                default: state <= D_IDLE;
            endcase
        end
    end

endmodule
