// Testbench: nrv_vmm_axi4 (AXI4 bridge + AXI-Lite VMM) as seen from the SoC
// crossbar. Replays the AXI-Lite transaction script with single-beat AXI4
// transfers at base 0x8000_3000, then runs directed INCR burst tests + ID echo.
`timescale 1ns / 1ps
module tb_axi4;
    localparam integer MAXT = 200000;
    localparam [31:0] BASE = 32'h8000_3000;
    reg clk = 1'b0, rst_n = 1'b0;
    always #5 clk = ~clk;

    reg  [3:0]  awid = 0, arid = 0;
    reg  [31:0] awaddr = 0, wdata = 0, araddr = 0;
    reg  [7:0]  awlen = 0, arlen = 0;
    reg  [3:0]  wstrb = 0;
    reg         awvalid = 0, wvalid = 0, wlast = 0, bready = 0, arvalid = 0, rready = 0;
    wire        awready, wready, bvalid, arready, rvalid, rlast, irq;
    wire [3:0]  bid, rid;
    wire [1:0]  bresp, rresp;
    wire [31:0] rdata;

    nrv_vmm_axi4 #(.ID_WIDTH(4)) dut (
        .clk(clk), .rst_n(rst_n),
        .S_AWID(awid), .S_AWADDR(awaddr), .S_AWLEN(awlen), .S_AWSIZE(3'd2), .S_AWBURST(2'b01),
        .S_AWLOCK(1'b0), .S_AWCACHE(4'd0), .S_AWPROT(3'd0), .S_AWQOS(4'd0), .S_AWVALID(awvalid), .S_AWREADY(awready),
        .S_WDATA(wdata), .S_WSTRB(wstrb), .S_WLAST(wlast), .S_WVALID(wvalid), .S_WREADY(wready),
        .S_BID(bid), .S_BRESP(bresp), .S_BVALID(bvalid), .S_BREADY(bready),
        .S_ARID(arid), .S_ARADDR(araddr), .S_ARLEN(arlen), .S_ARSIZE(3'd2), .S_ARBURST(2'b01),
        .S_ARLOCK(1'b0), .S_ARCACHE(4'd0), .S_ARPROT(3'd0), .S_ARQOS(4'd0), .S_ARVALID(arvalid), .S_ARREADY(arready),
        .S_RID(rid), .S_RDATA(rdata), .S_RRESP(rresp), .S_RLAST(rlast), .S_RVALID(rvalid), .S_RREADY(rready),
        .irq(irq));

    reg [95:0] tr [0:MAXT-1];
    reg [31:0] bdata [0:15];
    integer i, ok, bad, b, timeout, seed;
    reg done_flag;
    reg [31:0] got;

    task wr_burst(input [3:0] id, input [31:0] a, input [7:0] len, input [3:0] s);
        begin
            awid = id; awaddr = a; awlen = len; awvalid = 1;
            @(posedge clk); while (!awready) @(posedge clk);
            @(negedge clk); awvalid = 0;
            for (b = 0; b <= len; b = b + 1) begin
                wdata = bdata[b]; wstrb = s; wlast = (b == len); wvalid = 1;
                @(posedge clk); while (!wready) @(posedge clk);
                @(negedge clk); wvalid = 0;
                if ($random(seed) & 1) @(negedge clk);
            end
            bready = 1;
            @(posedge clk); while (!bvalid) @(posedge clk);
            if (bid !== id || bresp !== 2'b00) begin bad = bad + 1; $display("FAIL axi4 BID/BRESP"); end
            @(negedge clk); bready = 0;
        end
    endtask

    task rd_burst(input [3:0] id, input [31:0] a, input [7:0] len);
        begin
            arid = id; araddr = a; arlen = len; arvalid = 1;
            @(posedge clk); while (!arready) @(posedge clk);
            @(negedge clk); arvalid = 0;
            for (b = 0; b <= len; b = b + 1) begin
                if ($random(seed) & 1) @(negedge clk);
                rready = 1;
                @(posedge clk); while (!rvalid) @(posedge clk);
                bdata[b] = rdata;
                if (rid !== id || rlast !== (b == len)) begin bad = bad + 1; $display("FAIL axi4 RID/RLAST beat %0d", b); end
                @(negedge clk); rready = 0;
            end
        end
    endtask

    initial begin
        $readmemh("axil_vec.hex", tr);
        ok = 0; bad = 0; done_flag = 0; seed = 9;
        repeat (3) @(negedge clk);
        rst_n = 1;
        @(negedge clk);
        i = 0;
        while (!done_flag) begin
            case (tr[i][95:92])
                4'd0: begin bdata[0] = tr[i][63:32]; wr_burst(i[3:0], BASE + {8'd0, tr[i][87:64]}, 8'd0, tr[i][91:88]); end
                4'd1: begin
                    rd_burst(i[3:0], BASE + {8'd0, tr[i][87:64]}, 8'd0);
                    if ((bdata[0] & tr[i][31:0]) !== (tr[i][63:32] & tr[i][31:0])) begin
                        bad = bad + 1;
                        if (bad < 20) $display("FAIL axi4 tr=%0d addr=%h got=%h exp=%h", i, tr[i][87:64], bdata[0], tr[i][63:32]);
                    end else ok = ok + 1;
                end
                4'd2: begin
                    timeout = 0; got = 32'hFFFFFFFF;
                    while (((got & tr[i][31:0]) !== (tr[i][63:32] & tr[i][31:0])) && timeout < 100000) begin
                        rd_burst(4'd5, BASE + {8'd0, tr[i][87:64]}, 8'd0);
                        got = bdata[0];
                        timeout = timeout + 1;
                    end
                    if (timeout >= 100000) begin bad = bad + 1; done_flag = 1; $display("FAIL poll timeout"); end
                end
                4'd4: repeat (tr[i][63:32]) @(negedge clk);
                default: done_flag = 1;
            endcase
            i = i + 1;
        end
        // directed burst test: 16-beat INCR write to XMEM then read back
        for (b = 0; b < 16; b = b + 1) bdata[b] = 32'hA5000000 + b * 32'h01010101;
        wr_burst(4'd7, BASE + 32'h800, 8'd15, 4'hF);
        for (b = 0; b < 16; b = b + 1) bdata[b] = 32'd0;
        rd_burst(4'd9, BASE + 32'h800, 8'd15);
        for (b = 0; b < 16; b = b + 1) begin
            if (bdata[b] !== 32'hA5000000 + b * 32'h01010101) begin bad = bad + 1; $display("FAIL burst beat %0d %h", b, bdata[b]); end
            else ok = ok + 1;
        end
        $display("RESULT tb_axi4: transactions=%0d checks_ok=%0d fails=%0d %s", i, ok, bad, (bad == 0 && ok > 0) ? "PASS" : "FAIL");
        $finish;
    end
endmodule
