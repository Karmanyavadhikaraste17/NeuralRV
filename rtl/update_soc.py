import re

with open('c:/recent project/recent project/Pipeline/riscv_soc/rtl/soc_top_pipeline.v', 'r') as f:
    code = f.read()

s4_wires = '''    wire [ID_WIDTH-1:0] S4_AWID;  wire [31:0] S4_AWADDR; wire [7:0] S4_AWLEN; wire [2:0] S4_AWSIZE; wire [1:0] S4_AWBURST;
    wire S4_AWLOCK; wire [3:0] S4_AWCACHE; wire [2:0] S4_AWPROT; wire [3:0] S4_AWQOS;
    wire S4_AWVALID, S4_AWREADY;
    wire [31:0] S4_WDATA; wire [3:0] S4_WSTRB; wire S4_WLAST, S4_WVALID, S4_WREADY;
    wire [ID_WIDTH-1:0] S4_BID;  wire [1:0] S4_BRESP; wire S4_BVALID, S4_BREADY;
    wire [ID_WIDTH-1:0] S4_ARID;  wire [31:0] S4_ARADDR; wire [7:0] S4_ARLEN; wire [2:0] S4_ARSIZE; wire [1:0] S4_ARBURST;
    wire S4_ARLOCK; wire [3:0] S4_ARCACHE; wire [2:0] S4_ARPROT; wire [3:0] S4_ARQOS;
    wire S4_ARVALID, S4_ARREADY;
    wire [ID_WIDTH-1:0] S4_RID;  wire [31:0] S4_RDATA; wire [1:0] S4_RRESP; wire S4_RLAST, S4_RVALID, S4_RREADY;'''

s5_wires = '''
    // S5: 7-Segment Display
    wire [ID_WIDTH-1:0] S5_AWID;  wire [31:0] S5_AWADDR; wire [7:0] S5_AWLEN; wire [2:0] S5_AWSIZE; wire [1:0] S5_AWBURST;
    wire S5_AWLOCK; wire [3:0] S5_AWCACHE; wire [2:0] S5_AWPROT; wire [3:0] S5_AWQOS;
    wire S5_AWVALID, S5_AWREADY;
    wire [31:0] S5_WDATA; wire [3:0] S5_WSTRB; wire S5_WLAST, S5_WVALID, S5_WREADY;
    wire [ID_WIDTH-1:0] S5_BID;  wire [1:0] S5_BRESP; wire S5_BVALID, S5_BREADY;
    wire [ID_WIDTH-1:0] S5_ARID;  wire [31:0] S5_ARADDR; wire [7:0] S5_ARLEN; wire [2:0] S5_ARSIZE; wire [1:0] S5_ARBURST;
    wire S5_ARLOCK; wire [3:0] S5_ARCACHE; wire [2:0] S5_ARPROT; wire [3:0] S5_ARQOS;
    wire S5_ARVALID, S5_ARREADY;
    wire [ID_WIDTH-1:0] S5_RID;  wire [31:0] S5_RDATA; wire [1:0] S5_RRESP; wire S5_RLAST, S5_RVALID, S5_RREADY;
'''
code = code.replace(s4_wires, s4_wires + s5_wires)

u_ic_s4 = '''        // S4: NPU
        .S4_AWID(S4_AWID), .S4_AWADDR(S4_AWADDR), .S4_AWLEN(S4_AWLEN), .S4_AWSIZE(S4_AWSIZE), .S4_AWBURST(S4_AWBURST),
        .S4_AWLOCK(S4_AWLOCK), .S4_AWCACHE(S4_AWCACHE), .S4_AWPROT(S4_AWPROT), .S4_AWQOS(S4_AWQOS),
        .S4_AWVALID(S4_AWVALID), .S4_AWREADY(S4_AWREADY),
        .S4_WDATA(S4_WDATA), .S4_WSTRB(S4_WSTRB), .S4_WLAST(S4_WLAST), .S4_WVALID(S4_WVALID), .S4_WREADY(S4_WREADY),
        .S4_BID(S4_BID), .S4_BRESP(S4_BRESP), .S4_BVALID(S4_BVALID), .S4_BREADY(S4_BREADY),
        .S4_ARID(S4_ARID), .S4_ARADDR(S4_ARADDR), .S4_ARLEN(S4_ARLEN), .S4_ARSIZE(S4_ARSIZE), .S4_ARBURST(S4_ARBURST),
        .S4_ARLOCK(S4_ARLOCK), .S4_ARCACHE(S4_ARCACHE), .S4_ARPROT(S4_ARPROT), .S4_ARQOS(S4_ARQOS),
        .S4_ARVALID(S4_ARVALID), .S4_ARREADY(S4_ARREADY),
        .S4_RID(S4_RID), .S4_RDATA(S4_RDATA), .S4_RRESP(S4_RRESP), .S4_RLAST(S4_RLAST), .S4_RVALID(S4_RVALID), .S4_RREADY(S4_RREADY)'''

u_ic_s5 = ''',
        // S5: 7-Segment Display
        .S5_AWID(S5_AWID), .S5_AWADDR(S5_AWADDR), .S5_AWLEN(S5_AWLEN), .S5_AWSIZE(S5_AWSIZE), .S5_AWBURST(S5_AWBURST),
        .S5_AWLOCK(S5_AWLOCK), .S5_AWCACHE(S5_AWCACHE), .S5_AWPROT(S5_AWPROT), .S5_AWQOS(S5_AWQOS),
        .S5_AWVALID(S5_AWVALID), .S5_AWREADY(S5_AWREADY),
        .S5_WDATA(S5_WDATA), .S5_WSTRB(S5_WSTRB), .S5_WLAST(S5_WLAST), .S5_WVALID(S5_WVALID), .S5_WREADY(S5_WREADY),
        .S5_BID(S5_BID), .S5_BRESP(S5_BRESP), .S5_BVALID(S5_BVALID), .S5_BREADY(S5_BREADY),
        .S5_ARID(S5_ARID), .S5_ARADDR(S5_ARADDR), .S5_ARLEN(S5_ARLEN), .S5_ARSIZE(S5_ARSIZE), .S5_ARBURST(S5_ARBURST),
        .S5_ARLOCK(S5_ARLOCK), .S5_ARCACHE(S5_ARCACHE), .S5_ARPROT(S5_ARPROT), .S5_ARQOS(S5_ARQOS),
        .S5_ARVALID(S5_ARVALID), .S5_ARREADY(S5_ARREADY),
        .S5_RID(S5_RID), .S5_RDATA(S5_RDATA), .S5_RRESP(S5_RRESP), .S5_RLAST(S5_RLAST), .S5_RVALID(S5_RVALID), .S5_RREADY(S5_RREADY)'''

code = code.replace(u_ic_s4, u_ic_s4 + u_ic_s5)

npu_inst = '''    axi4_npu_slave #(.ID_WIDTH(ID_WIDTH)) u_npu (
        .clk(clk), .rst_n(rst_n),
        .S_AWID(S4_AWID), .S_AWADDR(S4_AWADDR), .S_AWLEN(S4_AWLEN), .S_AWSIZE(S4_AWSIZE), .S4_AWBURST(S4_AWBURST),
        .S_AWLOCK(S4_AWLOCK), .S_AWCACHE(S4_AWCACHE), .S_AWPROT(S4_AWPROT), .S4_AWQOS(S4_AWQOS),
        .S_AWVALID(S4_AWVALID), .S4_AWREADY(S4_AWREADY),
        .S_WDATA(S4_WDATA), .S_WSTRB(S4_WSTRB), .S_WLAST(S4_WLAST), .S_WVALID(S4_WVALID), .S_WREADY(S4_WREADY),
        .S_BID(S4_BID), .S_BRESP(S4_BRESP), .S_BVALID(S4_BVALID), .S4_BREADY(S4_BREADY),
        .S_ARID(S4_ARID), .S4_ARADDR(S4_ARADDR), .S4_ARLEN(S4_ARLEN), .S4_ARSIZE(S4_ARSIZE), .S4_ARBURST(S4_ARBURST),
        .S_ARLOCK(S4_ARLOCK), .S4_ARCACHE(S4_ARCACHE), .S4_ARPROT(S4_ARPROT), .S4_ARQOS(S4_ARQOS),
        .S_ARVALID(S4_ARVALID), .S4_ARREADY(S4_ARREADY),
        .S_RID(S4_RID), .S_RDATA(S4_RDATA), .S_RRESP(S4_RRESP), .S_RLAST(S4_RLAST), .S4_RVALID(S4_RVALID), .S4_RREADY(S4_RREADY),
        .npu_irq(npu_irq)
    );'''

seg7_inst = '''
    // =================================================================
    // S5: 7-Segment Display Controller
    // =================================================================
    axi4_seg7_slave #(.ID_WIDTH(ID_WIDTH)) u_seg7 (
        .clk(clk), .rst_n(rst_n),
        .S_AWID(S5_AWID), .S_AWADDR(S5_AWADDR), .S_AWLEN(S5_AWLEN), .S5_AWSIZE(S5_AWSIZE), .S5_AWBURST(S5_AWBURST),
        .S_AWLOCK(S5_AWLOCK), .S5_AWCACHE(S5_AWCACHE), .S5_AWPROT(S5_AWPROT), .S5_AWQOS(S5_AWQOS),
        .S_AWVALID(S5_AWVALID), .S5_AWREADY(S5_AWREADY),
        .S_WDATA(S5_WDATA), .S5_WSTRB(S5_WSTRB), .S5_WLAST(S5_WLAST), .S5_WVALID(S5_WVALID), .S5_WREADY(S5_WREADY),
        .S_BID(S5_BID), .S5_BRESP(S5_BRESP), .S5_BVALID(S5_BVALID), .S5_BREADY(S5_BREADY),
        .S_ARID(S5_ARID), .S5_ARADDR(S5_ARADDR), .S5_ARLEN(S5_ARLEN), .S5_ARSIZE(S5_ARSIZE), .S5_ARBURST(S5_ARBURST),
        .S_ARLOCK(S5_ARLOCK), .S5_ARCACHE(S5_ARCACHE), .S5_ARPROT(S5_ARPROT), .S5_ARQOS(S5_ARQOS),
        .S_ARVALID(S5_ARVALID), .S5_ARREADY(S5_ARREADY),
        .S_RID(S5_RID), .S_RDATA(S5_RDATA), .S_RRESP(S5_RRESP), .S5_RLAST(S5_RLAST), .S5_RVALID(S5_RVALID), .S5_RREADY(S5_RREADY),
        .hex0(hex0), .hex1(hex1), .hex2(hex2), .hex3(hex3),
        .hex4(hex4), .hex5(hex5), .hex6(hex6), .hex7(hex7)
    );
'''
code = code.replace(npu_inst, npu_inst + seg7_inst)

with open('c:/recent project/recent project/Pipeline/riscv_soc/rtl/soc_top_pipeline.v', 'w') as f:
    f.write(code)
print("Done")
