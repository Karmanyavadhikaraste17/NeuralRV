`timescale 1ns/1ps
// =============================================================================
// tb_axi4_dma_regs -- self-checking test for axi4_dma (rewritten Dec 2026)
//   T1 register write/read-back (SRC, DST, LENGTH, CONFIG, strides, rows)
//   T2 MMIO-started 1-D copy of 16 words through an AXI memory model, DONE+irq
//   T3 2-D copy: 3 rows x 4 words with source/destination strides
//   T4 custom-instruction start (ctrl_start_override pulse) incl. irq
//      (checks the AxLEN-from-latched-config and irq-latch fixes)
// =============================================================================
module tb_axi4_dma_regs;
    reg clk = 0, rst_n = 0;
    always #5 clk = ~clk;

    // ---- config slave port (driven by tasks) ----
    reg  [3:0]  S_AWID = 1; reg [31:0] S_AWADDR = 0; reg [7:0] S_AWLEN = 0; reg [1:0] S_AWBURST = 1;
    reg         S_AWVALID = 0; wire S_AWREADY;
    reg  [31:0] S_WDATA = 0; reg [3:0] S_WSTRB = 4'hF; reg S_WLAST = 0; reg S_WVALID = 0; wire S_WREADY;
    wire [3:0]  S_BID; wire [1:0] S_BRESP; wire S_BVALID; reg S_BREADY = 0;
    reg  [3:0]  S_ARID = 1; reg [31:0] S_ARADDR = 0; reg [7:0] S_ARLEN = 0; reg [1:0] S_ARBURST = 1;
    reg         S_ARVALID = 0; wire S_ARREADY;
    wire [3:0]  S_RID; wire [31:0] S_RDATA; wire [1:0] S_RRESP; wire S_RLAST; wire S_RVALID; reg S_RREADY = 0;

    // ---- master port <-> memory model ----
    wire [3:0] M_AWID, M_ARID; wire [31:0] M_AWADDR, M_ARADDR; wire [7:0] M_AWLEN, M_ARLEN;
    wire [2:0] M_AWSIZE, M_ARSIZE; wire [1:0] M_AWBURST, M_ARBURST;
    wire M_AWVALID, M_ARVALID, M_WVALID, M_WLAST, M_BREADY, M_RREADY;
    wire [31:0] M_WDATA; wire [3:0] M_WSTRB;
    reg  M_AWREADY = 0, M_WREADY = 0, M_BVALID = 0, M_ARREADY = 0, M_RVALID = 0, M_RLAST = 0;
    reg  [31:0] M_RDATA = 0;
    wire irq;

    reg ovr = 0; reg [31:0] c_src = 0, c_dst = 0, c_cfg = 0;

    axi4_dma #(.ID_WIDTH(4)) dut (
        .clk(clk), .rst_n(rst_n),
        .S_AWID(S_AWID), .S_AWADDR(S_AWADDR), .S_AWLEN(S_AWLEN), .S_AWSIZE(3'b010), .S_AWBURST(S_AWBURST),
        .S_AWLOCK(1'b0), .S_AWCACHE(4'b0), .S_AWPROT(3'b0), .S_AWQOS(4'b0), .S_AWVALID(S_AWVALID), .S_AWREADY(S_AWREADY),
        .S_WDATA(S_WDATA), .S_WSTRB(S_WSTRB), .S_WLAST(S_WLAST), .S_WVALID(S_WVALID), .S_WREADY(S_WREADY),
        .S_BID(S_BID), .S_BRESP(S_BRESP), .S_BVALID(S_BVALID), .S_BREADY(S_BREADY),
        .S_ARID(S_ARID), .S_ARADDR(S_ARADDR), .S_ARLEN(S_ARLEN), .S_ARSIZE(3'b010), .S_ARBURST(S_ARBURST),
        .S_ARLOCK(1'b0), .S_ARCACHE(4'b0), .S_ARPROT(3'b0), .S_ARQOS(4'b0), .S_ARVALID(S_ARVALID), .S_ARREADY(S_ARREADY),
        .S_RID(S_RID), .S_RDATA(S_RDATA), .S_RRESP(S_RRESP), .S_RLAST(S_RLAST), .S_RVALID(S_RVALID), .S_RREADY(S_RREADY),
        .M_AWID(M_AWID), .M_AWADDR(M_AWADDR), .M_AWLEN(M_AWLEN), .M_AWSIZE(M_AWSIZE), .M_AWBURST(M_AWBURST),
        .M_AWVALID(M_AWVALID), .M_AWREADY(M_AWREADY),
        .M_WDATA(M_WDATA), .M_WSTRB(M_WSTRB), .M_WLAST(M_WLAST), .M_WVALID(M_WVALID), .M_WREADY(M_WREADY),
        .M_BID(4'h0), .M_BRESP(2'b00), .M_BVALID(M_BVALID), .M_BREADY(M_BREADY),
        .M_ARID(M_ARID), .M_ARADDR(M_ARADDR), .M_ARLEN(M_ARLEN), .M_ARSIZE(M_ARSIZE), .M_ARBURST(M_ARBURST),
        .M_ARVALID(M_ARVALID), .M_ARREADY(M_ARREADY),
        .M_RID(4'h0), .M_RDATA(M_RDATA), .M_RRESP(2'b00), .M_RLAST(M_RLAST), .M_RVALID(M_RVALID), .M_RREADY(M_RREADY),
        .ctrl_start_override(ovr), .custom_src(c_src), .custom_dst(c_dst), .custom_cfg(c_cfg),
        .irq(irq)
    );

    `include "axi_master_tasks.vh"

    // ------------------------------------------------------------------
    // AXI slave memory model (1K words, INCR bursts, random-ish stalls)
    // ------------------------------------------------------------------
    reg [31:0] mem [0:1023];
    reg [31:0] r_addr, w_addr; reg [7:0] r_left; reg r_busy = 0, w_busy = 0;
    integer ar_lens_bad = 0;
    always @(posedge clk) begin
        M_ARREADY <= !r_busy;
        if (M_ARVALID && M_ARREADY && !r_busy) begin
            if (M_ARLEN === 8'hxx || M_ARLEN > 8'd63) ar_lens_bad = ar_lens_bad + 1;
            r_busy <= 1; r_addr <= M_ARADDR; r_left <= M_ARLEN; M_ARREADY <= 0;
            M_RVALID <= 0;
        end else if (r_busy) begin
            if (!M_RVALID || M_RREADY) begin
                if (M_RVALID && M_RREADY && M_RLAST) begin
                    M_RVALID <= 0; M_RLAST <= 0; r_busy <= 0;
                end else begin
                    M_RVALID <= 1;
                    M_RDATA  <= mem[r_addr[11:2]];
                    M_RLAST  <= (r_left == 0);
                    if (M_RVALID && M_RREADY) begin end
                    r_addr <= r_addr + 4;
                    r_left <= r_left - 1;
                end
            end
        end
        M_AWREADY <= !w_busy;
        if (M_AWVALID && M_AWREADY && !w_busy) begin w_busy <= 1; w_addr <= M_AWADDR; M_AWREADY <= 0; M_WREADY <= 1; end
        if (M_WVALID && M_WREADY) begin
            mem[w_addr[11:2]] <= M_WDATA; w_addr <= w_addr + 4;
            if (M_WLAST) begin M_WREADY <= 0; M_BVALID <= 1; end
        end
        if (M_BVALID && M_BREADY) begin M_BVALID <= 0; w_busy <= 0; end
    end

    integer errors = 0, i, r, irqs = 0;
    reg [31:0] v;
    always @(posedge clk) if (irq) irqs = irqs + 1;

    task chk(input [31:0] got, input [31:0] exp, input [8*24-1:0] tag);
        if (got !== exp) begin errors = errors + 1; $display("  MISMATCH %0s: got %h exp %h", tag, got, exp); end
    endtask

    task wait_done;
        integer t;
        begin
            t = 0; v = 0;
            while (!v[1]) begin
                axi_read(32'h04, v); t = t + 1;
                if (t > 500) begin $display("TEST FAILED: DMA never finished"); $finish; end
            end
        end
    endtask

    initial begin
        for (i = 0; i < 1024; i = i + 1) mem[i] = 32'hA5000000 + i;
        repeat (3) @(posedge clk); rst_n <= 1; repeat (3) @(posedge clk);

        // T1 ---------------------------------------------------------
        axi_write(32'h08, 32'h12345678); axi_write(32'h0C, 32'h87654321);
        axi_write(32'h10, 32'h10);       axi_write(32'h18, 32'h10);
        axi_write(32'h1C, 32'h40);       axi_write(32'h20, 32'h80); axi_write(32'h24, 32'h0);
        axi_read(32'h08, v); chk(v, 32'h12345678, "SRC");
        axi_read(32'h0C, v); chk(v, 32'h87654321, "DST");
        axi_read(32'h10, v); chk(v, 32'h10, "LEN");
        axi_read(32'h18, v); chk(v, 32'h10, "CFG");
        axi_read(32'h1C, v); chk(v, 32'h40, "SRC_STRIDE");
        axi_read(32'h20, v); chk(v, 32'h80, "DST_STRIDE");
        $display("[T1] register read-back done");

        // T2: copy 16 words 0x000 -> 0x400 -------------------------
        axi_write(32'h08, 32'h000); axi_write(32'h0C, 32'h400);
        axi_write(32'h10, 16); axi_write(32'h18, 16);
        axi_write(32'h00, 32'h3);            // start + irq enable
        repeat (2) @(posedge clk);           // START self-clears one cycle after the engine starts
        axi_read(32'h00, v); chk(v[0], 1'b0, "start auto-clear");
        wait_done;
        for (i = 0; i < 16; i = i + 1) chk(mem[256 + i], 32'hA5000000 + i, "T2 data");
        if (irqs == 0) begin errors = errors + 1; $display("  T2: no irq"); end
        axi_write(32'h04, 32'h2);            // W1C done
        axi_read(32'h04, v); chk(v[1:0], 2'b00, "T2 status clear");
        $display("[T2] 1-D copy done");

        // T3: 2-D 3 rows x 4 words, src stride 0x40, dst stride 0x20 ----
        axi_write(32'h08, 32'h100); axi_write(32'h0C, 32'h800);
        axi_write(32'h10, 4); axi_write(32'h18, 4);
        axi_write(32'h1C, 32'h40); axi_write(32'h20, 32'h20); axi_write(32'h24, 3);
        axi_write(32'h00, 32'h1);
        wait_done;
        for (r = 0; r < 3; r = r + 1)
            for (i = 0; i < 4; i = i + 1)
                chk(mem[(32'h800 + r * 32'h20) / 4 + i], 32'hA5000000 + (32'h100 + r * 32'h40) / 4 + i, "T3 data");
        axi_write(32'h04, 32'h2);
        axi_write(32'h24, 0);
        $display("[T3] 2-D copy done");

        // T4: custom-instruction start, reg_config = 0 (old AxLEN bug) ----
        axi_write(32'h18, 0);
        irqs = 0;
        @(posedge clk); ovr <= 1; c_src <= 32'h200; c_dst <= 32'hC00; c_cfg <= 32'h8; // length/burst 8
        @(posedge clk); ovr <= 0; c_src <= 0; c_dst <= 0; c_cfg <= 0;
        wait_done;
        for (i = 0; i < 8; i = i + 1) chk(mem[(32'hC00 / 4) + i], 32'hA5000000 + 32'h200 / 4 + i, "T4 data");
        if (irqs == 0) begin errors = errors + 1; $display("  T4: custom transfer raised no irq"); end
        if (ar_lens_bad != 0) begin errors = errors + 1; $display("  T4: %0d AR bursts with bogus ARLEN", ar_lens_bad); end
        $display("[T4] custom-instruction start done");

        if (errors == 0) $display("TEST PASSED"); else $display("TEST FAILED: %0d errors", errors);
        $finish;
    end
    initial begin #5_000_000; $display("TEST FAILED: global timeout"); $finish; end
endmodule
