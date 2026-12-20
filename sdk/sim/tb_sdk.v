// =============================================================================
// tb_sdk.v - NeuralRV SDK system testbench (Icarus Verilog / Verilator --timing)
//
// Runs an SDK-built IMEM image on the full soc_top_pipeline and prints:
//   - every UART TX byte as text  (decoded from the uart_tx pin, divisor read
//     from the UART so any baud works)
//   - every GPIO OUT change       ([GPIO] lines)
//   - 7-segment register changes  ([SEG7] lines)
// Ends when the program calls exit() (tohost word at DMEM top-8), on +cycles
// timeout, or after +stop_after=<n> GPIO changes.
//
// Compile-time: -DFW_HEX="\"path/app.imem.hex\""
// Plusargs    : +heartbeat=N  +cycles=N  +dmem=path.dmem.hex (DINIT=0 images)  +uart_in=TEXT
//               +uart_file=raw.bin  +stop_after=N  +gpio_in=HEX  +gpio_toggle_mask=HEX +gpio_toggle_period=N
//               +adxl_wave=file.hex (ADXL345 waveform)  +ina_active_ua=N +ina_sleep_ua=N (INA226 current model)
//               +pmu_report (print the PMU / clock-gating summary at exit)
// Sensor bus (Dec 2026): GPIO16 = SCL, GPIO17 = SDA, open-drain wired-AND with
// pull-ups, connected to sim/models/ina226_model.v (0x40) and adxl345_model.v (0x53).
// GPIO20 (MISO) is looped back from GPIO19 (MOSI) for the soft-SPI self-test.
// =============================================================================
`timescale 1ns/1ps
`ifndef FW_HEX
`define FW_HEX "program.hex"
`endif

module tb_sdk;
    reg clk = 1'b0;
    reg rst_n = 1'b0;
`ifndef TB_CLK_HZ
`define TB_CLK_HZ 25000000
`endif
    always #(500_000_000.0 / `TB_CLK_HZ) clk = ~clk;   // CLK_HZ of the DE2-115 top (ALTPLL)

    wire [31:0] gpio_oe, gpio_out;
    reg  [31:0] gpio_in_tb = 32'd0;   // +gpio_in / toggles (pins without a model)
    wire [31:0] gpio_in;
    wire        uart_tx;
    reg         uart_rx = 1'b1;
    wire [6:0]  hex0, hex1, hex2, hex3, hex4, hex5, hex6, hex7;
    wire        uart_irq, timer_irq, npu_irq;
    wire [63:0] cycle_count, instr_count;

    soc_top_pipeline #(
        .FIRMWARE_HEX(`FW_HEX),
        .CLK_FREQ(`TB_CLK_HZ),
        .BAUD_RATE(115200)
    ) dut (
        .clk(clk), .rst_n(rst_n),
        .gpio_oe(gpio_oe), .gpio_out(gpio_out), .gpio_in(gpio_in),
        .uart_tx(uart_tx), .uart_rx(uart_rx),
        .hex0(hex0), .hex1(hex1), .hex2(hex2), .hex3(hex3),
        .hex4(hex4), .hex5(hex5), .hex6(hex6), .hex7(hex7),
        .uart_irq(uart_irq), .timer_irq(timer_irq), .npu_irq(npu_irq),
        .cycle_count(cycle_count), .instr_count(instr_count)
    );

    // ------------------------------------------------------------ I2C sensor models
    wire ina_sda_low, adxl_sda_low;
    wire scl_line = ~(gpio_oe[16] & ~gpio_out[16]);
    wire sda_line = ~(gpio_oe[17] & ~gpio_out[17]) & ~ina_sda_low & ~adxl_sda_low;
    assign gpio_in = {gpio_in_tb[31:21], gpio_out[19], gpio_in_tb[19:18], sda_line, scl_line, gpio_in_tb[15:0]};

    // supply-current model for the INA226: CPU0 awake vs in WFI sleep (illustrative numbers,
    // override with +ina_active_ua / +ina_sleep_ua; they are NOT measured FPGA currents)
    reg [31:0] ina_active_ua = 32'd60000, ina_sleep_ua = 32'd20000;
    initial begin
        if ($value$plusargs("ina_active_ua=%d", ina_active_ua)) ;
        if ($value$plusargs("ina_sleep_ua=%d", ina_sleep_ua)) ;
    end
    wire [31:0] ina_i_ua = dut.u_cpu0.sleeping ? ina_sleep_ua : ina_active_ua;
    ina226_model  #(.ADDR(7'h40)) u_ina  (.clk(clk), .rst_n(rst_n), .scl(scl_line), .sda(sda_line),
                                           .sda_low(ina_sda_low), .i_ua(ina_i_ua));
    adxl345_model #(.ADDR(7'h53)) u_adxl (.clk(clk), .rst_n(rst_n), .scl(scl_line), .sda(sda_line),
                                           .sda_low(adxl_sda_low));

    // ------------------------------------------------------------ low-power monitor
    reg [63:0] cpu0_sleep_cyc = 0, cpu0_gated_cyc = 0, cpu1_gated_cyc = 0, cpu0_gclk_edges = 0;
    always @(posedge clk) if (rst_n) begin
        if (dut.u_cpu0.sleeping)  cpu0_sleep_cyc <= cpu0_sleep_cyc + 1;
        if (dut.u_cpu0.clk_gated) cpu0_gated_cyc <= cpu0_gated_cyc + 1;
        if (dut.u_cpu1.clk_gated) cpu1_gated_cyc <= cpu1_gated_cyc + 1;
    end
    always @(posedge dut.u_cpu0.gclk) if (rst_n) cpu0_gclk_edges <= cpu0_gclk_edges + 1;
    reg pmu_report = 0;
    initial if ($test$plusargs("pmu_report")) pmu_report = 1;
    task pmu_summary;
        begin
            $display("[TB] low power: cpu0 sleep %0d cycles, clock-enable low %0d, gclk edges %0d of %0d; cpu1 clock-enable low %0d cycles",
                     cpu0_sleep_cyc, cpu0_gated_cyc, cpu0_gclk_edges, cyc, cpu1_gated_cyc);
`ifdef NRV_ASIC
            $display("[TB] NRV_ASIC build: core-0 ICG suppressed %0d clock edges", cyc - cpu0_gclk_edges);
`endif
            $display("[TB] ADXL345 model served %0d samples", u_adxl.samples_served);
        end
    endtask

    // ------------------------------------------------------------ run control
    reg [63:0] cyc = 0;
    reg [63:0] max_cycles;
    integer    stop_after;
    integer    gpio_changes = 0;
    reg [8*1024-1:0] dmem_file;   // long absolute paths (up to 1024 chars)
    reg [8*256-1:0] uart_in;
    integer uart_in_len;

    always @(posedge clk) cyc <= cyc + 1;

    initial begin
        if (!$value$plusargs("cycles=%d", max_cycles)) max_cycles = 3_000_000;
        if (!$value$plusargs("stop_after=%d", stop_after)) stop_after = 0;
        if ($value$plusargs("gpio_in=%h", gpio_in_tb)) ;
        if ($value$plusargs("dmem=%s", dmem_file)) begin
            #1 $readmemh(dmem_file, dut.u_dmem_slave.u_mem.mem);
            $display("[TB] DMEM preloaded from %0s", dmem_file);
        end
        $display("[TB] firmware %0s, max %0d cycles", `FW_HEX, max_cycles);
        repeat (10) @(posedge clk);
        rst_n = 1'b1;
    end

    // optional heartbeat: +heartbeat=N prints core-0 fetch PC every N cycles
    integer heartbeat;
    initial if (!$value$plusargs("heartbeat=%d", heartbeat)) heartbeat = 0;
    always @(posedge clk) if (heartbeat != 0 && cyc % heartbeat == 0 && cyc != 0)
        $display("[TB] cycle %0d pc0=%h pc1=%h instret=%0d", cyc, dut.u_cpu0.pc, dut.u_cpu1.pc, instr_count);

    // exit(): crt0/_exit writes (code<<1)|1 to DMEM[0x7FF8] = word 8190
    wire [31:0] tohost = dut.u_dmem_slave.u_mem.mem[13'h1FFE];
    always @(posedge clk) begin
        if (rst_n && tohost[0] && cyc > 20) begin
            repeat (2000) @(posedge clk);      // let the last UART byte finish
            if (lpos) uart_flush_line();
            if (pmu_report) pmu_summary;
            $display("[TB] exit(%0d) after %0d cycles (%0d us @ %0d Hz), instret=%0d",
                     tohost >> 1, cyc, cyc * 1000000 / `TB_CLK_HZ, `TB_CLK_HZ, instr_count);
            $finish;
        end
        if (cyc >= max_cycles) begin
            if (lpos) uart_flush_line();
            if (pmu_report) pmu_summary;
            $display("[TB] cycle limit %0d reached (instret=%0d)", cyc, instr_count);
            $finish;
        end
    end

    // ------------------------------------------------------------ UART TX decode
    // Divisor taken from the UART itself (0 = RTL default)
    wire [15:0] uart_div = dut.u_uart.u_uart.current_div;
    // line-buffered so UART text is not interleaved with [GPIO]/[SEG7] lines
    reg [7:0] lbuf [0:255];
    integer lpos = 0, li;
    task uart_flush_line;
        begin
            $write("[UART] ");
            for (li = 0; li < lpos; li = li + 1) $write("%c", lbuf[li]);
            $write("\n");
            $fflush;
            lpos = 0;
        end
    endtask
    integer bitn;
    reg [7:0] rxb;
    initial begin
        forever begin
            @(negedge uart_tx);
            if (rst_n) begin
                repeat (uart_div + uart_div / 2) @(posedge clk);
                for (bitn = 0; bitn < 8; bitn = bitn + 1) begin
                    rxb[bitn] = uart_tx;
                    if (bitn != 7) repeat (uart_div) @(posedge clk);
                end
                if (rxb == 8'h0A) uart_flush_line();
                else if (rxb != 8'h0D && lpos < 255) begin lbuf[lpos] = rxb; lpos = lpos + 1; end
                repeat (uart_div / 2) @(posedge clk);
            end
        end
    end

    // ------------------------------------------------------------ UART RX inject
    integer k;
    task send_byte(input [7:0] b);
        integer i;
        begin
            uart_rx = 1'b0; repeat (uart_div) @(posedge clk);
            for (i = 0; i < 8; i = i + 1) begin uart_rx = b[i]; repeat (uart_div) @(posedge clk); end
            uart_rx = 1'b1; repeat (uart_div * 2) @(posedge clk);
        end
    endtask
    // +uart_file=path : stream a raw binary file into uart_rx (e.g. flash_uart.py --emit)
    reg [8*1024-1:0] uart_file;
    integer fd, ch, nsent;
    initial begin
        if ($value$plusargs("uart_file=%s", uart_file)) begin
            fd = $fopen(uart_file, "rb");
            if (fd == 0) begin $display("[TB] cannot open %0s", uart_file); $finish; end
            wait (rst_n);
            repeat (400_000) @(posedge clk);
            $display("[TB] streaming %0s into uart_rx", uart_file);
            nsent = 0;
            ch = $fgetc(fd);
            while (ch >= 0) begin
                send_byte(ch[7:0]);
                nsent = nsent + 1;
                ch = $fgetc(fd);
            end
            $display("[TB] uart_file: %0d bytes sent", nsent);
        end
    end

    initial begin
        uart_in = 0;
        if ($value$plusargs("uart_in=%s", uart_in)) begin
            uart_in_len = 0;
            for (k = 0; k < 256; k = k + 1) if (uart_in[k*8 +: 8] != 0) uart_in_len = k + 1;
            wait (rst_n);
            repeat (400_000) @(posedge clk);   // let the program boot and print its banner
            $display("[TB] injecting %0d bytes on uart_rx", uart_in_len);
            for (k = uart_in_len - 1; k >= 0; k = k - 1) send_byte(uart_in[k*8 +: 8]);
        end
    end

    // ------------------------------------------------------------ GPIO / SEG7 monitors
    // +gpio_toggle_mask=HEX +gpio_toggle_period=N : square wave on input pins (buttons)
    reg [31:0] tog_mask = 0;
    integer    tog_period = 0;
    initial begin
        if ($value$plusargs("gpio_toggle_mask=%h", tog_mask)) ;
        if (!$value$plusargs("gpio_toggle_period=%d", tog_period)) tog_period = 0;
    end
    always @(posedge clk) if (tog_period != 0 && cyc != 0 && cyc % tog_period == 0) gpio_in_tb <= gpio_in_tb ^ tog_mask;

    reg [31:0] last_gpio = 32'h0;
    always @(posedge clk) if (rst_n && gpio_out !== last_gpio) begin
        $display("[GPIO] cycle %0d (%0d us): OUT=0x%08h LED[3:0]=%b DIR=0x%08h",
                 cyc, cyc * 1000000 / `TB_CLK_HZ, gpio_out, gpio_out[3:0], gpio_oe);
        last_gpio <= gpio_out;
        gpio_changes = gpio_changes + 1;
        if (stop_after != 0 && gpio_changes >= stop_after) begin
            repeat (2000) @(posedge clk);
            $display("[TB] stop_after=%0d GPIO changes reached at cycle %0d", stop_after, cyc);
            $finish;
        end
    end

    reg [55:0] last_hex = 56'h0;
    wire [55:0] hex_all = {hex7, hex6, hex5, hex4, hex3, hex2, hex1, hex0};
    function [7:0] seg2chr(input [6:0] s_n);  // active-low pattern -> character
        case (~s_n)
            7'h3F: seg2chr = "0"; 7'h06: seg2chr = "1"; 7'h5B: seg2chr = "2"; 7'h4F: seg2chr = "3";
            7'h66: seg2chr = "4"; 7'h6D: seg2chr = "5"; 7'h7D: seg2chr = "6"; 7'h07: seg2chr = "7";
            7'h7F: seg2chr = "8"; 7'h6F: seg2chr = "9"; 7'h77: seg2chr = "A"; 7'h7C: seg2chr = "b";
            7'h39: seg2chr = "C"; 7'h5E: seg2chr = "d"; 7'h79: seg2chr = "E"; 7'h71: seg2chr = "F";
            7'h40: seg2chr = "-"; 7'h00: seg2chr = " ";
            default: seg2chr = "?";
        endcase
    endfunction
    always @(posedge clk) if (rst_n && hex_all !== last_hex) begin
        last_hex <= hex_all;
        if (cyc > 100)
            $display("[SEG7] cycle %0d: \"%c%c%c%c%c%c%c%c\"", cyc,
                     seg2chr(hex7), seg2chr(hex6), seg2chr(hex5), seg2chr(hex4),
                     seg2chr(hex3), seg2chr(hex2), seg2chr(hex1), seg2chr(hex0));
    end
endmodule
