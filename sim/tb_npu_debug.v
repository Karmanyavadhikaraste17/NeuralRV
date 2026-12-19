`timescale 1ns/1ps
// tb_npu_debug -- one traced NPU operation (rewritten Dec 2026, self-checking).
// Prints the engine FSM every cycle of the operation; useful as a waveform
// starting point (+define+DUMP to write tb_npu_debug.vcd).
module tb_npu_debug;
    reg clk = 1'b0, rst_n = 1'b0;
    always #5 clk = ~clk;
    reg  [3:0]  S_AWID = 0;  reg [31:0] S_AWADDR = 0; reg [7:0] S_AWLEN = 0; reg [1:0] S_AWBURST = 1;
    reg         S_AWVALID = 0; wire S_AWREADY;
    reg  [31:0] S_WDATA = 0; reg [3:0] S_WSTRB = 4'hF; reg S_WLAST = 0; reg S_WVALID = 0; wire S_WREADY;
    wire [3:0]  S_BID; wire [1:0] S_BRESP; wire S_BVALID; reg S_BREADY = 0;
    reg  [3:0]  S_ARID = 0;  reg [31:0] S_ARADDR = 0; reg [7:0] S_ARLEN = 0; reg [1:0] S_ARBURST = 1;
    reg         S_ARVALID = 0; wire S_ARREADY;
    wire [3:0]  S_RID; wire [31:0] S_RDATA; wire [1:0] S_RRESP; wire S_RLAST, S_RVALID; reg S_RREADY = 0;
    wire irq;

    axi4_npu_slave #(.ARRAY_SIZE(4), .DATA_WIDTH(8), .ACCUM_WIDTH(32), .ID_WIDTH(4), .CMD_QUEUE_DEPTH(4)) dut (
        .clk(clk), .rst_n(rst_n),
        .S_AWID(S_AWID), .S_AWADDR(S_AWADDR), .S_AWLEN(S_AWLEN), .S_AWSIZE(3'b010), .S_AWBURST(S_AWBURST),
        .S_AWLOCK(1'b0), .S_AWCACHE(4'd0), .S_AWPROT(3'd0), .S_AWQOS(4'd0), .S_AWVALID(S_AWVALID), .S_AWREADY(S_AWREADY),
        .S_WDATA(S_WDATA), .S_WSTRB(S_WSTRB), .S_WLAST(S_WLAST), .S_WVALID(S_WVALID), .S_WREADY(S_WREADY),
        .S_BID(S_BID), .S_BRESP(S_BRESP), .S_BVALID(S_BVALID), .S_BREADY(S_BREADY),
        .S_ARID(S_ARID), .S_ARADDR(S_ARADDR), .S_ARLEN(S_ARLEN), .S_ARSIZE(3'b010), .S_ARBURST(S_ARBURST),
        .S_ARLOCK(1'b0), .S_ARCACHE(4'd0), .S_ARPROT(3'd0), .S_ARQOS(4'd0), .S_ARVALID(S_ARVALID), .S_ARREADY(S_ARREADY),
        .S_RID(S_RID), .S_RDATA(S_RDATA), .S_RRESP(S_RRESP), .S_RLAST(S_RLAST), .S_RVALID(S_RVALID), .S_RREADY(S_RREADY),
        .irq(irq));

    `include "axi_master_tasks.vh"

    integer i, errors = 0, cyc = 0, t_start = 0;
    reg [31:0] v;
    reg trace = 0;
    always @(posedge clk) begin
        cyc = cyc + 1;
        if (trace) $display("  cyc %0d: e_state=%0d item=%0d arr_en=%b arr_valid=%b irq=%b",
                            cyc - t_start, dut.e_state, dut.item, dut.arr_enable, dut.arr_valid, irq);
    end

    initial begin
`ifdef DUMP
        $dumpfile("tb_npu_debug.vcd"); $dumpvars(0, tb_npu_debug);
`endif
        repeat (5) @(posedge clk); rst_n <= 1; repeat (5) @(posedge clk);
        // W = [[1,2,3,4],[0,0,0,1],[-1,-1,-1,-1],[2,0,-2,0]], x = [1,2,3,4], bias = [10,20,30,40]
        axi_write(32'h000, 32'h04030201);
        axi_write(32'h004, 32'h01000000);
        axi_write(32'h008, 32'hFFFFFFFF);
        axi_write(32'h00C, 32'h00FE0002);
        axi_write(32'h010, 32'h04030201);
        for (i = 0; i < 4; i = i + 1) axi_write(32'h014 + 4*i, 10 * (i + 1));
        t_start = cyc; trace = 1;
        axi_write(32'h800, 32'h5);               // start, buffer A, bias
        @(posedge irq); @(posedge clk); trace = 0;
        $display("command latency (CTRL write issue -> irq) = %0d cycles", cyc - t_start);
        // expected: 30+10=40, 4+20=24, -10+30=20, (2-6)+40=36
        axi_read(32'h024, v); if (v !== 40) errors = errors + 1; $display("out0=%0d (40)", $signed(v));
        axi_read(32'h028, v); if (v !== 24) errors = errors + 1; $display("out1=%0d (24)", $signed(v));
        axi_read(32'h02C, v); if (v !== 20) errors = errors + 1; $display("out2=%0d (20)", $signed(v));
        axi_read(32'h030, v); if (v !== 36) errors = errors + 1; $display("out3=%0d (36)", $signed(v));
        if (errors == 0) $display("TEST PASSED"); else $display("TEST FAILED: %0d errors", errors);
        $finish;
    end
    initial begin #200000; $display("TEST FAILED: timeout"); $finish; end
endmodule
