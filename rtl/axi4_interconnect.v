module axi4_interconnect #(
    parameter ID_WIDTH = 4
) (
    input wire clk, rst_n,
    
    // Master port
    input  wire [ID_WIDTH-1:0] M_AWID, input wire [31:0] M_AWADDR, input wire [7:0] M_AWLEN, input wire [2:0] M_AWSIZE, input wire [1:0] M_AWBURST, input wire M_AWLOCK, input wire [3:0] M_AWCACHE, input wire [2:0] M_AWPROT, input wire [3:0] M_AWQOS, input wire M_AWVALID, output wire M_AWREADY,
    input  wire [31:0] M_WDATA, input wire [3:0] M_WSTRB, input wire M_WLAST, input wire M_WVALID, output wire M_WREADY,
    output wire [ID_WIDTH-1:0] M_BID, output wire [1:0] M_BRESP, output wire M_BVALID, input wire M_BREADY,
    input  wire [ID_WIDTH-1:0] M_ARID, input wire [31:0] M_ARADDR, input wire [7:0] M_ARLEN, input wire [2:0] M_ARSIZE, input wire [1:0] M_ARBURST, input wire M_ARLOCK, input wire [3:0] M_ARCACHE, input wire [2:0] M_ARPROT, input wire [3:0] M_ARQOS, input wire M_ARVALID, output wire M_ARREADY,
    output wire [ID_WIDTH-1:0] M_RID, output wire [31:0] M_RDATA, output wire [1:0] M_RRESP, output wire M_RLAST, output wire M_RVALID, input wire M_RREADY,
    
    // Slave 0
    output wire [ID_WIDTH-1:0] S0_AWID, output wire [31:0] S0_AWADDR, output wire [7:0] S0_AWLEN, output wire [2:0] S0_AWSIZE, output wire [1:0] S0_AWBURST, output wire S0_AWLOCK, output wire [3:0] S0_AWCACHE, output wire [2:0] S0_AWPROT, output wire [3:0] S0_AWQOS, output wire S0_AWVALID, input wire S0_AWREADY,
    output wire [31:0] S0_WDATA, output wire [3:0] S0_WSTRB, output wire S0_WLAST, output wire S0_WVALID, input wire S0_WREADY,
    input wire [ID_WIDTH-1:0] S0_BID, input wire [1:0] S0_BRESP, input wire S0_BVALID, output wire S0_BREADY,
    output wire [ID_WIDTH-1:0] S0_ARID, output wire [31:0] S0_ARADDR, output wire [7:0] S0_ARLEN, output wire [2:0] S0_ARSIZE, output wire [1:0] S0_ARBURST, output wire S0_ARLOCK, output wire [3:0] S0_ARCACHE, output wire [2:0] S0_ARPROT, output wire [3:0] S0_ARQOS, output wire S0_ARVALID, input wire S0_ARREADY,
    input wire [ID_WIDTH-1:0] S0_RID, input wire [31:0] S0_RDATA, input wire [1:0] S0_RRESP, input wire S0_RLAST, input wire S0_RVALID, output wire S0_RREADY,
    
    // Slave 1
    output wire [ID_WIDTH-1:0] S1_AWID, output wire [31:0] S1_AWADDR, output wire [7:0] S1_AWLEN, output wire [2:0] S1_AWSIZE, output wire [1:0] S1_AWBURST, output wire S1_AWLOCK, output wire [3:0] S1_AWCACHE, output wire [2:0] S1_AWPROT, output wire [3:0] S1_AWQOS, output wire S1_AWVALID, input wire S1_AWREADY,
    output wire [31:0] S1_WDATA, output wire [3:0] S1_WSTRB, output wire S1_WLAST, output wire S1_WVALID, input wire S1_WREADY,
    input wire [ID_WIDTH-1:0] S1_BID, input wire [1:0] S1_BRESP, input wire S1_BVALID, output wire S1_BREADY,
    output wire [ID_WIDTH-1:0] S1_ARID, output wire [31:0] S1_ARADDR, output wire [7:0] S1_ARLEN, output wire [2:0] S1_ARSIZE, output wire [1:0] S1_ARBURST, output wire S1_ARLOCK, output wire [3:0] S1_ARCACHE, output wire [2:0] S1_ARPROT, output wire [3:0] S1_ARQOS, output wire S1_ARVALID, input wire S1_ARREADY,
    input wire [ID_WIDTH-1:0] S1_RID, input wire [31:0] S1_RDATA, input wire [1:0] S1_RRESP, input wire S1_RLAST, input wire S1_RVALID, output wire S1_RREADY,

    // Slave 2
    output wire [ID_WIDTH-1:0] S2_AWID, output wire [31:0] S2_AWADDR, output wire [7:0] S2_AWLEN, output wire [2:0] S2_AWSIZE, output wire [1:0] S2_AWBURST, output wire S2_AWLOCK, output wire [3:0] S2_AWCACHE, output wire [2:0] S2_AWPROT, output wire [3:0] S2_AWQOS, output wire S2_AWVALID, input wire S2_AWREADY,
    output wire [31:0] S2_WDATA, output wire [3:0] S2_WSTRB, output wire S2_WLAST, output wire S2_WVALID, input wire S2_WREADY,
    input wire [ID_WIDTH-1:0] S2_BID, input wire [1:0] S2_BRESP, input wire S2_BVALID, output wire S2_BREADY,
    output wire [ID_WIDTH-1:0] S2_ARID, output wire [31:0] S2_ARADDR, output wire [7:0] S2_ARLEN, output wire [2:0] S2_ARSIZE, output wire [1:0] S2_ARBURST, output wire S2_ARLOCK, output wire [3:0] S2_ARCACHE, output wire [2:0] S2_ARPROT, output wire [3:0] S2_ARQOS, output wire S2_ARVALID, input wire S2_ARREADY,
    input wire [ID_WIDTH-1:0] S2_RID, input wire [31:0] S2_RDATA, input wire [1:0] S2_RRESP, input wire S2_RLAST, input wire S2_RVALID, output wire S2_RREADY,

    // Slave 3 (Timer)
    output wire [ID_WIDTH-1:0] S3_AWID, output wire [31:0] S3_AWADDR, output wire [7:0] S3_AWLEN, output wire [2:0] S3_AWSIZE, output wire [1:0] S3_AWBURST, output wire S3_AWLOCK, output wire [3:0] S3_AWCACHE, output wire [2:0] S3_AWPROT, output wire [3:0] S3_AWQOS, output wire S3_AWVALID, input wire S3_AWREADY,
    output wire [31:0] S3_WDATA, output wire [3:0] S3_WSTRB, output wire S3_WLAST, output wire S3_WVALID, input wire S3_WREADY,
    input wire [ID_WIDTH-1:0] S3_BID, input wire [1:0] S3_BRESP, input wire S3_BVALID, output wire S3_BREADY,
    output wire [ID_WIDTH-1:0] S3_ARID, output wire [31:0] S3_ARADDR, output wire [7:0] S3_ARLEN, output wire [2:0] S3_ARSIZE, output wire [1:0] S3_ARBURST, output wire S3_ARLOCK, output wire [3:0] S3_ARCACHE, output wire [2:0] S3_ARPROT, output wire [3:0] S3_ARQOS, output wire S3_ARVALID, input wire S3_ARREADY,
    input wire [ID_WIDTH-1:0] S3_RID, input wire [31:0] S3_RDATA, input wire [1:0] S3_RRESP, input wire S3_RLAST, input wire S3_RVALID, output wire S3_RREADY,

    // Slave 4 (NPU)
    output wire [ID_WIDTH-1:0] S4_AWID, output wire [31:0] S4_AWADDR, output wire [7:0] S4_AWLEN, output wire [2:0] S4_AWSIZE, output wire [1:0] S4_AWBURST, output wire S4_AWLOCK, output wire [3:0] S4_AWCACHE, output wire [2:0] S4_AWPROT, output wire [3:0] S4_AWQOS, output wire S4_AWVALID, input wire S4_AWREADY,
    output wire [31:0] S4_WDATA, output wire [3:0] S4_WSTRB, output wire S4_WLAST, output wire S4_WVALID, input wire S4_WREADY,
    input wire [ID_WIDTH-1:0] S4_BID, input wire [1:0] S4_BRESP, input wire S4_BVALID, output wire S4_BREADY,
    output wire [ID_WIDTH-1:0] S4_ARID, output wire [31:0] S4_ARADDR, output wire [7:0] S4_ARLEN, output wire [2:0] S4_ARSIZE, output wire [1:0] S4_ARBURST, output wire S4_ARLOCK, output wire [3:0] S4_ARCACHE, output wire [2:0] S4_ARPROT, output wire [3:0] S4_ARQOS, output wire S4_ARVALID, input wire S4_ARREADY,
    input wire [ID_WIDTH-1:0] S4_RID, input wire [31:0] S4_RDATA, input wire [1:0] S4_RRESP, input wire S4_RLAST, input wire S4_RVALID, output wire S4_RREADY,

    // Slave 5 (7-Segment)
    output wire [ID_WIDTH-1:0] S5_AWID, output wire [31:0] S5_AWADDR, output wire [7:0] S5_AWLEN, output wire [2:0] S5_AWSIZE, output wire [1:0] S5_AWBURST, output wire S5_AWLOCK, output wire [3:0] S5_AWCACHE, output wire [2:0] S5_AWPROT, output wire [3:0] S5_AWQOS, output wire S5_AWVALID, input wire S5_AWREADY,
    output wire [31:0] S5_WDATA, output wire [3:0] S5_WSTRB, output wire S5_WLAST, output wire S5_WVALID, input wire S5_WREADY,
    input wire [ID_WIDTH-1:0] S5_BID, input wire [1:0] S5_BRESP, input wire S5_BVALID, output wire S5_BREADY,
    output wire [ID_WIDTH-1:0] S5_ARID, output wire [31:0] S5_ARADDR, output wire [7:0] S5_ARLEN, output wire [2:0] S5_ARSIZE, output wire [1:0] S5_ARBURST, output wire S5_ARLOCK, output wire [3:0] S5_ARCACHE, output wire [2:0] S5_ARPROT, output wire [3:0] S5_ARQOS, output wire S5_ARVALID, input wire S5_ARREADY,
    input wire [ID_WIDTH-1:0] S5_RID, input wire [31:0] S5_RDATA, input wire [1:0] S5_RRESP, input wire S5_RLAST, input wire S5_RVALID, output wire S5_RREADY
);

    function [2:0] decode_addr(input [31:0] addr);
    begin
        if (addr[31] == 1'b0) decode_addr = 3'd0;
        else if (addr[31] == 1'b1 && addr[15:12] == 4'h0) decode_addr = 3'd1;
        else if (addr[31] == 1'b1 && addr[15:12] == 4'h1) decode_addr = 3'd2;
        else if (addr[31] == 1'b1 && addr[15:12] == 4'h2) decode_addr = 3'd3;
        else if (addr[31] == 1'b1 && addr[15:12] == 4'h3) decode_addr = 3'd4;
        else if (addr[31] == 1'b1 && addr[15:12] == 4'h4) decode_addr = 3'd5;
        else decode_addr = 3'd6; // DECERR
    end
    endfunction

    reg [2:0] wr_sel;
    reg       wr_active;
    reg [2:0] rd_sel;
    reg       rd_active;
    
    // DECERR dummy slave signals
    reg err_awready, err_wready, err_bvalid;
    reg err_arready, err_rvalid;
    reg [ID_WIDTH-1:0] err_id;

    wire [2:0] aw_target = decode_addr(M_AWADDR);
    wire [2:0] ar_target = decode_addr(M_ARADDR);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wr_sel <= 3'd0;
            wr_active <= 1'b0;
            rd_sel <= 3'd0;
            rd_active <= 1'b0;
            
            err_awready <= 1'b0;
            err_wready  <= 1'b0;
            err_bvalid  <= 1'b0;
            err_arready <= 1'b0;
            err_rvalid  <= 1'b0;
            err_id      <= 0;
        end else begin
            if (M_AWVALID && !wr_active) begin
                if (aw_target == 3'd6) begin
                    wr_sel <= aw_target;
                    wr_active <= 1'b1;
                    err_awready <= 1'b1;
                    err_id <= M_AWID;
                end else if (M_AWREADY) begin
                    wr_sel <= aw_target;
                    wr_active <= 1'b1;
                end
            end
            if (M_WVALID && M_WREADY && M_WLAST && wr_active) begin
                if (wr_sel == 3'd6) err_wready <= 1'b0;
            end
            if (M_BVALID && M_BREADY && wr_active) begin
                wr_active <= 1'b0;
                if (wr_sel == 3'd6) err_bvalid <= 1'b0;
            end

            if (M_ARVALID && !rd_active) begin
                if (ar_target == 3'd6) begin
                    rd_sel <= ar_target;
                    rd_active <= 1'b1;
                    err_arready <= 1'b1;
                    err_id <= M_ARID;
                end else if (M_ARREADY) begin
                    rd_sel <= ar_target;
                    rd_active <= 1'b1;
                end
            end
            if (M_RVALID && M_RREADY && M_RLAST && rd_active) begin
                rd_active <= 1'b0;
                if (rd_sel == 3'd6) err_rvalid <= 1'b0;
            end

            // DECERR state machine internals
            if (err_awready && M_AWVALID) err_awready <= 1'b0;
            if (wr_sel == 3'd6 && wr_active) begin
                if (M_WVALID && !err_wready && !err_bvalid) err_wready <= 1'b1;
                if (err_wready && M_WVALID && M_WLAST) begin
                    err_wready <= 1'b0;
                    err_bvalid <= 1'b1;
                end
            end
            
            if (err_arready && M_ARVALID) err_arready <= 1'b0;
            if (rd_sel == 3'd6 && rd_active) begin
                if (!err_arready && !err_rvalid) err_rvalid <= 1'b1;
            end
        end
    end

    // AW Channel
    assign S0_AWVALID = (M_AWVALID && !wr_active && aw_target == 3'd0);
    assign S1_AWVALID = (M_AWVALID && !wr_active && aw_target == 3'd1);
    assign S2_AWVALID = (M_AWVALID && !wr_active && aw_target == 3'd2);
    assign S3_AWVALID = (M_AWVALID && !wr_active && aw_target == 3'd3);
    assign S4_AWVALID = (M_AWVALID && !wr_active && aw_target == 3'd4);
    assign S5_AWVALID = (M_AWVALID && !wr_active && aw_target == 3'd5);
    assign M_AWREADY  = (aw_target == 3'd0) ? S0_AWREADY :
                        (aw_target == 3'd1) ? S1_AWREADY :
                        (aw_target == 3'd2) ? S2_AWREADY :
                        (aw_target == 3'd3) ? S3_AWREADY :
                        (aw_target == 3'd4) ? S4_AWREADY :
                        (aw_target == 3'd5) ? S5_AWREADY : err_awready;

    // Common AW passthrough
    assign S0_AWID = M_AWID; assign S0_AWADDR = M_AWADDR; assign S0_AWLEN = M_AWLEN; assign S0_AWSIZE = M_AWSIZE; assign S0_AWBURST = M_AWBURST; assign S0_AWLOCK = M_AWLOCK; assign S0_AWCACHE = M_AWCACHE; assign S0_AWPROT = M_AWPROT; assign S0_AWQOS = M_AWQOS;
    assign S1_AWID = M_AWID; assign S1_AWADDR = M_AWADDR; assign S1_AWLEN = M_AWLEN; assign S1_AWSIZE = M_AWSIZE; assign S1_AWBURST = M_AWBURST; assign S1_AWLOCK = M_AWLOCK; assign S1_AWCACHE = M_AWCACHE; assign S1_AWPROT = M_AWPROT; assign S1_AWQOS = M_AWQOS;
    assign S2_AWID = M_AWID; assign S2_AWADDR = M_AWADDR; assign S2_AWLEN = M_AWLEN; assign S2_AWSIZE = M_AWSIZE; assign S2_AWBURST = M_AWBURST; assign S2_AWLOCK = M_AWLOCK; assign S2_AWCACHE = M_AWCACHE; assign S2_AWPROT = M_AWPROT; assign S2_AWQOS = M_AWQOS;
    assign S3_AWID = M_AWID; assign S3_AWADDR = M_AWADDR; assign S3_AWLEN = M_AWLEN; assign S3_AWSIZE = M_AWSIZE; assign S3_AWBURST = M_AWBURST; assign S3_AWLOCK = M_AWLOCK; assign S3_AWCACHE = M_AWCACHE; assign S3_AWPROT = M_AWPROT; assign S3_AWQOS = M_AWQOS;
    assign S4_AWID = M_AWID; assign S4_AWADDR = M_AWADDR; assign S4_AWLEN = M_AWLEN; assign S4_AWSIZE = M_AWSIZE; assign S4_AWBURST = M_AWBURST; assign S4_AWLOCK = M_AWLOCK; assign S4_AWCACHE = M_AWCACHE; assign S4_AWPROT = M_AWPROT; assign S4_AWQOS = M_AWQOS;
    assign S5_AWID = M_AWID; assign S5_AWADDR = M_AWADDR; assign S5_AWLEN = M_AWLEN; assign S5_AWSIZE = M_AWSIZE; assign S5_AWBURST = M_AWBURST; assign S5_AWLOCK = M_AWLOCK; assign S5_AWCACHE = M_AWCACHE; assign S5_AWPROT = M_AWPROT; assign S5_AWQOS = M_AWQOS;

    // W Channel (Latched routing)
    wire [2:0] w_route = wr_active ? wr_sel : aw_target;
    
    // Only allow WVALID to propagate if we know the route (either active, or AW is present)
    wire valid_w_route = wr_active || M_AWVALID;

    assign S0_WVALID = (valid_w_route && w_route == 3'd0) ? M_WVALID : 1'b0;
    assign S1_WVALID = (valid_w_route && w_route == 3'd1) ? M_WVALID : 1'b0;
    assign S2_WVALID = (valid_w_route && w_route == 3'd2) ? M_WVALID : 1'b0;
    assign S3_WVALID = (valid_w_route && w_route == 3'd3) ? M_WVALID : 1'b0;
    assign S4_WVALID = (valid_w_route && w_route == 3'd4) ? M_WVALID : 1'b0;
    assign S5_WVALID = (valid_w_route && w_route == 3'd5) ? M_WVALID : 1'b0;
    
    assign M_WREADY  = !valid_w_route ? 1'b0 :
                       (w_route == 3'd0) ? S0_WREADY :
                       (w_route == 3'd1) ? S1_WREADY :
                       (w_route == 3'd2) ? S2_WREADY :
                       (w_route == 3'd3) ? S3_WREADY :
                       (w_route == 3'd4) ? S4_WREADY :
                       (w_route == 3'd5) ? S5_WREADY : err_wready;

    assign S0_WDATA = M_WDATA; assign S0_WSTRB = M_WSTRB; assign S0_WLAST = M_WLAST;
    assign S1_WDATA = M_WDATA; assign S1_WSTRB = M_WSTRB; assign S1_WLAST = M_WLAST;
    assign S2_WDATA = M_WDATA; assign S2_WSTRB = M_WSTRB; assign S2_WLAST = M_WLAST;
    assign S3_WDATA = M_WDATA; assign S3_WSTRB = M_WSTRB; assign S3_WLAST = M_WLAST;
    assign S4_WDATA = M_WDATA; assign S4_WSTRB = M_WSTRB; assign S4_WLAST = M_WLAST;
    assign S5_WDATA = M_WDATA; assign S5_WSTRB = M_WSTRB; assign S5_WLAST = M_WLAST;

    // B Channel
    assign M_BVALID  = (wr_sel == 3'd0) ? S0_BVALID :
                    (wr_sel == 3'd5) ? S5_BVALID :
                       (wr_sel == 3'd1) ? S1_BVALID :
                       (wr_sel == 3'd2) ? S2_BVALID :
                       (wr_sel == 3'd3) ? S3_BVALID :
                       (wr_sel == 3'd4) ? S4_BVALID : err_bvalid;
    assign M_BID     = (wr_sel == 3'd0) ? S0_BID :
                    (wr_sel == 3'd5) ? S5_BID :
                       (wr_sel == 3'd1) ? S1_BID :
                       (wr_sel == 3'd2) ? S2_BID :
                       (wr_sel == 3'd3) ? S3_BID :
                       (wr_sel == 3'd4) ? S4_BID : err_id;
    assign M_BRESP   = (wr_sel == 3'd6) ? 2'b11 :
                       (wr_sel == 3'd0) ? S0_BRESP :
                       (wr_sel == 3'd1) ? S1_BRESP :
                       (wr_sel == 3'd2) ? S2_BRESP :
                       (wr_sel == 3'd3) ? S3_BRESP : S4_BRESP;
                       
    assign S0_BREADY = (wr_sel == 3'd0) ? M_BREADY : 1'b0;
    assign S1_BREADY = (wr_sel == 3'd1) ? M_BREADY : 1'b0;
    assign S2_BREADY = (wr_sel == 3'd2) ? M_BREADY : 1'b0;
    assign S3_BREADY = (wr_sel == 3'd3) ? M_BREADY : 1'b0;
    assign S4_BREADY = (wr_sel == 3'd4) ? M_BREADY : 1'b0;
    assign S5_BREADY = (wr_sel == 3'd5) ? M_BREADY : 1'b0;

    // AR Channel
    assign S0_ARVALID = (M_ARVALID && !rd_active && ar_target == 3'd0);
    assign S1_ARVALID = (M_ARVALID && !rd_active && ar_target == 3'd1);
    assign S2_ARVALID = (M_ARVALID && !rd_active && ar_target == 3'd2);
    assign S3_ARVALID = (M_ARVALID && !rd_active && ar_target == 3'd3);
    assign S4_ARVALID = (M_ARVALID && !rd_active && ar_target == 3'd4);
    assign S5_ARVALID = (M_ARVALID && !rd_active && ar_target == 3'd5);
    assign M_ARREADY  = (ar_target == 3'd0) ? S0_ARREADY :
                        (ar_target == 3'd1) ? S1_ARREADY :
                        (ar_target == 3'd2) ? S2_ARREADY :
                        (ar_target == 3'd3) ? S3_ARREADY :
                        (ar_target == 3'd4) ? S4_ARREADY :
                        (ar_target == 3'd5) ? S5_ARREADY : err_arready;

    assign S0_ARID = M_ARID; assign S0_ARADDR = M_ARADDR; assign S0_ARLEN = M_ARLEN; assign S0_ARSIZE = M_ARSIZE; assign S0_ARBURST = M_ARBURST; assign S0_ARLOCK = M_ARLOCK; assign S0_ARCACHE = M_ARCACHE; assign S0_ARPROT = M_ARPROT; assign S0_ARQOS = M_ARQOS;
    assign S1_ARID = M_ARID; assign S1_ARADDR = M_ARADDR; assign S1_ARLEN = M_ARLEN; assign S1_ARSIZE = M_ARSIZE; assign S1_ARBURST = M_ARBURST; assign S1_ARLOCK = M_ARLOCK; assign S1_ARCACHE = M_ARCACHE; assign S1_ARPROT = M_ARPROT; assign S1_ARQOS = M_ARQOS;
    assign S2_ARID = M_ARID; assign S2_ARADDR = M_ARADDR; assign S2_ARLEN = M_ARLEN; assign S2_ARSIZE = M_ARSIZE; assign S2_ARBURST = M_ARBURST; assign S2_ARLOCK = M_ARLOCK; assign S2_ARCACHE = M_ARCACHE; assign S2_ARPROT = M_ARPROT; assign S2_ARQOS = M_ARQOS;
    assign S3_ARID = M_ARID; assign S3_ARADDR = M_ARADDR; assign S3_ARLEN = M_ARLEN; assign S3_ARSIZE = M_ARSIZE; assign S3_ARBURST = M_ARBURST; assign S3_ARLOCK = M_ARLOCK; assign S3_ARCACHE = M_ARCACHE; assign S3_ARPROT = M_ARPROT; assign S3_ARQOS = M_ARQOS;
    assign S4_ARID = M_ARID; assign S4_ARADDR = M_ARADDR; assign S4_ARLEN = M_ARLEN; assign S4_ARSIZE = M_ARSIZE; assign S4_ARBURST = M_ARBURST; assign S4_ARLOCK = M_ARLOCK; assign S4_ARCACHE = M_ARCACHE; assign S4_ARPROT = M_ARPROT; assign S4_ARQOS = M_ARQOS;
    assign S5_ARID = M_ARID; assign S5_ARADDR = M_ARADDR; assign S5_ARLEN = M_ARLEN; assign S5_ARSIZE = M_ARSIZE; assign S5_ARBURST = M_ARBURST; assign S5_ARLOCK = M_ARLOCK; assign S5_ARCACHE = M_ARCACHE; assign S5_ARPROT = M_ARPROT; assign S5_ARQOS = M_ARQOS;

    // R Channel
    assign M_RVALID  = (rd_sel == 3'd0) ? S0_RVALID :
                    (rd_sel == 3'd5) ? S5_RVALID :
                       (rd_sel == 3'd1) ? S1_RVALID :
                       (rd_sel == 3'd2) ? S2_RVALID :
                       (rd_sel == 3'd3) ? S3_RVALID :
                       (rd_sel == 3'd4) ? S4_RVALID : err_rvalid;
    assign M_RID     = (rd_sel == 3'd0) ? S0_RID :
                    (rd_sel == 3'd5) ? S5_RID :
                       (rd_sel == 3'd1) ? S1_RID :
                       (rd_sel == 3'd2) ? S2_RID :
                       (rd_sel == 3'd3) ? S3_RID :
                       (rd_sel == 3'd4) ? S4_RID : err_id;
    assign M_RDATA   = (rd_sel == 3'd6) ? 32'hDEADBEEF :
                       (rd_sel == 3'd0) ? S0_RDATA :
                       (rd_sel == 3'd1) ? S1_RDATA :
                       (rd_sel == 3'd2) ? S2_RDATA :
                       (rd_sel == 3'd3) ? S3_RDATA :
                       (rd_sel == 3'd5) ? S5_RDATA : S4_RDATA;
    assign M_RRESP   = (rd_sel == 3'd6) ? 2'b11 :
                       (rd_sel == 3'd0) ? S0_RRESP :
                       (rd_sel == 3'd1) ? S1_RRESP :
                       (rd_sel == 3'd2) ? S2_RRESP :
                       (rd_sel == 3'd3) ? S3_RRESP :
                       (rd_sel == 3'd5) ? S5_RRESP : S4_RRESP;
    assign M_RLAST   = (rd_sel == 3'd0) ? S0_RLAST :
                    (rd_sel == 3'd5) ? S5_RLAST :
                       (rd_sel == 3'd1) ? S1_RLAST :
                       (rd_sel == 3'd2) ? S2_RLAST :
                       (rd_sel == 3'd3) ? S3_RLAST :
                       (rd_sel == 3'd4) ? S4_RLAST : 1'b1;

    assign S0_RREADY = (rd_sel == 3'd0) ? M_RREADY : 1'b0;
    assign S1_RREADY = (rd_sel == 3'd1) ? M_RREADY : 1'b0;
    assign S2_RREADY = (rd_sel == 3'd2) ? M_RREADY : 1'b0;
    assign S3_RREADY = (rd_sel == 3'd3) ? M_RREADY : 1'b0;
    assign S4_RREADY = (rd_sel == 3'd4) ? M_RREADY : 1'b0;
    assign S5_RREADY = (rd_sel == 3'd5) ? M_RREADY : 1'b0;

endmodule
