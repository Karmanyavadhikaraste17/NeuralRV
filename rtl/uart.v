module uart #(
    parameter CLK_FREQ   = 100_000_000,
    parameter BAUD_RATE  = 115200,
    parameter FIFO_DEPTH = 8
) (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        we,
    input  wire        re,
    input  wire [3:0]  addr,
    input  wire [31:0] wdata,
    output reg  [31:0] rdata,
    output wire        uart_tx,
    input  wire        uart_rx,
    output wire        irq
);

    localparam DIV_DEFAULT = CLK_FREQ / BAUD_RATE;
    reg [15:0] baud_div;
    wire [15:0] current_div = (baud_div == 16'd0) ? DIV_DEFAULT[15:0] : baud_div;

    // Registers
    reg [7:0] tx_fifo [0:FIFO_DEPTH-1];
    reg [7:0] rx_fifo [0:FIFO_DEPTH-1];
    reg [7:0] tx_count, tx_head, tx_tail;
    reg [7:0] rx_count, rx_head, rx_tail;
    reg rx_overrun, rx_frame_err;
    
    wire tx_full  = (tx_count == FIFO_DEPTH);
    wire tx_empty = (tx_count == 0);
    wire rx_full  = (rx_count == FIFO_DEPTH);
    wire rx_empty = (rx_count == 0);
    wire rx_valid = !rx_empty;
    assign irq = rx_valid;

    wire tx_push = we && (addr == 4'h0) && !tx_full;
    wire rx_pop  = re && (addr == 4'h4) && !rx_empty;
    wire tx_pop;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            baud_div <= 16'd0;
        end else if (we && addr == 4'hC) begin
            baud_div <= wdata[15:0];
        end
    end

    // FIFO Pointers
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            tx_count <= 8'd0; tx_head <= 8'd0; tx_tail <= 8'd0;
        end else begin
            case ({tx_push, tx_pop})
                2'b10: begin tx_count <= tx_count + 1'b1; tx_tail <= (tx_tail == FIFO_DEPTH-1) ? 8'd0 : tx_tail + 1'b1; end
                2'b01: begin tx_count <= tx_count - 1'b1; tx_head <= (tx_head == FIFO_DEPTH-1) ? 8'd0 : tx_head + 1'b1; end
                2'b11: begin tx_tail <= (tx_tail == FIFO_DEPTH-1) ? 8'd0 : tx_tail + 1'b1; tx_head <= (tx_head == FIFO_DEPTH-1) ? 8'd0 : tx_head + 1'b1; end
                default: ;
            endcase
        end
    end
    always @(posedge clk) if (tx_push) tx_fifo[tx_tail] <= wdata[7:0];

    wire rx_push;
    wire [7:0] rx_push_data;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rx_count <= 8'd0; rx_head <= 8'd0; rx_tail <= 8'd0; rx_overrun <= 1'b0;
        end else begin
            if (rx_push && rx_full) rx_overrun <= 1'b1;
            case ({rx_push && !rx_full, rx_pop})
                2'b10: begin rx_count <= rx_count + 1'b1; rx_tail <= (rx_tail == FIFO_DEPTH-1) ? 8'd0 : rx_tail + 1'b1; end
                2'b01: begin rx_count <= rx_count - 1'b1; rx_head <= (rx_head == FIFO_DEPTH-1) ? 8'd0 : rx_head + 1'b1; end
                2'b11: begin rx_tail <= (rx_tail == FIFO_DEPTH-1) ? 8'd0 : rx_tail + 1'b1; rx_head <= (rx_head == FIFO_DEPTH-1) ? 8'd0 : rx_head + 1'b1; end
                default: ;
            endcase
        end
    end
    always @(posedge clk) if (rx_push && !rx_full) rx_fifo[rx_tail] <= rx_push_data;

    // TX state machine
    reg [2:0] tx_state;
    reg [15:0] tx_div_cnt;
    reg [2:0] tx_bit_cnt;
    reg [7:0] tx_shift;
    reg tx_out;
    assign uart_tx = tx_out;
    wire tx_pop_internal = (tx_state == 0) && !tx_empty;
    assign tx_pop = tx_pop_internal;
    wire tx_busy = (tx_state != 0) || !tx_empty;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            tx_state <= 0;
            tx_div_cnt <= 0;
            tx_bit_cnt <= 0;
            tx_shift <= 0;
            tx_out <= 1'b1;
        end else begin
            case (tx_state)
                0: begin
                    tx_out <= 1'b1;
                    if (!tx_empty) begin
                        tx_shift <= tx_fifo[tx_head];
                        tx_state <= 1;
                        tx_div_cnt <= current_div;
                    end
                end
                1: begin // Start bit
                    tx_out <= 1'b0;
                    if (tx_div_cnt == 16'd1) begin
                        tx_state <= 2;
                        tx_div_cnt <= current_div;
                        tx_bit_cnt <= 0;
                    end else tx_div_cnt <= tx_div_cnt - 1'b1;
                end
                2: begin // Data bits
                    tx_out <= tx_shift[0];
                    if (tx_div_cnt == 16'd1) begin
                        tx_shift <= {1'b0, tx_shift[7:1]};
                        tx_div_cnt <= current_div;
                        if (tx_bit_cnt == 3'd7) tx_state <= 3;
                        else tx_bit_cnt <= tx_bit_cnt + 1'b1;
                    end else tx_div_cnt <= tx_div_cnt - 1'b1;
                end
                3: begin // Stop bit
                    tx_out <= 1'b1;
                    if (tx_div_cnt == 16'd1) tx_state <= 0;
                    else tx_div_cnt <= tx_div_cnt - 1'b1;
                end
            endcase
        end
    end

    // RX sync & state machine
    reg rx_s1, rx_s2;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) {rx_s2, rx_s1} <= 2'b11;
        else {rx_s2, rx_s1} <= {rx_s1, uart_rx};
    end

    reg [2:0] rx_state;
    reg [15:0] rx_div_cnt;
    reg [2:0] rx_bit_cnt;
    reg [7:0] rx_shift;
    reg r_rx_push;
    assign rx_push = r_rx_push;
    assign rx_push_data = rx_shift;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rx_state <= 0;
            rx_div_cnt <= 0;
            rx_bit_cnt <= 0;
            rx_shift <= 0;
            r_rx_push <= 0;
            rx_frame_err <= 0;
        end else begin
            r_rx_push <= 0;
            case (rx_state)
                0: begin // Idle
                    if (!rx_s2) begin
                        rx_state <= 1;
                        rx_div_cnt <= {1'b0, current_div[15:1]};
                    end
                end
                1: begin // Start bit
                    if (rx_div_cnt == 16'd1) begin
                        if (!rx_s2) begin
                            rx_state <= 2;
                            rx_div_cnt <= current_div;
                            rx_bit_cnt <= 0;
                        end else rx_state <= 0;
                    end else rx_div_cnt <= rx_div_cnt - 1'b1;
                end
                2: begin // Data bits
                    if (rx_div_cnt == 16'd1) begin
                        rx_shift <= {rx_s2, rx_shift[7:1]};
                        rx_div_cnt <= current_div;
                        if (rx_bit_cnt == 3'd7) rx_state <= 3;
                        else rx_bit_cnt <= rx_bit_cnt + 1'b1;
                    end else rx_div_cnt <= rx_div_cnt - 1'b1;
                end
                3: begin // Stop bit
                    if (rx_div_cnt == 16'd1) begin
                        rx_state <= 0;
                        if (rx_s2) r_rx_push <= 1'b1;
                        else rx_frame_err <= 1'b1;
                    end else rx_div_cnt <= rx_div_cnt - 1'b1;
                end
            endcase
        end
    end

    always @(*) begin
        rdata = 32'd0;
        if (re) begin
            case (addr)
                4'h4: rdata = {24'd0, rx_fifo[rx_head]};
                4'h8: rdata = {24'd0, rx_overrun, rx_frame_err, rx_full, rx_empty, tx_full, tx_empty, rx_valid, tx_busy};
                4'hC: rdata = {16'd0, baud_div};
                default: rdata = 32'd0;
            endcase
        end
    end

endmodule
