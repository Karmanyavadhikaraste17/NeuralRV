`timescale 1ns / 1ps

// -----------------------------------------------------------------------
// l2_cache.v - 16KB Direct-Mapped Unified Cache
// Write-Through, No-Write-Allocate.
// Cache Line: 16 words (64 bytes). Total Lines: 256.
// -----------------------------------------------------------------------
module l2_cache #(
    parameter ID_WIDTH = 4
)(
    input  wire clk,
    input  wire rst_n,

    // AXI4 Slave Interface (from Interconnect)
    input  wire [ID_WIDTH-1:0] S_AWID,   input wire [31:0] S_AWADDR, input wire [7:0] S_AWLEN, input wire [2:0] S_AWSIZE, input wire [1:0] S_AWBURST, input wire S_AWVALID, output reg S_AWREADY,
    input  wire [31:0] S_WDATA, input wire [3:0] S_WSTRB, input wire S_WLAST, input wire S_WVALID, output reg S_WREADY,
    output reg [ID_WIDTH-1:0] S_BID,     output reg [1:0] S_BRESP, output reg S_BVALID, input wire S_BREADY,
    input  wire [ID_WIDTH-1:0] S_ARID,   input wire [31:0] S_ARADDR, input wire [7:0] S_ARLEN, input wire [2:0] S_ARSIZE, input wire [1:0] S_ARBURST, input wire S_ARVALID, output reg S_ARREADY,
    output reg [ID_WIDTH-1:0] S_RID,     output reg [31:0] S_RDATA, output reg [1:0] S_RRESP, output reg S_RLAST, output reg S_RVALID, input wire S_RREADY,

    // AXI4 Master Interface (to SDRAM Bridge)
    output reg [ID_WIDTH-1:0] M_AWID,   output reg [31:0] M_AWADDR, output reg [7:0] M_AWLEN, output reg [2:0] M_AWSIZE, output reg [1:0] M_AWBURST, output reg M_AWVALID, input wire M_AWREADY,
    output reg [31:0] M_WDATA, output reg [3:0] M_WSTRB, output reg M_WLAST, output reg M_WVALID, input wire M_WREADY,
    input  wire [ID_WIDTH-1:0] M_BID,     input wire [1:0] M_BRESP, input wire M_BVALID, output reg M_BREADY,
    output reg [ID_WIDTH-1:0] M_ARID,   output reg [31:0] M_ARADDR, output reg [7:0] M_ARLEN, output reg [2:0] M_ARSIZE, output reg [1:0] M_ARBURST, output reg M_ARVALID, input wire M_ARREADY,
    input  wire [ID_WIDTH-1:0] M_RID,     input wire [31:0] M_RDATA, input wire [1:0] M_RRESP, input wire M_RLAST, input wire M_RVALID, output reg M_RREADY
);

    // Cache parameters
    // Address breakdown: [31:14] Tag (18 bits), [13:6] Index (8 bits = 256 lines), [5:2] Offset (4 bits = 16 words)
    reg [17:0] cache_tags [0:255];
    reg        cache_valid [0:255];
    reg [31:0] cache_data [0:255][0:15]; // BRAM inference

    integer i;

    // FSM States
    localparam ST_IDLE = 0, ST_COMPARE = 1, ST_FETCH_REQ = 2, ST_FETCH_DATA = 3, ST_RETURN_DATA = 4;
    localparam ST_WRITE_REQ = 5, ST_WRITE_DATA = 6, ST_WRITE_RESP = 7;
    reg [3:0] state;

    reg [31:0] req_addr;
    reg [ID_WIDTH-1:0] req_id;
    reg [7:0] req_len;
    reg [7:0] burst_count;
    
    wire [17:0] tag = req_addr[31:14];
    wire [7:0]  idx = req_addr[13:6];
    wire [3:0]  off = req_addr[5:2];

    wire hit = cache_valid[idx] && (cache_tags[idx] == tag);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (i=0; i<256; i=i+1) cache_valid[i] <= 0;
            state <= ST_IDLE;
            S_ARREADY <= 0; S_AWREADY <= 0; S_WREADY <= 0;
            S_RVALID <= 0; S_BVALID <= 0;
            M_ARVALID <= 0; M_AWVALID <= 0; M_WVALID <= 0; M_BREADY <= 0; M_RREADY <= 0;
        end else begin
            S_ARREADY <= 0; S_AWREADY <= 0; S_WREADY <= 0;
            S_RVALID <= 0; S_BVALID <= 0; M_BREADY <= 0; M_RREADY <= 0;
            M_ARVALID <= 0; M_AWVALID <= 0; M_WVALID <= 0; M_WLAST <= 0;

            case (state)
                ST_IDLE: begin
                    if (S_ARVALID) begin
                        S_ARREADY <= 1;
                        req_addr <= S_ARADDR;
                        req_id <= S_ARID;
                        req_len <= S_ARLEN;
                        burst_count <= 0;
                        state <= ST_COMPARE;
                    end else if (S_AWVALID) begin
                        S_AWREADY <= 1;
                        req_addr <= S_AWADDR;
                        req_id <= S_AWID;
                        req_len <= S_AWLEN;
                        burst_count <= 0;
                        state <= ST_WRITE_REQ;
                    end
                end

                ST_COMPARE: begin
                    if (hit) begin
                        state <= ST_RETURN_DATA;
                    end else begin
                        state <= ST_FETCH_REQ;
                    end
                end

                ST_FETCH_REQ: begin
                    M_ARVALID <= 1;
                    M_ARADDR <= {req_addr[31:6], 6'b000000}; // Align to 64-byte line
                    M_ARLEN <= 15; // 16 words
                    M_ARSIZE <= 3'b010; // 4 bytes
                    M_ARBURST <= 2'b01; // INCR
                    M_ARID <= req_id;
                    if (M_ARVALID && M_ARREADY) begin
                        state <= ST_FETCH_DATA;
                        burst_count <= 0;
                    end
                end

                ST_FETCH_DATA: begin
                    M_RREADY <= 1;
                    if (M_RVALID && M_RREADY) begin
                        cache_data[idx][burst_count[3:0]] <= M_RDATA;
                        burst_count <= burst_count + 1;
                        if (M_RLAST) begin
                            cache_valid[idx] <= 1;
                            cache_tags[idx] <= tag;
                            state <= ST_RETURN_DATA;
                            burst_count <= 0;
                        end
                    end
                end

                ST_RETURN_DATA: begin
                    S_RVALID <= 1;
                    S_RDATA <= cache_data[idx][off + burst_count[3:0]];
                    S_RID <= req_id;
                    S_RRESP <= 2'b00;
                    S_RLAST <= (burst_count == req_len);
                    
                    if (S_RVALID && S_RREADY) begin
                        if (burst_count == req_len) begin
                            state <= ST_IDLE;
                        end else begin
                            burst_count <= burst_count + 1;
                        end
                    end
                end

                // Write-through logic
                ST_WRITE_REQ: begin
                    M_AWVALID <= 1;
                    M_AWADDR <= req_addr;
                    M_AWLEN <= req_len;
                    M_AWSIZE <= 3'b010;
                    M_AWBURST <= 2'b01;
                    M_AWID <= req_id;
                    if (M_AWVALID && M_AWREADY) begin
                        state <= ST_WRITE_DATA;
                    end
                end

                ST_WRITE_DATA: begin
                    S_WREADY <= M_WREADY;
                    M_WVALID <= S_WVALID;
                    M_WDATA <= S_WDATA;
                    M_WSTRB <= S_WSTRB;
                    M_WLAST <= S_WLAST;
                    
                    if (S_WVALID && M_WREADY) begin
                        // Update cache if hit (Write-Update)
                        if (hit) begin
                            cache_data[idx][off + burst_count[3:0]] <= S_WDATA;
                        end
                        burst_count <= burst_count + 1;
                        if (S_WLAST) begin
                            state <= ST_WRITE_RESP;
                        end
                    end
                end

                ST_WRITE_RESP: begin
                    M_BREADY <= 1;
                    S_BVALID <= M_BVALID;
                    S_BRESP <= M_BRESP;
                    S_BID <= M_BID;
                    if (M_BVALID && S_BREADY) begin
                        state <= ST_IDLE;
                    end
                end
            endcase
        end
    end

endmodule
