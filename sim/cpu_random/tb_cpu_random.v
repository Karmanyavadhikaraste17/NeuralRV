// =============================================================================
// tb_cpu_random.v - cpu_core_pipeline alone, AXI memories with random latency, random timer interrupts and
// halt requests. Used by run.py, which compares the dump with an instruction-set model.
// Plusargs: +fw=<hex> +dump=<file> +seed=N +lat=N (0..N wait cycles) +irqp=N (0 = no interrupts) +halt +max=N
// Dump: "END|HANG cycles interrupts minstret port_writes port_hash port_reads", then DMEM words 0x400..0x6FF.
// =============================================================================
`timescale 1ns/1ps
module tb_cpu_random;
    reg clk = 0, rst_n = 0;
    always #5 clk = ~clk;

    reg [31:0] im [0:8191];
    reg [31:0] dm [0:8191];
    reg [2047:0] fw, dmp;
    reg [31:0] seed, max, lat, irqp, rnd;
    reg        with_halt;
    integer cyc = 0, i, fd, irqs = 0;
    reg [31:0] port_writes = 0, port_hash = 1, port_reads = 0;

    function [31:0] xorshift(input [31:0] x);
        reg [31:0] y;
        begin y = x ^ (x << 13); y = y ^ (y >> 17); xorshift = y ^ (y << 5); end
    endfunction

    wire [31:0] i_addr, aw_addr, w_data, ar_addr;
    wire [7:0]  i_len, ar_len;
    wire [3:0]  w_strb;
    wire i_valid, i_rready, aw_valid, w_valid, b_ready, ar_valid, r_ready;
    reg  i_ready = 0, i_rvalid = 0, i_rlast = 0, aw_ready = 0, w_ready = 0, b_valid = 0, ar_ready = 0, r_valid = 0, r_last = 0;
    reg [31:0] i_rdata = 0, r_data = 0;
    reg timer_irq = 0, halt = 0;

    cpu_core_pipeline u (
        .clk(clk), .rst_n(rst_n),
        .M_I_ARADDR(i_addr), .M_I_ARLEN(i_len), .M_I_ARVALID(i_valid), .M_I_ARREADY(i_ready), .M_I_RID(4'd0),
        .M_I_RDATA(i_rdata), .M_I_RRESP(2'd0), .M_I_RLAST(i_rlast), .M_I_RVALID(i_rvalid), .M_I_RREADY(i_rready),
        .M_D_AWADDR(aw_addr), .M_D_AWVALID(aw_valid), .M_D_AWREADY(aw_ready), .M_D_WDATA(w_data), .M_D_WSTRB(w_strb),
        .M_D_WVALID(w_valid), .M_D_WREADY(w_ready), .M_D_BRESP(2'd0), .M_D_BVALID(b_valid), .M_D_BREADY(b_ready), .M_D_BID(4'd0),
        .M_D_ARADDR(ar_addr), .M_D_ARLEN(ar_len), .M_D_ARVALID(ar_valid), .M_D_ARREADY(ar_ready), .M_D_RDATA(r_data),
        .M_D_RRESP(2'd0), .M_D_RLAST(r_last), .M_D_RVALID(r_valid), .M_D_RREADY(r_ready),
        .ext_irq(1'b0), .tmr_irq(timer_irq), .dma_busy(1'b0), .halt_req(halt));

    initial begin
        if (!$value$plusargs("seed=%d", seed)) seed = 1;
        if (!$value$plusargs("max=%d", max))   max = 600000;
        if (!$value$plusargs("lat=%d", lat))   lat = 4;
        if (!$value$plusargs("irqp=%d", irqp)) irqp = 0;
        with_halt = $test$plusargs("halt");
        for (i = 0; i < 8192; i = i + 1) begin dm[i] = 0; im[i] = 32'h0000006f; end
        if ($value$plusargs("fw=%s", fw)) $readmemh(fw, im);
        if (!$value$plusargs("dump=%s", dmp)) dmp = "dump.txt";
        rnd = seed * 32'h9E3779B9 + 32'h1234567;
        #1 repeat (4) @(posedge clk);
        rst_n = 1;
    end

    integer i_state = 0, i_left = 0, i_wait = 0, r_state = 0, r_left = 0, r_wait = 0, irq_wait = 0, halt_wait = 0;
    reg [31:0] i_a, r_a, w_a, w_d;
    reg [3:0]  w_s;
    reg        have_aw = 0, have_w = 0;

    always @(posedge clk) if (rst_n) begin
        cyc <= cyc + 1;
        rnd = xorshift(rnd);
        // instruction reads (bursts)
        case (i_state)
            0: if (i_valid) begin if (i_wait == 0) begin i_ready <= 1; i_a <= i_addr; i_left <= i_len; i_state <= 1; end else i_wait <= i_wait - 1; end
            1: begin
                i_ready <= 0;
                if (i_wait == 0) begin i_rvalid <= 1; i_rdata <= im[i_a[14:2]]; i_rlast <= (i_left == 0); i_state <= 2; end
                else i_wait <= i_wait - 1;
            end
            2: if (i_rvalid && i_rready) begin
                i_rvalid <= 0; i_rlast <= 0;
                if (i_left == 0) i_state <= 0; else begin i_left <= i_left - 1; i_a <= i_a + 4; i_state <= 1; end
                rnd = xorshift(rnd); i_wait <= rnd[7:0] % (lat + 1);
            end
        endcase
        // data reads
        case (r_state)
            0: if (ar_valid) begin if (r_wait == 0) begin ar_ready <= 1; r_a <= ar_addr; r_left <= ar_len; r_state <= 1; end else r_wait <= r_wait - 1; end
            1: begin
                ar_ready <= 0;
                if (r_wait == 0) begin
                    r_valid <= 1; r_last <= (r_left == 0); r_state <= 2;
                    if (r_a == 32'h80001004) begin port_reads = port_reads + 1; r_data <= port_reads * 32'h01010101; end
                    else r_data <= dm[r_a[14:2]];
                end else r_wait <= r_wait - 1;
            end
            2: if (r_valid && r_ready) begin
                r_valid <= 0; r_last <= 0;
                if (r_left == 0) r_state <= 0; else begin r_left <= r_left - 1; r_a <= r_a + 4; r_state <= 1; end
                rnd = xorshift(rnd); r_wait <= rnd[15:8] % (lat + 1);
            end
        endcase
        // writes: address and data accepted in any order
        if (aw_valid && aw_ready) begin aw_ready <= 0; have_aw = 1; w_a = aw_addr; end
        else if (aw_valid && !have_aw && !b_valid && (lat == 0 || rnd[17:16] == 0)) aw_ready <= 1;
        if (w_valid && w_ready) begin w_ready <= 0; have_w = 1; w_d = w_data; w_s = w_strb; end
        else if (w_valid && !have_w && !b_valid && (lat == 0 || rnd[19:18] == 0)) w_ready <= 1;
        if (b_valid && b_ready) b_valid <= 0;
        else if (have_aw && have_w && !b_valid && (lat == 0 || rnd[21:20] == 0)) begin
            b_valid <= 1; have_aw = 0; have_w = 0;
            if (w_a == 32'h80002008) begin                       // the handler acknowledges the interrupt
                timer_irq <= 0; irqs = irqs + 1; irq_wait <= irqp == 0 ? 0 : 40 + (rnd[31:8] % irqp);
            end else if (w_a == 32'h80001000) begin
                port_writes = port_writes + 1; port_hash = port_hash * 31 + w_d;
            end else for (i = 0; i < 4; i = i + 1) if (w_s[i]) dm[w_a[14:2]][8*i +: 8] = w_d[8*i +: 8];
        end
        if (irqp != 0 && !timer_irq) begin if (irq_wait == 0) timer_irq <= (cyc > 200); else irq_wait <= irq_wait - 1; end
        if (with_halt) begin
            rnd = xorshift(rnd);
            if (halt_wait == 0) begin halt <= ~halt; halt_wait <= rnd[7:0]; end else halt_wait <= halt_wait - 1;
        end
        if (dm[13'h3FF] == 32'h600D0001 || cyc >= max) begin
            fd = $fopen(dmp, "w");
            $fwrite(fd, "%s %0d %0d %0d %0d %0d %0d\n", cyc >= max ? "HANG" : "END", cyc, irqs, u.perf_instr[31:0], port_writes, port_hash, port_reads);
            for (i = 13'h400; i < 13'h700; i = i + 1) $fwrite(fd, "%h\n", dm[i]);
            $fclose(fd);
            $finish;
        end
    end
endmodule
