`timescale 1ns/1ps

// Test AXI access to NPU local RAM
module tb_axi_ram_test;

    reg clk = 1'b0;
    reg rst_n = 1'b0;
    always #5 clk = ~clk;

    // AXI4 Write Address Channel
    reg [3:0] S_AWID = 0;
    reg [31:0] S_AWADDR = 0;
    reg [7:0] S_AWLEN = 0;
    reg [2:0] S_AWSIZE = 3'b010;  // 4 bytes
    reg [1:0] S_AWBURST = 2'b01;  // INCR
    reg S_AWLOCK = 0;
    reg [3:0] S_AWCACHE = 0;
    reg [2:0] S_AWPROT = 0;
    reg [3:0] S_AWQOS = 0;
    reg S_AWVALID = 0;
    wire S_AWREADY;

    // AXI4 Write Data Channel
    reg [31:0] S_WDATA = 0;
    reg [3:0] S_WSTRB = 4'hF;
    reg S_WLAST = 0;
    reg S_WVALID = 0;
    wire S_WREADY;

    // AXI4 Write Response Channel
    wire [3:0] S_BID;
    wire [1:0] S_BRESP;
    wire S_BVALID;
    reg S_BREADY = 1;

    // AXI4 Read Address Channel
    reg [3:0] S_ARID = 0;
    reg [31:0] S_ARADDR = 0;
    reg [7:0] S_ARLEN = 0;
    reg [2:0] S_ARSIZE = 3'b010;
    reg [1:0] S_ARBURST = 2'b01;
    reg S_ARLOCK = 0;
    reg [3:0] S_ARCACHE = 0;
    reg [2:0] S_ARPROT = 0;
    reg [3:0] S_ARQOS = 0;
    reg S_ARVALID = 0;
    wire S_ARREADY;

    // AXI4 Read Data Channel
    wire [3:0] S_RID;
    wire [31:0] S_RDATA;
    wire [1:0] S_RRESP;
    wire S_RLAST, S_RVALID;
    reg S_RREADY = 1;

    wire irq;

    // DUT
    axi4_npu_slave #(
        .ARRAY_SIZE(4),
        .DATA_WIDTH(8),
        .ACCUM_WIDTH(32),
        .ID_WIDTH(4),
        .CMD_QUEUE_DEPTH(4)
    ) dut (
        .clk(clk),
        .rst_n(rst_n),
        .S_AWID(S_AWID), .S_AWADDR(S_AWADDR), .S_AWLEN(S_AWLEN), .S_AWSIZE(S_AWSIZE),
        .S_AWBURST(S_AWBURST), .S_AWLOCK(S_AWLOCK), .S_AWCACHE(S_AWCACHE),
        .S_AWPROT(S_AWPROT), .S_AWQOS(S_AWQOS), .S_AWVALID(S_AWVALID), .S_AWREADY(S_AWREADY),
        .S_WDATA(S_WDATA), .S_WSTRB(S_WSTRB), .S_WLAST(S_WLAST),
        .S_WVALID(S_WVALID), .S_WREADY(S_WREADY),
        .S_BID(S_BID), .S_BRESP(S_BRESP), .S_BVALID(S_BVALID), .S_BREADY(S_BREADY),
        .S_ARID(S_ARID), .S_ARADDR(S_ARADDR), .S_ARLEN(S_ARLEN), .S_ARSIZE(S_ARSIZE),
        .S_ARBURST(S_ARBURST), .S_ARLOCK(S_ARLOCK), .S_ARCACHE(S_ARCACHE),
        .S_ARPROT(S_ARPROT), .S_ARQOS(S_ARQOS), .S_ARVALID(S_ARVALID), .S_ARREADY(S_ARREADY),
        .S_RID(S_RID), .S_RDATA(S_RDATA), .S_RRESP(S_RRESP), .S_RLAST(S_RLAST),
        .S_RVALID(S_RVALID), .S_RREADY(S_RREADY),
        .irq(irq)
    );

    task axi_write;
        input [31:0] addr;
        input [31:0] data;
        begin
            @(posedge clk);
            S_AWADDR = addr;
            S_AWVALID = 1;
            S_WDATA = data;
            S_WVALID = 1;
            S_WLAST = 1;
            wait(S_AWREADY);
            @(posedge clk);
            S_AWVALID = 0;
            wait(S_WREADY);
            @(posedge clk);
            S_WVALID = 0;
            S_WLAST = 0;
            wait(S_BVALID);
            @(posedge clk);
        end
    endtask

    task axi_read;
        input [31:0] addr;
        output [31:0] data;
        begin
            @(posedge clk);
            S_ARADDR = addr;
            S_ARVALID = 1;
            wait(S_ARREADY);
            @(posedge clk);
            S_ARVALID = 0;
            wait(S_RVALID);
            data = S_RDATA;
            @(posedge clk);
        end
    endtask

    integer i;
    reg [31:0] wdata, rdata;

    initial begin
        $dumpfile("tb_axi_ram_test.vcd");
        $dumpvars(0, tb_axi_ram_test);

        $display("=== AXI RAM Test ===");
        rst_n = 0;
        repeat(10) @(posedge clk);
        rst_n = 1;
        repeat(10) @(posedge clk);

        // Test 1: Write and read back same address with delay
        $display("\n--- Test 1: Basic write/read ---");
        wdata = 32'hA5A5A5A5;
        axi_write(32'h000, wdata);  // Write to RAM address 0
        axi_read(32'h000, rdata);   // Read back
        $display("Wrote 0x%08h, read 0x%08h, %s",
                 wdata, rdata, (rdata == wdata) ? "PASS" : "FAIL");

        // Test 2: Write pattern, read back with delay
        $display("\n--- Test 2: Pattern write/read ---");
        for (i = 0; i < 16; i = i + 1) begin
            wdata = {8'd(i), 8'd(i+1), 8'd(i+2), 8'd(i+3)};
            axi_write(i * 4, wdata);
        end

        for (i = 0; i < 16; i = i + 1) begin
            axi_read(i * 4, rdata);
            wdata = {8'd(i), 8'd(i+1), 8'd(i+2), 8'd(i+3)};
            $display("  Addr %0d: wrote 0x%08h, read 0x%08h, %s",
                     i, wdata, rdata, (rdata == wdata) ? "PASS" : "FAIL");
        end

        // Test 3: Verify control registers still work
        $display("\n--- Test 3: Control registers ---");
        axi_write(32'h800, 32'h0000000F);  // Write some bits
        axi_read(32'h800, rdata);
        $display("Ctrl write 0x0000000F, read 0x%08h (should be 0 due to auto-clear)", rdata);

        axi_read(32'h804, rdata);  // Status register
        $display("Status register: 0x%08h", rdata);

        $display("\n=== Test Complete ===");
        repeat(20) @(posedge clk);
        $finish;
    end

endmodule