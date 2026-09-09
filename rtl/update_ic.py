import re

with open('c:/recent project/recent project/Pipeline/riscv_soc/rtl/axi4_interconnect.v', 'r') as f:
    code = f.read()

# Add Slave 5 ports
port_str = """
    // Slave 5 (7-Segment)
    output wire [ID_WIDTH-1:0] S5_AWID, output wire [31:0] S5_AWADDR, output wire [7:0] S5_AWLEN, output wire [2:0] S5_AWSIZE, output wire [1:0] S5_AWBURST, output wire S5_AWLOCK, output wire [3:0] S5_AWCACHE, output wire [2:0] S5_AWPROT, output wire [3:0] S5_AWQOS, output wire S5_AWVALID, input wire S5_AWREADY,
    output wire [31:0] S5_WDATA, output wire [3:0] S5_WSTRB, output wire S5_WLAST, output wire S5_WVALID, input wire S5_WREADY,
    input wire [ID_WIDTH-1:0] S5_BID, input wire [1:0] S5_BRESP, input wire S5_BVALID, output wire S5_BREADY,
    output wire [ID_WIDTH-1:0] S5_ARID, output wire [31:0] S5_ARADDR, output wire [7:0] S5_ARLEN, output wire [2:0] S5_ARSIZE, output wire [1:0] S5_ARBURST, output wire S5_ARLOCK, output wire [3:0] S5_ARCACHE, output wire [2:0] S5_ARPROT, output wire [3:0] S5_ARQOS, output wire S5_ARVALID, input wire S5_ARREADY,
    input wire [ID_WIDTH-1:0] S5_RID, input wire [31:0] S5_RDATA, input wire [1:0] S5_RRESP, input wire S5_RLAST, input wire S5_RVALID, output wire S5_RREADY
);"""
code = code.replace(");", port_str, 1)

# Update decode_addr
decode_old = """    function [2:0] decode_addr(input [31:0] addr);
    begin
        if (addr[31] == 1'b0) decode_addr = 3'd0;
        else if (addr[31] == 1'b1 && addr[15:12] == 4'h0) decode_addr = 3'd1;
        else if (addr[31] == 1'b1 && addr[15:12] == 4'h1) decode_addr = 3'd2;
        else if (addr[31] == 1'b1 && addr[15:12] == 4'h2) decode_addr = 3'd3;
        else if (addr[31] == 1'b1 && addr[15:12] == 4'h3) decode_addr = 3'd4;
        else decode_addr = 3'd5; // DECERR
    end
    endfunction"""

decode_new = """    function [2:0] decode_addr(input [31:0] addr);
    begin
        if (addr[31] == 1'b0) decode_addr = 3'd0;
        else if (addr[31] == 1'b1 && addr[15:12] == 4'h0) decode_addr = 3'd1;
        else if (addr[31] == 1'b1 && addr[15:12] == 4'h1) decode_addr = 3'd2;
        else if (addr[31] == 1'b1 && addr[15:12] == 4'h2) decode_addr = 3'd3;
        else if (addr[31] == 1'b1 && addr[15:12] == 4'h3) decode_addr = 3'd4;
        else if (addr[31] == 1'b1 && addr[15:12] == 4'h4) decode_addr = 3'd5;
        else decode_addr = 3'd6; // DECERR
    end
    endfunction"""
code = code.replace(decode_old, decode_new)

code = code.replace("3'd5", "3'd6")
# Need to restore 3'd5 for the things that use 3'd5 as S5
code = code.replace("decode_addr = 3'd6;", "decode_addr = 3'd5;\n        else decode_addr = 3'd6; // DECERR")

code = code.replace("M_AWREADY = (aw_target == 3'd0) ? S0_AWREADY :", "M_AWREADY = (aw_target == 3'd0) ? S0_AWREADY :\n                    (aw_target == 3'd5) ? S5_AWREADY :")
code = code.replace("M_WREADY  = (wr_sel == 3'd0) ? S0_WREADY :", "M_WREADY  = (wr_sel == 3'd0) ? S0_WREADY :\n                    (wr_sel == 3'd5) ? S5_WREADY :")
code = code.replace("M_BID     = (wr_sel == 3'd0) ? S0_BID :", "M_BID     = (wr_sel == 3'd0) ? S0_BID :\n                    (wr_sel == 3'd5) ? S5_BID :")
code = code.replace("M_BRESP   = (wr_sel == 3'd0) ? S0_BRESP :", "M_BRESP   = (wr_sel == 3'd0) ? S0_BRESP :\n                    (wr_sel == 3'd5) ? S5_BRESP :")
code = code.replace("M_BVALID  = (wr_sel == 3'd0) ? S0_BVALID :", "M_BVALID  = (wr_sel == 3'd0) ? S0_BVALID :\n                    (wr_sel == 3'd5) ? S5_BVALID :")

code = code.replace("M_ARREADY = (ar_target == 3'd0) ? S0_ARREADY :", "M_ARREADY = (ar_target == 3'd0) ? S0_ARREADY :\n                    (ar_target == 3'd5) ? S5_ARREADY :")
code = code.replace("M_RID     = (rd_sel == 3'd0) ? S0_RID :", "M_RID     = (rd_sel == 3'd0) ? S0_RID :\n                    (rd_sel == 3'd5) ? S5_RID :")
code = code.replace("M_RDATA   = (rd_sel == 3'd0) ? S0_RDATA :", "M_RDATA   = (rd_sel == 3'd0) ? S0_RDATA :\n                    (rd_sel == 3'd5) ? S5_RDATA :")
code = code.replace("M_RRESP   = (rd_sel == 3'd0) ? S0_RRESP :", "M_RRESP   = (rd_sel == 3'd0) ? S0_RRESP :\n                    (rd_sel == 3'd5) ? S5_RRESP :")
code = code.replace("M_RLAST   = (rd_sel == 3'd0) ? S0_RLAST :", "M_RLAST   = (rd_sel == 3'd0) ? S0_RLAST :\n                    (rd_sel == 3'd5) ? S5_RLAST :")
code = code.replace("M_RVALID  = (rd_sel == 3'd0) ? S0_RVALID :", "M_RVALID  = (rd_sel == 3'd0) ? S0_RVALID :\n                    (rd_sel == 3'd5) ? S5_RVALID :")

assign_str = """
    // Slave 5 Output Assigns
    assign S5_AWID = M_AWID; assign S5_AWADDR = M_AWADDR; assign S5_AWLEN = M_AWLEN; assign S5_AWSIZE = M_AWSIZE; assign S5_AWBURST = M_AWBURST;
    assign S5_AWLOCK = M_AWLOCK; assign S5_AWCACHE = M_AWCACHE; assign S5_AWPROT = M_AWPROT; assign S5_AWQOS = M_AWQOS;
    assign S5_AWVALID = (aw_target == 3'd5) ? M_AWVALID : 1'b0;
    assign S5_WDATA = M_WDATA; assign S5_WSTRB = M_WSTRB; assign S5_WLAST = M_WLAST;
    assign S5_WVALID = (wr_sel == 3'd5) ? M_WVALID : 1'b0;
    assign S5_BREADY = (wr_sel == 3'd5) ? M_BREADY : 1'b0;
    
    assign S5_ARID = M_ARID; assign S5_ARADDR = M_ARADDR; assign S5_ARLEN = M_ARLEN; assign S5_ARSIZE = M_ARSIZE; assign S5_ARBURST = M_ARBURST;
    assign S5_ARLOCK = M_ARLOCK; assign S5_ARCACHE = M_ARCACHE; assign S5_ARPROT = M_ARPROT; assign S5_ARQOS = M_ARQOS;
    assign S5_ARVALID = (ar_target == 3'd5) ? M_ARVALID : 1'b0;
    assign S5_RREADY = (rd_sel == 3'd5) ? M_RREADY : 1'b0;
"""
code = code.replace("// Error responses", assign_str + "\n    // Error responses")

with open('c:/recent project/recent project/Pipeline/riscv_soc/rtl/axi4_interconnect.v', 'w') as f:
    f.write(code)
print("Done")
