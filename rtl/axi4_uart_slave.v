// =============================================================================
// Module Name:   axi4_uart_slave
// Subsystem:     Peripheral Subsystem / UART AXI4 Slave Wrapper
// Architecture:  Full AXI4 Single-Beat Serial Interface Bus Slave
// Purpose:       Adapts the full-duplex UART core (uart.v) to the AXI4 crossbar
//                interconnect (Slave 2 at 0x8000_1000). Features decoupled AW and
//                W write phase acceptance, single-beat AR and R read phase management,
//                register address/data routing, transaction ID preservation, and
//                interrupt signal forwarding to the RISC-V core.
// Clock/Reset:   - clk:   Bus system clock
//                - rst_n: Asynchronous active-low reset
// Interfaces:    - AXI4 Slave Write Channels (AW, W, B)
//                - AXI4 Slave Read Channels (AR, R)
//                - Serial pins: uart_tx, uart_rx
//                - Interrupt: irq
// Parameters:    - CLK_FREQ:   Clock frequency in Hz (default 100,000,000)
//                - BAUD_RATE:  Baud rate in bps (default 115200)
//                - FIFO_DEPTH: Depth of UART FIFOs (default 8)
//                - ID_WIDTH:   AXI transaction ID bit width (default 4)
// =============================================================================

`timescale 1ns/1ps

module axi4_uart_slave #(
    parameter CLK_FREQ   = 100_000_000, // System clock frequency
    parameter BAUD_RATE  = 115200,      // Default communication baud rate
    parameter FIFO_DEPTH = 8,           // Internal FIFO depth
    parameter ID_WIDTH   = 4            // AXI ID width
) (
    input  wire                   clk,        // System clock
    input  wire                   rst_n,      // Asynchronous active-low reset

    // =========================================================================
    // AXI4 Slave Write Channels
    // =========================================================================
    input  wire [ID_WIDTH-1:0]    S_AWID,
    input  wire [31:0]            S_AWADDR,
    input  wire [7:0]             S_AWLEN,
    input  wire [2:0]             S_AWSIZE,
    input  wire [1:0]             S_AWBURST,
    input  wire                   S_AWLOCK,
    input  wire [3:0]             S_AWCACHE,
    input  wire [2:0]             S_AWPROT,
    input  wire [3:0]             S_AWQOS,
    input  wire                   S_AWVALID,
    output reg                    S_AWREADY,

    input  wire [31:0]            S_WDATA,
    input  wire [3:0]             S_WSTRB,
    input  wire                   S_WLAST,
    input  wire                   S_WVALID,
    output reg                    S_WREADY,

    output reg  [ID_WIDTH-1:0]    S_BID,
    output wire [1:0]             S_BRESP,
    output reg                    S_BVALID,
    input  wire                   S_BREADY,

    // =========================================================================
    // AXI4 Slave Read Channels
    // =========================================================================
    input  wire [ID_WIDTH-1:0]    S_ARID,
    input  wire [31:0]            S_ARADDR,
    input  wire [7:0]             S_ARLEN,
    input  wire [2:0]             S_ARSIZE,
    input  wire [1:0]             S_ARBURST,
    input  wire                   S_ARLOCK,
    input  wire [3:0]             S_ARCACHE,
    input  wire [2:0]             S_ARPROT,
    input  wire [3:0]             S_ARQOS,
    input  wire                   S_ARVALID,
    output reg                    S_ARREADY,

    output reg  [ID_WIDTH-1:0]    S_RID,
    output wire [31:0]            S_RDATA,
    output wire [1:0]             S_RRESP,
    output wire                   S_RLAST,
    output reg                    S_RVALID,
    input  wire                   S_RREADY,

    // =========================================================================
    // Physical UART Serial Lines & Interrupt
    // =========================================================================
    output wire                   uart_tx,    // Serial transmit data line
    input  wire                   uart_rx,    // Serial receive data line
    output wire                   irq         // Interrupt line to CPU core
);

    // -------------------------------------------------------------------------
    // Decoupled Write Channel Handshake Tracking
    // -------------------------------------------------------------------------
    reg        aw_handled;
    reg        w_handled;
    reg [31:0] aw_addr_reg;
    reg [31:0] wdata_reg;
    reg [3:0]  wstrb_reg;
    reg [ID_WIDTH-1:0] aw_id_reg;
    reg        we_pulse;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            S_AWREADY   <= 1'b0;
            S_WREADY    <= 1'b0;
            S_BVALID    <= 1'b0;
            S_BID       <= {ID_WIDTH{1'b0}};
            aw_handled  <= 1'b0;
            w_handled   <= 1'b0;
            we_pulse    <= 1'b0;
            aw_addr_reg <= 32'd0;
            wdata_reg   <= 32'd0;
            wstrb_reg   <= 4'h0;
            aw_id_reg   <= {ID_WIDTH{1'b0}};
        end else begin
            // Accept Write Address phase independently
            if (S_AWVALID && !S_AWREADY && !aw_handled) begin
                S_AWREADY   <= 1'b1;
                aw_handled  <= 1'b1;
                aw_addr_reg <= S_AWADDR;
                aw_id_reg   <= S_AWID;
            end else begin
                S_AWREADY   <= 1'b0;
            end
            
            // Accept Write Data phase independently
            if (S_WVALID && !S_WREADY && !w_handled) begin
                S_WREADY  <= 1'b1;
                w_handled <= 1'b1;
                wdata_reg <= S_WDATA;
                wstrb_reg <= S_WSTRB;
            end else begin
                S_WREADY  <= 1'b0;
            end

            // Generate single-cycle write strobe once both phases are captured
            if (aw_handled && w_handled && !we_pulse && !S_BVALID) begin
                we_pulse <= 1'b1;
            end else begin
                we_pulse <= 1'b0;
            end

            // Assert B channel response on write commit
            if (we_pulse) begin
                S_BVALID   <= 1'b1;
                S_BID      <= aw_id_reg;
                aw_handled <= 1'b0;
                w_handled  <= 1'b0;
            end else if (S_BVALID && S_BREADY) begin
                S_BVALID   <= 1'b0;
            end
        end
    end

    assign S_BRESP = 2'b00; // Return OKAY response

    // -------------------------------------------------------------------------
    // Decoupled Read Channel Handshake Tracking
    // -------------------------------------------------------------------------
    reg        ar_handled;
    reg [31:0] ar_addr_reg;
    reg        re_pulse;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            S_ARREADY   <= 1'b0;
            S_RVALID    <= 1'b0;
            S_RID       <= {ID_WIDTH{1'b0}};
            ar_handled  <= 1'b0;
            ar_addr_reg <= 32'd0;
            re_pulse    <= 1'b0;
        end else begin
            if (S_ARVALID && !S_ARREADY && !ar_handled) begin
                S_ARREADY   <= 1'b1;
                ar_handled  <= 1'b1;
                ar_addr_reg <= S_ARADDR;
                S_RID       <= S_ARID;
                re_pulse    <= 1'b1;
            end else begin
                S_ARREADY   <= 1'b0;
                re_pulse    <= 1'b0;
            end
            
            if (ar_handled && !S_RVALID) begin
                S_RVALID <= 1'b1;
            end else if (S_RVALID && S_RREADY) begin
                S_RVALID   <= 1'b0;
                ar_handled <= 1'b0;
            end
        end
    end

    assign S_RRESP = 2'b00; // Return OKAY response
    assign S_RLAST = 1'b1;  // Single-beat read transaction

    // -------------------------------------------------------------------------
    // Core Address and Data Routing
    // -------------------------------------------------------------------------
    wire        we    = we_pulse;
    wire        re    = re_pulse;
    wire [3:0]  addr  = we ? aw_addr_reg[3:0] : ar_addr_reg[3:0];
    wire [31:0] wdata = wdata_reg;
    wire [31:0] uart_rdata;

    // Register read data pipeline staging
    reg [31:0] S_RDATA_reg;
    always @(posedge clk) begin
        if (re_pulse)
            S_RDATA_reg <= uart_rdata;
    end
    assign S_RDATA = S_RDATA_reg;

    // Instantiate Full-Duplex UART Core
    uart #(
        .CLK_FREQ(CLK_FREQ),
        .BAUD_RATE(BAUD_RATE),
        .FIFO_DEPTH(FIFO_DEPTH)
    ) u_uart (
        .clk(clk),
        .rst_n(rst_n),
        .we(we),
        .re(re),
        .addr(addr),
        .wdata(wdata),
        .wstrb(wstrb_reg),
        .rdata(uart_rdata),
        .uart_tx(uart_tx),
        .uart_rx(uart_rx),
        .irq(irq)
    );

endmodule
