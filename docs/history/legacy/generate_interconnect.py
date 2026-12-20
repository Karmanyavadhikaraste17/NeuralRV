# OBSOLETE (marked 19 Dec 2026): early one-off generator that OVERWRITES
# rtl/axi4_interconnect.v with an outdated template. The maintained generator is
# scripts/gen_axi4_interconnect.py. Kept only for history; refuses to run.
raise SystemExit("legacy/generate_interconnect.py is obsolete - use scripts/gen_axi4_interconnect.py")
import re

with open('rtl/axi4_interconnect.v', 'r') as f:
    orig = f.read()

out = '''	imescale 1ns / 1ps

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

'''

for i in range(13):
    out += f'''    // Slave {i}
    output wire [ID_WIDTH-1:0] S{i}_AWID, output wire [31:0] S{i}_AWADDR, output wire [7:0] S{i}_AWLEN, output wire [2:0] S{i}_AWSIZE, output wire [1:0] S{i}_AWBURST, output wire S{i}_AWLOCK, output wire [3:0] S{i}_AWCACHE, output wire [2:0] S{i}_AWPROT, output wire [3:0] S{i}_AWQOS, output wire S{i}_AWVALID, input wire S{i}_AWREADY,
    output wire [31:0] S{i}_WDATA, output wire [3:0] S{i}_WSTRB, output wire S{i}_WLAST, output wire S{i}_WVALID, input wire S{i}_WREADY,
    input wire [ID_WIDTH-1:0] S{i}_BID, input wire [1:0] S{i}_BRESP, input wire S{i}_BVALID, output wire S{i}_BREADY,
    output wire [ID_WIDTH-1:0] S{i}_ARID, output wire [31:0] S{i}_ARADDR, output wire [7:0] S{i}_ARLEN, output wire [2:0] S{i}_ARSIZE, output wire [1:0] S{i}_ARBURST, output wire S{i}_ARLOCK, output wire [3:0] S{i}_ARCACHE, output wire [2:0] S{i}_ARPROT, output wire [3:0] S{i}_ARQOS, output wire S{i}_ARVALID, input wire S{i}_ARREADY,
    input wire [ID_WIDTH-1:0] S{i}_RID, input wire [31:0] S{i}_RDATA, input wire [1:0] S{i}_RRESP, input wire S{i}_RLAST, input wire S{i}_RVALID, output wire S{i}_RREADY{"," if i < 12 else ""}
'''

out += ''');

    // Default error responses for unmapped addresses
    wire err_awready = 1'b1;
    wire err_wready = 1'b1;
    wire err_bvalid = 1'b1;
    wire err_arready = 1'b1;
    wire err_rvalid = 1'b1;
    wire [ID_WIDTH-1:0] err_id = M_AWID;

    // Address decoding
    function [3:0] decode_addr(input [31:0] addr);
        begin
            if (addr >= 32'h0000_0000 && addr <= 32'h3FFF_FFFF) decode_addr = 4'd0; // Data RAM
            else if (addr >= 32'h8000_0000 && addr <= 32'h8000_0FFF) decode_addr = 4'd1; // GPIO
            else if (addr >= 32'h8000_1000 && addr <= 32'h8000_1FFF) decode_addr = 4'd2; // UART
            else if (addr >= 32'h8000_2000 && addr <= 32'h8000_2FFF) decode_addr = 4'd3; // Timer
            else if (addr >= 32'h8000_3000 && addr <= 32'h8000_3FFF) decode_addr = 4'd4; // NPU
            else if (addr >= 32'h8000_4000 && addr <= 32'h8000_4FFF) decode_addr = 4'd5; // 7-Segment
            else if (addr >= 32'h6000_0000 && addr <= 32'h6000_0FFF) decode_addr = 4'd6; // USB
            else if (addr >= 32'h4000_0000 && addr <= 32'h5FFF_FFFF) decode_addr = 4'd7; // SDRAM
            else if (addr >= 32'h9000_0000 && addr <= 32'h9FFF_FFFF) decode_addr = 4'd8; // L2 Cache
            else if (addr >= 32'hA000_0000 && addr <= 32'hA000_0FFF) decode_addr = 4'd9; // SD/MMC
            else if (addr >= 32'hB000_0000 && addr <= 32'hB000_0FFF) decode_addr = 4'd10; // Ethernet MAC
            else if (addr >= 32'hC000_0000 && addr <= 32'hC000_0FFF) decode_addr = 4'd11; // SPI/QSPI
            else if (addr >= 32'hD000_0000 && addr <= 32'hD000_0FFF) decode_addr = 4'd12; // MIPI CSI-2
            else decode_addr = 4'd15; // Unmapped
        end
    endfunction

    wire [3:0] aw_target = decode_addr(M_AWADDR);
    wire [3:0] ar_target = decode_addr(M_ARADDR);

    // State tracking for writes (AW -> W -> B)
    reg [3:0] w_route;
    reg valid_w_route;
    reg wr_active;
    reg [3:0] wr_sel;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            w_route <= 4'd0;
            valid_w_route <= 1'b0;
            wr_active <= 1'b0;
            wr_sel <= 4'd0;
        end else begin
            if (M_AWVALID && M_AWREADY && !wr_active) begin
                w_route <= aw_target;
                valid_w_route <= 1'b1;
                wr_active <= 1'b1;
                wr_sel <= aw_target;
            end
            if (M_BVALID && M_BREADY) begin
                wr_active <= 1'b0;
                valid_w_route <= 1'b0;
            end
        end
    end

    // State tracking for reads (AR -> R)
    reg rd_active;
    reg [3:0] rd_sel;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rd_active <= 1'b0;
            rd_sel <= 4'd0;
        end else begin
            if (M_ARVALID && M_ARREADY && !rd_active) begin
                rd_active <= 1'b1;
                rd_sel <= ar_target;
            end
            if (M_RVALID && M_RREADY && M_RLAST) begin
                rd_active <= 1'b0;
            end
        end
    end

    // Routing Logic - Masters to Slaves
'''

for i in range(13):
    out += f'''
// Slave {i} routing
assign S{i}_AWVALID = (M_AWVALID && !wr_active && aw_target == 4'd{i});
assign S{i}_AWID = M_AWID; assign S{i}_AWADDR = M_AWADDR; assign S{i}_AWLEN = M_AWLEN; assign S{i}_AWSIZE = M_AWSIZE; assign S{i}_AWBURST = M_AWBURST; assign S{i}_AWLOCK = M_AWLOCK; assign S{i}_AWCACHE = M_AWCACHE; assign S{i}_AWPROT = M_AWPROT; assign S{i}_AWQOS = M_AWQOS;
assign S{i}_WVALID = (valid_w_route && w_route == 4'd{i}) ? M_WVALID : 1'b0;
assign S{i}_WDATA = M_WDATA; assign S{i}_WSTRB = M_WSTRB; assign S{i}_WLAST = M_WLAST;
assign S{i}_BREADY = (wr_sel == 4'd{i}) ? M_BREADY : 1'b0;
assign S{i}_ARVALID = (M_ARVALID && !rd_active && ar_target == 4'd{i});
assign S{i}_ARID = M_ARID; assign S{i}_ARADDR = M_ARADDR; assign S{i}_ARLEN = M_ARLEN; assign S{i}_ARSIZE = M_ARSIZE; assign S{i}_ARBURST = M_ARBURST; assign S{i}_ARLOCK = M_ARLOCK; assign S{i}_ARCACHE = M_ARCACHE; assign S{i}_ARPROT = M_ARPROT; assign S{i}_ARQOS = M_ARQOS;
assign S{i}_RREADY = (rd_sel == 4'd{i}) ? M_RREADY : 1'b0;
'''

out += '''
    // Routing Logic - Slaves to Masters
    assign M_AWREADY = (aw_target == 4'd0) ? S0_AWREADY :
'''
for i in range(1, 13):
    out += f'                       (aw_target == 4\'d{i}) ? S{i}_AWREADY :\n'
out += '''                       err_awready;

    assign M_WREADY = (w_route == 4'd0) ? S0_WREADY :
'''
for i in range(1, 13):
    out += f'                      (w_route == 4\'d{i}) ? S{i}_WREADY :\n'
out += '''                      err_wready;

    assign M_BVALID = (wr_sel == 4'd0) ? S0_BVALID :
'''
for i in range(1, 13):
    out += f'                      (wr_sel == 4\'d{i}) ? S{i}_BVALID :\n'
out += '''                      err_bvalid;

    assign M_BID = (wr_sel == 4'd0) ? S0_BID :
'''
for i in range(1, 13):
    out += f'                   (wr_sel == 4\'d{i}) ? S{i}_BID :\n'
out += '''                   err_id;

    assign M_BRESP = (wr_sel == 4'd0) ? S0_BRESP :
'''
for i in range(1, 13):
    out += f'                     (wr_sel == 4\'d{i}) ? S{i}_BRESP :\n'
out += '''                     2'b00;

    assign M_ARREADY = (ar_target == 4'd0) ? S0_ARREADY :
'''
for i in range(1, 13):
    out += f'                       (ar_target == 4\'d{i}) ? S{i}_ARREADY :\n'
out += '''                       err_arready;

    assign M_RVALID = (rd_sel == 4'd0) ? S0_RVALID :
'''
for i in range(1, 13):
    out += f'                      (rd_sel == 4\'d{i}) ? S{i}_RVALID :\n'
out += '''                      err_rvalid;

    assign M_RID = (rd_sel == 4'd0) ? S0_RID :
'''
for i in range(1, 13):
    out += f'                   (rd_sel == 4\'d{i}) ? S{i}_RID :\n'
out += '''                   err_id;

    assign M_RDATA = (rd_sel == 4'd0) ? S0_RDATA :
'''
for i in range(1, 13):
    out += f'                     (rd_sel == 4\'d{i}) ? S{i}_RDATA :\n'
out += '''                     32'h00000000;

    assign M_RRESP = (rd_sel == 4'd0) ? S0_RRESP :
'''
for i in range(1, 13):
    out += f'                     (rd_sel == 4\'d{i}) ? S{i}_RRESP :\n'
out += '''                     2'b11;

    assign M_RLAST = (rd_sel == 4'd0) ? S0_RLAST :
'''
for i in range(1, 13):
    out += f'                     (rd_sel == 4\'d{i}) ? S{i}_RLAST :\n'
out += '''                     1'b1;

endmodule
'''

with open('rtl/axi4_interconnect.v', 'w') as f:
    f.write(out)

