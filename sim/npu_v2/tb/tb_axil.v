// Self-checking testbench for nrv_vmm_axil (AXI4-Lite transaction script)
`timescale 1ns / 1ps
module tb_axil;
    parameter integer N = 4;
    parameter integer MAXOUT = 16;
    parameter integer PIPE_RECOMB = 1;
    parameter integer COUNTERS = 1;
    parameter integer DP_RESET = 0;
    parameter integer WMEM_BYTES = 1024;
    localparam integer MAXT = 200000;
    reg clk = 1'b0, rst_n = 1'b0;
    always #5 clk = ~clk;

    reg  [31:0] awaddr = 0, wdata = 0, araddr = 0;
    reg  [3:0]  wstrb = 0;
    reg         awvalid = 0, wvalid = 0, bready = 0, arvalid = 0, rready = 0;
    wire        awready, wready, bvalid, arready, rvalid, irq;
    wire [1:0]  bresp, rresp;
    wire [31:0] rdata;

    reg  [15:0] energy_level_in = 16'd0;
    nrv_vmm_axil #(.N(N), .MAXOUT(MAXOUT), .PIPE_RECOMB(PIPE_RECOMB), .COUNTERS(COUNTERS), .DP_RESET(DP_RESET), .WMEM_BYTES(WMEM_BYTES)) dut (
        .clk(clk), .rst_n(rst_n),
        .s_axil_awaddr(awaddr), .s_axil_awvalid(awvalid), .s_axil_awready(awready),
        .s_axil_wdata(wdata), .s_axil_wstrb(wstrb), .s_axil_wvalid(wvalid), .s_axil_wready(wready),
        .s_axil_bresp(bresp), .s_axil_bvalid(bvalid), .s_axil_bready(bready),
        .s_axil_araddr(araddr), .s_axil_arvalid(arvalid), .s_axil_arready(arready),
        .s_axil_rdata(rdata), .s_axil_rresp(rresp), .s_axil_rvalid(rvalid), .s_axil_rready(rready),
        .irq(irq), .energy_level_in(energy_level_in));

    reg [95:0] tr [0:MAXT-1];
    integer i, ok, bad, seed, k, timeout;
    reg done_flag, aw_done, w_done;
    reg [31:0] got;

    task axi_write(input [31:0] a, input [31:0] d, input [3:0] s);
        begin
            awaddr = a; wdata = d; wstrb = s;
            aw_done = 0; w_done = 0;
            // independent random AW / W valid timing
            k = $random(seed) & 3; repeat (k) @(negedge clk);
            awvalid = 1;
            if ($random(seed) & 1) wvalid = 1;
            while (!(aw_done && w_done)) begin
                if (!wvalid && ($random(seed) & 1)) wvalid = 1;
                @(posedge clk);
                if (awvalid && awready) aw_done = 1;
                if (wvalid && wready) w_done = 1;
                @(negedge clk);
                if (aw_done) awvalid = 0;
                if (w_done) wvalid = 0;
            end
            k = $random(seed) & 1; repeat (k) @(negedge clk);
            bready = 1;
            @(posedge clk); while (!bvalid) @(posedge clk);
            @(negedge clk); bready = 0;
        end
    endtask

    task axi_read(input [31:0] a, output [31:0] d);
        begin
            araddr = a;
            k = $random(seed) & 1; repeat (k) @(negedge clk);
            arvalid = 1;
            @(posedge clk); while (!arready) @(posedge clk);
            @(negedge clk); arvalid = 0;
            k = $random(seed) & 3; repeat (k) @(negedge clk);
            rready = 1;
            @(posedge clk); while (!rvalid) @(posedge clk);
            d = rdata;
            @(negedge clk); rready = 0;
        end
    endtask

    initial begin
        $readmemh("axil_vec.hex", tr);
        ok = 0; bad = 0; seed = 11; done_flag = 0;
        repeat (3) @(negedge clk);
        rst_n = 1;
        @(negedge clk);
        i = 0;
        while (!done_flag) begin
            case (tr[i][95:92])
                4'd0: axi_write({8'd0, tr[i][87:64]}, tr[i][63:32], tr[i][91:88]);
                4'd1: begin
                    axi_read({8'd0, tr[i][87:64]}, got);
                    if (tr[i][31:0] == 32'd0) $display("INFO read addr=%h data=%0d", tr[i][87:64], got);
                    if ((got & tr[i][31:0]) !== (tr[i][63:32] & tr[i][31:0])) begin
                        bad = bad + 1;
                        if (bad < 20) $display("FAIL axil tr=%0d addr=%h got=%h exp=%h", i, tr[i][87:64], got, tr[i][63:32]);
                    end else ok = ok + 1;
                end
                4'd2: begin
                    timeout = 0;
                    got = 32'hFFFFFFFF;
                    while (((got & tr[i][31:0]) !== (tr[i][63:32] & tr[i][31:0])) && timeout < 100000) begin
                        axi_read({8'd0, tr[i][87:64]}, got);
                        timeout = timeout + 1;
                    end
                    if (timeout >= 100000) begin bad = bad + 1; $display("FAIL axil poll timeout tr=%0d", i); done_flag = 1; end
                    // irq must follow STATUS.done & CTRL.irq_en (checked against design state)
                    if (irq !== (dut.st_done & dut.c_irqen)) begin bad = bad + 1; $display("FAIL irq"); end
                end
                4'd4: repeat (tr[i][63:32]) @(negedge clk);
                4'd5: energy_level_in = tr[i][47:32];
                default: done_flag = 1;
            endcase
            i = i + 1;
        end
        $display("RESULT tb_axil N=%0d MAXOUT=%0d PIPE=%0d CNT=%0d: transactions=%0d read_checks_ok=%0d fails=%0d %s", N, MAXOUT, PIPE_RECOMB, COUNTERS, i, ok, bad,
                 (bad == 0 && ok > 0) ? "PASS" : "FAIL");
        $finish;
    end
endmodule
