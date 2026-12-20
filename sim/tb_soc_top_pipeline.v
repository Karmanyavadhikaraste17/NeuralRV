`timescale 1ns/1ps
// =============================================================================
// tb_soc_top_pipeline -- full-SoC self-checking regression (rewritten Dec 2026)
// Runs the firmware image ./program.hex (built from sim/fw/soc_smoke.c by
// scripts/build_sim_fw.sh) on soc_top_pipeline at a nominal 12.5 MHz.
// PASS criteria: GPIO_OUT[3:0] == 0xF, mailbox magic 0x600DCAFE with 0 fails,
// and the UART line "NRV OK" decoded from uart_tx.
// =============================================================================
module tb_soc_top_pipeline;
    localparam integer CLK_HZ  = 12_500_000;
    localparam real    CLK_NS  = 1.0e9 / CLK_HZ;
    localparam integer BAUD    = 115200;

    reg clk = 1'b0;
    reg rst_n = 1'b0;
    reg uart_rx = 1'b1;
    wire [31:0] gpio_out, gpio_oe;
    wire uart_tx;
    wire [63:0] cycle_count, instr_count;

    soc_top_pipeline #(
        .CLK_FREQ(CLK_HZ),
        .BAUD_RATE(BAUD),
        .FIRMWARE_HEX("program.hex"),
        .DMEM_INIT_HEX("program.hex")
    ) dut (
        .clk(clk), .rst_n(rst_n),
        .gpio_oe(gpio_oe), .gpio_out(gpio_out), .gpio_in(32'd0),
        .uart_tx(uart_tx), .uart_rx(uart_rx),
        .hex0(), .hex1(), .hex2(), .hex3(), .hex4(), .hex5(), .hex6(), .hex7(),
        .uart_irq(), .timer_irq(), .npu_irq(),
        .cycle_count(cycle_count), .instr_count(instr_count)
    );

    always #(CLK_NS / 2.0) clk = ~clk;

    // ---------------- UART receiver (8N1) ----------------
    localparam real BIT_NS = 1.0e9 / BAUD;
    reg [8*64-1:0] uart_line = 0;
    integer        uart_chars = 0;
    reg [7:0]      rx_byte;
    integer        b;
    initial begin
        forever begin
            @(negedge uart_tx);
            #(BIT_NS * 1.5);
            for (b = 0; b < 8; b = b + 1) begin rx_byte[b] = uart_tx; #(BIT_NS); end
            uart_line = {uart_line[8*63-1:0], rx_byte};
            uart_chars = uart_chars + 1;
            if (rx_byte == 8'h0A) $display("[UART] line received");
        end
    end

    // ---------------- mailbox ----------------
    localparam integer MB = 32'h3F00 >> 2;  // 0x2000_3F00 aliases DMEM word 0xFC0
`ifdef NEURALRV_QUARTUS_BRAM   // data_mem.v FPGA path: four 8-bit lanes
    function [31:0] mb(input integer k); mb = {dut.u_dmem_slave.u_mem.mem_lane3[MB + k], dut.u_dmem_slave.u_mem.mem_lane2[MB + k],
                                               dut.u_dmem_slave.u_mem.mem_lane1[MB + k], dut.u_dmem_slave.u_mem.mem_lane0[MB + k]}; endfunction
`else
    function [31:0] mb(input integer k); mb = dut.u_dmem_slave.u_mem.mem[MB + k]; endfunction
`endif

    integer max_cycles;
    integer errors = 0;
    initial begin
        if (!$value$plusargs("MAXCYC=%d", max_cycles)) max_cycles = 400000;
        repeat (10) @(posedge clk);
        rst_n = 1'b1;
        fork : run
            begin
                wait (gpio_out[3:0] == 4'hF || gpio_out[3:0] == 4'hA);
                disable run;
            end
            begin
                repeat (max_cycles) @(posedge clk);
                $display("TEST FAILED: timeout after %0d cycles, GPIO_OUT=%h, pc0=%h", max_cycles, gpio_out, dut.u_cpu0.pc);
                $finish;
            end
        join
        // let the UART line drain
        repeat (12000) @(posedge clk);
        $display("---------------------------------------------------------------");
        $display(" SoC smoke result: GPIO_OUT=%h  cycles=%0d  instret(hart0)=%0d", gpio_out, cycle_count, instr_count);
        $display("  magic=%h fails=%0d failmask=%b hartid=%0d dma_status=%h", mb(0), mb(1), mb(2), mb(9), mb(10));
        $display("  checks=%0d first_failing_check=%0d  T2 out0=%0d", mb(12), mb(11), $signed(mb(8)));
        $display("  16x16 INT8 GEMV  software : %0d cycles, %0d instructions", mb(3), mb(6));
        $display("  16x16 INT8 GEMV  NPU(4x4) : %0d cycles, %0d instructions (NPU compute-state cycles %0d)", mb(4), mb(7), mb(5));
        if (mb(4) != 0)
            $display("  speed-up NPU vs SW (end-to-end, incl. MMIO) = %0.2fx", mb(3) * 1.0 / mb(4));
        $display("  data movement (64 words): MMIO wr %0d cyc, MMIO rd %0d cyc, DMEM rd (cached) %0d cyc, DMA DMEM->NPU %0d cyc",
                 mb(13), mb(14), mb(16), mb(15));
        $display("  UART tail: \"%0s\"", uart_line);
        $display("---------------------------------------------------------------");
        if (gpio_out[3:0] != 4'hF) errors = errors + 1;
        if (mb(0) != 32'h600DCAFE || mb(1) != 0) errors = errors + 1;
        if (uart_line[8*7-1:0] != "NRV OK\n") begin
            errors = errors + 1; $display("  UART line mismatch");
        end
        if (errors == 0) $display("TEST PASSED"); else $display("TEST FAILED");
        $finish;
    end
endmodule
