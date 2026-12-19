// =============================================================================
// Module Name:   uart
// Subsystem:     Peripheral Subsystem / Serial Communications (UART)
// Architecture:  Full-Duplex FIFO-Buffered UART Core with Programmable Baud Generator
// Purpose:       Provides full-duplex asynchronous serial communications for console
//                I/O, debug tracing, and bootloader firmware flashing. Features 8-byte
//                TX and RX FIFOs, standard 8-N-1 framing (1 start bit, 8 data bits,
//                1 stop bit, no parity), a 2-stage input synchronizer with mid-bit
//                sampling to eliminate metastability, and comprehensive status
//                reporting (overrun, framing error, FIFO occupancy). Generates an
//                interrupt when received data is available in the RX FIFO.
// Register Map:  - 0x0: TX Data Register (WO - Pushes byte to TX FIFO)
//                - 0x4: RX Data Register (RO - Pops byte from RX FIFO)
//                - 0x8: Line & FIFO Status Register (RO)
//                       Bit 0: tx_busy, Bit 1: rx_valid, Bit 2: tx_empty,
//                       Bit 3: tx_full, Bit 4: rx_empty, Bit 5: rx_full,
//                       Bit 6: rx_frame_err, Bit 7: rx_overrun
//                - 0xC: Baud Rate Divisor Register (RW - System Clock / Baud Rate)
// Clock/Reset:   - clk:   System bus clock
//                - rst_n: Asynchronous active-low reset
// Interfaces:    - Memory-mapped bus interface (we, re, addr, wdata, rdata)
//                - Serial pins: uart_tx, uart_rx
//                - Interrupt: irq (asserted when RX data is available)
// Parameters:    - CLK_FREQ:   System clock frequency in Hz (default 100,000,000)
//                - BAUD_RATE:  Default baud rate in bps (default 115200)
//                - FIFO_DEPTH: Depth of TX and RX ring buffers (default 8)
// =============================================================================

`timescale 1ns/1ps

module uart #(
    parameter CLK_FREQ   = 100_000_000, // System clock frequency in Hz
    parameter BAUD_RATE  = 115200,      // Default communication baud rate
    parameter FIFO_DEPTH = 8            // FIFO storage depth in bytes
) (
    input  wire        clk,     // Core system clock
    input  wire        rst_n,   // Asynchronous active-low reset
    input  wire        we,      // Memory write enable strobe
    input  wire        re,      // Memory read enable strobe
    input  wire [3:0]  addr,    // Byte offset address (0x0, 0x4, 0x8, 0xC)
    input  wire [31:0] wdata,   // Write data payload
    input  wire [3:0]  wstrb,   // byte enables (AXI WSTRB; added Dec 2026)
    output reg  [31:0] rdata,   // Multiplexed read data output
    output wire        uart_tx, // Serial transmit output pin
    input  wire        uart_rx, // Serial receive input pin
    output wire        irq      // Interrupt line asserted on RX data availability
);

    // -------------------------------------------------------------------------
    // Baud Rate Generator Calculations
    // -------------------------------------------------------------------------
    localparam DIV_DEFAULT = CLK_FREQ / BAUD_RATE;
    reg [15:0] baud_div;
    wire [15:0] current_div = (baud_div == 16'd0) ? DIV_DEFAULT[15:0] : baud_div;

    // -------------------------------------------------------------------------
    // FIFO Arrays and Buffer Pointers
    // -------------------------------------------------------------------------
    reg [7:0] tx_fifo [0:FIFO_DEPTH-1];
    reg [7:0] rx_fifo [0:FIFO_DEPTH-1];
    reg [7:0] tx_count, tx_head, tx_tail;
    reg [7:0] rx_count, rx_head, rx_tail;
    reg       rx_overrun, rx_frame_err;
    wire      status_w1c = we && (addr == 4'h8) && wstrb[0];
    
    // Status flags
    wire tx_full  = (tx_count == FIFO_DEPTH);
    wire tx_empty = (tx_count == 8'd0);
    wire rx_full  = (rx_count == FIFO_DEPTH);
    wire rx_empty = (rx_count == 8'd0);
    wire rx_valid = !rx_empty;
    assign irq    = rx_valid; // Assert interrupt whenever RX FIFO contains unread data

    // FIFO Push/Pop Control Strobes
    wire tx_push = we && (addr == 4'h0) && !tx_full;
    wire rx_pop  = re && (addr == 4'h4) && !rx_empty;
    wire tx_pop;

    // Baud divisor configuration register
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            baud_div <= 16'd0;
        end else if (we && (addr == 4'hC)) begin
            if (wstrb[0]) baud_div[7:0]  <= wdata[7:0];
            if (wstrb[1]) baud_div[15:8] <= wdata[15:8];
        end
    end

    // -------------------------------------------------------------------------
    // TX FIFO Management
    // -------------------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            tx_count <= 8'd0;
            tx_head  <= 8'd0;
            tx_tail  <= 8'd0;
        end else begin
            case ({tx_push, tx_pop})
                2'b10: begin
                    tx_count <= tx_count + 1'b1;
                    tx_tail  <= (tx_tail == FIFO_DEPTH-1) ? 8'd0 : tx_tail + 1'b1;
                end
                2'b01: begin
                    tx_count <= tx_count - 1'b1;
                    tx_head  <= (tx_head == FIFO_DEPTH-1) ? 8'd0 : tx_head + 1'b1;
                end
                2'b11: begin
                    tx_tail  <= (tx_tail == FIFO_DEPTH-1) ? 8'd0 : tx_tail + 1'b1;
                    tx_head  <= (tx_head == FIFO_DEPTH-1) ? 8'd0 : tx_head + 1'b1;
                end
                default: ;
            endcase
        end
    end

    always @(posedge clk) begin
        if (tx_push)
            tx_fifo[tx_tail] <= wdata[7:0];
    end

    // -------------------------------------------------------------------------
    // RX FIFO Management
    // -------------------------------------------------------------------------
    wire       rx_push;
    wire [7:0] rx_push_data;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rx_count   <= 8'd0;
            rx_head    <= 8'd0;
            rx_tail    <= 8'd0;
            rx_overrun <= 1'b0;
        end else begin
            // FIX (Dec 2026): sticky error flags are now clearable - write 1 to
            // STATUS bit 7 (OVERRUN) / bit 6 (FRAME_ERR) clears them (W1C).
            if (status_w1c && wdata[7])
                rx_overrun <= 1'b0;
            if (rx_push && rx_full)
                rx_overrun <= 1'b1; // Record buffer overrun if writing to full FIFO

            case ({rx_push && !rx_full, rx_pop})
                2'b10: begin
                    rx_count <= rx_count + 1'b1;
                    rx_tail  <= (rx_tail == FIFO_DEPTH-1) ? 8'd0 : rx_tail + 1'b1;
                end
                2'b01: begin
                    rx_count <= rx_count - 1'b1;
                    rx_head  <= (rx_head == FIFO_DEPTH-1) ? 8'd0 : rx_head + 1'b1;
                end
                2'b11: begin
                    rx_tail  <= (rx_tail == FIFO_DEPTH-1) ? 8'd0 : rx_tail + 1'b1;
                    rx_head  <= (rx_head == FIFO_DEPTH-1) ? 8'd0 : rx_head + 1'b1;
                end
                default: ;
            endcase
        end
    end

    always @(posedge clk) begin
        if (rx_push && !rx_full)
            rx_fifo[rx_tail] <= rx_push_data;
    end

    // -------------------------------------------------------------------------
    // Serial Transmitter (TX) State Machine
    // -------------------------------------------------------------------------
    reg [2:0]  tx_state;
    reg [15:0] tx_div_cnt;
    reg [2:0]  tx_bit_cnt;
    reg [7:0]  tx_shift;
    reg        tx_out;

    assign uart_tx = tx_out;
    wire tx_pop_internal = (tx_state == 3'd0) && !tx_empty;
    assign tx_pop  = tx_pop_internal;
    wire tx_busy   = (tx_state != 3'd0) || !tx_empty;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            tx_state   <= 3'd0;
            tx_div_cnt <= 16'd0;
            tx_bit_cnt <= 3'd0;
            tx_shift   <= 8'd0;
            tx_out     <= 1'b1; // Serial line idles high (mark state)
        end else begin
            case (tx_state)
                // State 0: Idle awaiting transmit data in FIFO
                3'd0: begin
                    tx_out <= 1'b1;
                    if (!tx_empty) begin
                        tx_shift   <= tx_fifo[tx_head];
                        tx_state   <= 3'd1;
                        tx_div_cnt <= current_div;
                    end
                end

                // State 1: Transmit Start Bit (logic low for 1 baud period)
                3'd1: begin
                    tx_out <= 1'b0;
                    if (tx_div_cnt == 16'd1) begin
                        tx_state   <= 3'd2;
                        tx_div_cnt <= current_div;
                        tx_bit_cnt <= 3'd0;
                    end else begin
                        tx_div_cnt <= tx_div_cnt - 1'b1;
                    end
                end

                // State 2: Transmit 8 Data Bits (LSB first)
                3'd2: begin
                    tx_out <= tx_shift[0];
                    if (tx_div_cnt == 16'd1) begin
                        tx_shift   <= {1'b0, tx_shift[7:1]};
                        tx_div_cnt <= current_div;
                        if (tx_bit_cnt == 3'd7)
                            tx_state <= 3'd3;
                        else
                            tx_bit_cnt <= tx_bit_cnt + 1'b1;
                    end else begin
                        tx_div_cnt <= tx_div_cnt - 1'b1;
                    end
                end

                // State 3: Transmit Stop Bit (logic high for 1 baud period)
                3'd3: begin
                    tx_out <= 1'b1;
                    if (tx_div_cnt == 16'd1) begin
                        tx_state <= 3'd0;
                    end else begin
                        tx_div_cnt <= tx_div_cnt - 1'b1;
                    end
                end

                default: tx_state <= 3'd0;
            endcase
        end
    end

    // -------------------------------------------------------------------------
    // Serial Receiver (RX) Two-Flop Synchronizer & State Machine
    // -------------------------------------------------------------------------
    reg rx_s1, rx_s2;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            {rx_s2, rx_s1} <= 2'b11;
        end else begin
            {rx_s2, rx_s1} <= {rx_s1, uart_rx};
        end
    end

    reg [2:0]  rx_state;
    reg [15:0] rx_div_cnt;
    reg [2:0]  rx_bit_cnt;
    reg [7:0]  rx_shift;
    reg        r_rx_push;

    assign rx_push      = r_rx_push;
    assign rx_push_data = rx_shift;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rx_state     <= 3'd0;
            rx_div_cnt   <= 16'd0;
            rx_bit_cnt   <= 3'd0;
            rx_shift     <= 8'd0;
            r_rx_push    <= 1'b0;
            rx_frame_err <= 1'b0;
        end else begin
            if (status_w1c && wdata[6])
                rx_frame_err <= 1'b0;   // W1C (a new error in the same cycle wins below)
            r_rx_push <= 1'b0; // Default pulse deassertion

            case (rx_state)
                // State 0: Await Falling Edge Indicating Start Bit
                3'd0: begin
                    if (!rx_s2) begin
                        rx_state   <= 3'd1;
                        // Sample mid-bit: delay by half of a baud period
                        rx_div_cnt <= {1'b0, current_div[15:1]};
                    end
                end

                // State 1: Validate Start Bit at Mid-Bit Center
                3'd1: begin
                    if (rx_div_cnt == 16'd1) begin
                        if (!rx_s2) begin
                            // Legitimate start bit detected; transition to sample data bits
                            rx_state   <= 3'd2;
                            rx_div_cnt <= current_div;
                            rx_bit_cnt <= 3'd0;
                        end else begin
                            // False glitch detection; abort back to idle
                            rx_state   <= 3'd0;
                        end
                    end else begin
                        rx_div_cnt <= rx_div_cnt - 1'b1;
                    end
                end

                // State 2: Sample 8 Data Bits at Mid-Bit Centers
                3'd2: begin
                    if (rx_div_cnt == 16'd1) begin
                        rx_shift   <= {rx_s2, rx_shift[7:1]};
                        rx_div_cnt <= current_div;
                        if (rx_bit_cnt == 3'd7)
                            rx_state <= 3'd3;
                        else
                            rx_bit_cnt <= rx_bit_cnt + 1'b1;
                    end else begin
                        rx_div_cnt <= rx_div_cnt - 1'b1;
                    end
                end

                // State 3: Validate Stop Bit
                3'd3: begin
                    if (rx_div_cnt == 16'd1) begin
                        rx_state <= 3'd0;
                        if (rx_s2) begin
                            // Stop bit valid (logic high): push received byte into RX FIFO
                            r_rx_push <= 1'b1;
                        end else begin
                            // Framing error: stop bit was logic low
                            rx_frame_err <= 1'b1;
                        end
                    end else begin
                        rx_div_cnt <= rx_div_cnt - 1'b1;
                    end
                end

                default: rx_state <= 3'd0;
            endcase
        end
    end

    // -------------------------------------------------------------------------
    // Combinational Register Read Process
    // -------------------------------------------------------------------------
    always @(*) begin
        rdata = 32'd0;
        if (re) begin
            case (addr)
                4'h4:    rdata = {24'd0, rx_fifo[rx_head]};
                4'h8:    rdata = {24'd0, rx_overrun, rx_frame_err, rx_full, rx_empty, tx_full, tx_empty, rx_valid, tx_busy};
                4'hC:    rdata = {16'd0, baud_div};
                default: rdata = 32'd0;
            endcase
        end
    end

endmodule
