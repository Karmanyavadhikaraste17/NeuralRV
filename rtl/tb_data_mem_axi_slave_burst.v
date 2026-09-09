// -----------------------------------------------------------------------
// tb_data_mem_axi_slave_burst.v
//
// Standalone unit test for data_mem_axi_slave.v's burst engine, driven
// directly (bypassing the CPU, which never issues anything but single
// beats). Proves:
//   1. A 4-beat INCR write burst lands at the correct 4 consecutive
//      addresses, honoring WLAST to terminate.
//   2. A 4-beat INCR read burst reads back exactly what was written,
//      auto-incrementing the read address and asserting RLAST on
//      exactly the final beat (never early, never late).
//   3. A plain single-beat (AWLEN=0/ARLEN=0) transaction still works -
//      the existing CPU access pattern is untouched by this upgrade.
// -----------------------------------------------------------------------
`timescale 1ns/1ps

module tb_data_mem_axi_slave_burst;
    reg clk = 0;
    reg rst_n = 0;
    always #5 clk = ~clk;

    reg  [31:0] S_AWADDR;  reg [7:0] S_AWLEN;  reg S_AWVALID;  wire S_AWREADY;
    reg  [31:0] S_WDATA;   reg        S_WLAST;  reg S_WVALID;   wire S_WREADY;
    wire [1:0]  S_BRESP;   wire       S_BVALID; reg S_BREADY;
    reg  [31:0] S_ARADDR;  reg [7:0] S_ARLEN;  reg S_ARVALID;  wire S_ARREADY;
    wire [31:0] S_RDATA;   wire [1:0] S_RRESP;  wire S_RLAST;  wire S_RVALID;  reg S_RREADY;

    integer errors = 0;

    data_mem_axi_slave #(.DEPTH_WORDS(1024)) dut (
        .clk(clk), .rst_n(rst_n),
        .S_AWADDR(S_AWADDR), .S_AWLEN(S_AWLEN), .S_AWSIZE(3'b010), .S_AWBURST(2'b01),
        .S_AWVALID(S_AWVALID), .S_AWREADY(S_AWREADY),
        .S_WDATA(S_WDATA), .S_WSTRB(4'hF), .S_WLAST(S_WLAST), .S_WVALID(S_WVALID), .S_WREADY(S_WREADY),
        .S_BRESP(S_BRESP), .S_BVALID(S_BVALID), .S_BREADY(S_BREADY),
        .S_ARADDR(S_ARADDR), .S_ARLEN(S_ARLEN), .S_ARSIZE(3'b010), .S_ARBURST(2'b01),
        .S_ARVALID(S_ARVALID), .S_ARREADY(S_ARREADY),
        .S_RDATA(S_RDATA), .S_RRESP(S_RRESP), .S_RLAST(S_RLAST), .S_RVALID(S_RVALID), .S_RREADY(S_RREADY)
    );

    task check;
        input cond;
        input [79*8-1:0] msg;
        begin
            if (!cond) begin
                $display("FAIL: %0s", msg);
                errors = errors + 1;
            end else begin
                $display("  ok: %0s", msg);
            end
        end
    endtask

    // ---- helper: drive one AW+W burst beat, wait for handshake ----
    task automatic aw_beat(input [31:0] addr, input [7:0] len);
        begin
            S_AWADDR  = addr;
            S_AWLEN   = len;
            S_AWVALID = 1'b1;
            @(posedge clk);
            while (!S_AWREADY) @(posedge clk);
            #1 S_AWVALID = 1'b0;
        end
    endtask

    task automatic w_beat(input [31:0] data, input last);
        begin
            S_WDATA  = data;
            S_WLAST  = last;
            S_WVALID = 1'b1;
            @(posedge clk);
            while (!S_WREADY) @(posedge clk);
            #1 S_WVALID = 1'b0;
        end
    endtask

    integer i;
    reg [31:0] readback [0:3];

    initial begin
        S_AWADDR = 0; S_AWLEN = 0; S_AWVALID = 0;
        S_WDATA  = 0; S_WLAST = 0; S_WVALID  = 0;
        S_BREADY = 1;
        S_ARADDR = 0; S_ARLEN = 0; S_ARVALID = 0;
        S_RREADY = 1;

        rst_n = 0;
        repeat (3) @(posedge clk);
        rst_n = 1;
        @(posedge clk);

        // =================================================================
        // TEST 1: 4-beat INCR write burst to addresses 0x40, 0x44, 0x48, 0x4C
        // =================================================================
        $display("---- TEST 1: 4-beat write burst ----");
        aw_beat(32'h0000_0040, 8'd3);   // AWLEN=3 -> 4 beats
        w_beat(32'hAAAA_0000, 1'b0);
        w_beat(32'hAAAA_0001, 1'b0);
        w_beat(32'hAAAA_0002, 1'b0);
        w_beat(32'hAAAA_0003, 1'b1);    // WLAST on the 4th beat

        // wait for BVALID
        while (!S_BVALID) @(posedge clk);
        check(S_BRESP == 2'b00, "write burst BRESP == OKAY");
        @(posedge clk);

        // =================================================================
        // TEST 2: 4-beat INCR read burst from the same 4 addresses
        // =================================================================
        $display("---- TEST 2: 4-beat read burst ----");
        S_ARADDR  = 32'h0000_0040;
        S_ARLEN   = 8'd3;
        S_ARVALID = 1'b1;
        @(posedge clk);
        while (!S_ARREADY) @(posedge clk);
        #1 S_ARVALID = 1'b0;

        for (i = 0; i < 4; i = i + 1) begin
            while (!S_RVALID) @(posedge clk);
            readback[i] = S_RDATA;
            check((i == 3) ? (S_RLAST == 1'b1) : (S_RLAST == 1'b0),
                  (i == 3) ? "RLAST asserted on final (4th) beat" : "RLAST NOT asserted early");
            @(posedge clk);
        end

        check(readback[0] == 32'hAAAA_0000, "beat 0 data matches what was written");
        check(readback[1] == 32'hAAAA_0001, "beat 1 data matches what was written");
        check(readback[2] == 32'hAAAA_0002, "beat 2 data matches what was written");
        check(readback[3] == 32'hAAAA_0003, "beat 3 data matches what was written");

        // =================================================================
        // TEST 3: plain single-beat transaction (AWLEN=0/ARLEN=0) - the
        // exact pattern the CPU's existing master issues - still works.
        // =================================================================
        $display("---- TEST 3: single-beat (regression) ----");
        aw_beat(32'h0000_0100, 8'd0);
        w_beat(32'hDEAD_BEEF, 1'b1);
        while (!S_BVALID) @(posedge clk);
        @(posedge clk);

        S_ARADDR  = 32'h0000_0100;
        S_ARLEN   = 8'd0;
        S_ARVALID = 1'b1;
        @(posedge clk);
        while (!S_ARREADY) @(posedge clk);
        #1 S_ARVALID = 1'b0;
        while (!S_RVALID) @(posedge clk);
        check(S_RDATA == 32'hDEAD_BEEF, "single-beat write-then-read matches");
        check(S_RLAST == 1'b1, "single-beat RLAST asserted (trivially last)");
        @(posedge clk);

        if (errors == 0)
            $display("PASS: all burst engine checks passed");
        else
            $display("FAIL: %0d check(s) failed", errors);

        $finish;
    end
endmodule
