// -----------------------------------------------------------------------------
// axi_master_tasks.vh -- race-free single-beat / burst AXI4 master tasks.
// `include inside a testbench module that declares clk and S_* signals
// (S_AWVALID, S_AWADDR, ... as regs; S_AWREADY, ... as wires).
// Drives with non-blocking assignments and samples handshakes right after
// @(posedge clk), i.e. on the values the DUT saw at that edge.
// -----------------------------------------------------------------------------
integer axi_timeout_cycles = 20000;

task axi_write(input [31:0] addr, input [31:0] data);
    reg aw_ok, w_ok; integer t;
    begin
        S_AWADDR <= addr; S_AWLEN <= 8'd0; S_AWBURST <= 2'b01; S_AWVALID <= 1'b1;
        S_WDATA <= data; S_WSTRB <= 4'hF; S_WLAST <= 1'b1; S_WVALID <= 1'b1;
        aw_ok = 0; w_ok = 0; t = 0;
        while (!(aw_ok && w_ok)) begin
            @(posedge clk); t = t + 1;
            if (S_AWVALID && S_AWREADY) begin aw_ok = 1; S_AWVALID <= 1'b0; end
            if (S_WVALID && S_WREADY)   begin w_ok = 1;  S_WVALID <= 1'b0; S_WLAST <= 1'b0; end
            if (t > axi_timeout_cycles) begin $display("TEST FAILED: axi_write timeout @%h", addr); $finish; end
        end
        S_BREADY <= 1'b1;
        @(posedge clk);
        while (!(S_BVALID && S_BREADY)) begin
            @(posedge clk); t = t + 1;
            if (t > axi_timeout_cycles) begin $display("TEST FAILED: axi_write B timeout @%h", addr); $finish; end
        end
        S_BREADY <= 1'b0;
    end
endtask

task axi_read(input [31:0] addr, output [31:0] data);
    integer t;
    begin
        S_ARADDR <= addr; S_ARLEN <= 8'd0; S_ARBURST <= 2'b01; S_ARVALID <= 1'b1;
        t = 0;
        @(posedge clk);
        while (!(S_ARVALID && S_ARREADY)) begin
            @(posedge clk); t = t + 1;
            if (t > axi_timeout_cycles) begin $display("TEST FAILED: axi_read AR timeout @%h", addr); $finish; end
        end
        S_ARVALID <= 1'b0;
        S_RREADY <= 1'b1;
        @(posedge clk);
        while (!(S_RVALID && S_RREADY)) begin
            @(posedge clk); t = t + 1;
            if (t > axi_timeout_cycles) begin $display("TEST FAILED: axi_read R timeout @%h", addr); $finish; end
        end
        data = S_RDATA;
        if (!S_RLAST) begin $display("TEST FAILED: single-beat read without RLAST @%h", addr); $finish; end
        S_RREADY <= 1'b0;
    end
endtask

// INCR burst write of n beats taken from axi_burst_buf[0..n-1]
reg [31:0] axi_burst_buf [0:255];
task axi_write_burst(input [31:0] addr, input integer n);
    integer i, t;
    begin
        S_AWADDR <= addr; S_AWLEN <= n - 1; S_AWBURST <= 2'b01; S_AWVALID <= 1'b1;
        t = 0;
        @(posedge clk);
        while (!(S_AWVALID && S_AWREADY)) begin @(posedge clk); t = t + 1; end
        S_AWVALID <= 1'b0;
        for (i = 0; i < n; i = i + 1) begin
            S_WDATA <= axi_burst_buf[i]; S_WSTRB <= 4'hF; S_WLAST <= (i == n - 1); S_WVALID <= 1'b1;
            @(posedge clk);
            while (!(S_WVALID && S_WREADY)) begin @(posedge clk); t = t + 1;
                if (t > axi_timeout_cycles) begin $display("TEST FAILED: burst W timeout"); $finish; end end
        end
        S_WVALID <= 1'b0; S_WLAST <= 1'b0;
        S_BREADY <= 1'b1;
        @(posedge clk);
        while (!(S_BVALID && S_BREADY)) @(posedge clk);
        S_BREADY <= 1'b0;
    end
endtask

// INCR burst read of n beats into axi_burst_buf[0..n-1]
task axi_read_burst(input [31:0] addr, input integer n);
    integer i, t;
    begin
        S_ARADDR <= addr; S_ARLEN <= n - 1; S_ARBURST <= 2'b01; S_ARVALID <= 1'b1;
        @(posedge clk);
        while (!(S_ARVALID && S_ARREADY)) @(posedge clk);
        S_ARVALID <= 1'b0;
        S_RREADY <= 1'b1;
        i = 0; t = 0;
        while (i < n) begin
            @(posedge clk); t = t + 1;
            if (S_RVALID && S_RREADY) begin
                axi_burst_buf[i] = S_RDATA;
                if ((i == n - 1) != S_RLAST) begin $display("TEST FAILED: RLAST on beat %0d", i); $finish; end
                i = i + 1;
            end
            if (t > axi_timeout_cycles) begin $display("TEST FAILED: burst R timeout"); $finish; end
        end
        S_RREADY <= 1'b0;
    end
endtask
