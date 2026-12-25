// =============================================================================
// tb_directed.v - runs one short assembly case on the unmodified soc_top_pipeline.
// The case ends by storing 0x600D0001 at DMEM word 0x3FF. Reports what the bus really did:
//   END|HANG cyc=<n>
//   W <slave>=<count> ...   accepted write addresses per interconnect slave
//   R <slave>=<count> ...   accepted read addresses per slave
//   D <n>                   DMA starts
//   M <hex> x32             DMEM words 0x200.. (0x20000800..), where cases leave results
// Used by run.py. Plusargs: +fw=<hex> +max=<cycles>
// =============================================================================
`timescale 1ns/1ps
module tb_directed;
    reg clk = 0, rst_n = 0;
    always #20 clk = ~clk;
    wire [31:0] gpio_oe, gpio_out;
    wire        tx;
    wire [63:0] cc, ic;

    soc_top_pipeline #(.FIRMWARE_HEX(""), .DMEM_INIT_HEX(""), .CLK_FREQ(25000000)) dut (
        .clk(clk), .rst_n(rst_n), .gpio_oe(gpio_oe), .gpio_out(gpio_out), .gpio_in(32'h0),
        .uart_tx(tx), .uart_rx(1'b1), .cycle_count(cc), .instr_count(ic));

    reg [2047:0] fw;
    reg [31:0]   max;
    integer i, cyc = 0, dmas = 0, nw[0:15], nr[0:15];
    wire ended = dut.u_dmem_slave.u_mem.mem[13'h3FF] == 32'h600D0001;

    initial begin
        for (i = 0; i < 16; i = i + 1) begin nw[i] = 0; nr[i] = 0; end
        if (!$value$plusargs("max=%d", max)) max = 60000;
        if (!$value$plusargs("fw=%s", fw)) begin $display("no +fw"); $finish; end
        #1 $readmemh(fw, dut.u_imem0.u_mem.mem);
        $readmemh(fw, dut.u_imem1.u_mem.mem);
        for (i = 0; i < 8192; i = i + 1) dut.u_dmem_slave.u_mem.mem[i] = 32'h0;
        repeat (8) @(posedge clk);
        rst_n = 1;
    end

    always @(posedge clk) if (rst_n) begin
        cyc <= cyc + 1;
        if (dut.u_interconnect.M_AWVALID & dut.u_interconnect.M_AWREADY)
            nw[dut.u_interconnect.aw_target] = nw[dut.u_interconnect.aw_target] + 1;
        if (dut.u_interconnect.M_ARVALID & dut.u_interconnect.M_ARREADY)
            nr[dut.u_interconnect.ar_target] = nr[dut.u_interconnect.ar_target] + 1;
        if (dut.u_dma.m_start_pulse) dmas = dmas + 1;
        if (ended || cyc >= max) begin
            $display("%s cyc=%0d pc=%h", ended ? "END" : "HANG", cyc, dut.u_cpu0.idex_pc);
            $write("W"); for (i = 0; i < 16; i = i + 1) if (nw[i] != 0) $write(" %0d=%0d", i, nw[i]);
            $write("\nR"); for (i = 0; i < 16; i = i + 1) if (nr[i] != 0) $write(" %0d=%0d", i, nr[i]);
            $write("\nD %0d\nM", dmas);
            for (i = 0; i < 32; i = i + 1) $write(" %h", dut.u_dmem_slave.u_mem.mem[13'h200 + i]);
            $write("\n");
            $finish;
        end
    end
endmodule
