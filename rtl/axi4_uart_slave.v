module axi4_uart_slave #(
    parameter CLK_FREQ   = 100_000_000,
    parameter BAUD_RATE  = 115200,
    parameter FIFO_DEPTH = 8,
    parameter ID_WIDTH   = 4
) (
    input wire clk,
    input wire rst_n,

    // AW channel
    input  wire [ID_WIDTH-1:0] S_AWID,
    input  wire [31:0]         S_AWADDR,
    input  wire [7:0]          S_AWLEN,
    input  wire [2:0]          S_AWSIZE,
    input  wire [1:0]          S_AWBURST,
    input  wire                S_AWLOCK,
    input  wire [3:0]          S_AWCACHE,
    input  wire [2:0]          S_AWPROT,
    input  wire [3:0]          S_AWQOS,
    input  wire                S_AWVALID,
    output reg                 S_AWREADY,

    // W channel
    input  wire [31:0]         S_WDATA,
    input  wire [3:0]          S_WSTRB,
    input  wire                S_WLAST,
    input  wire                S_WVALID,
    output reg                 S_WREADY,

    // B channel
    output reg  [ID_WIDTH-1:0] S_BID,
    output wire [1:0]          S_BRESP,
    output reg                 S_BVALID,
    input  wire                S_BREADY,

    // AR channel
    input  wire [ID_WIDTH-1:0] S_ARID,
    input  wire [31:0]         S_ARADDR,
    input  wire [7:0]          S_ARLEN,
    input  wire [2:0]          S_ARSIZE,
    input  wire [1:0]          S_ARBURST,
    input  wire                S_ARLOCK,
    input  wire [3:0]          S_ARCACHE,
    input  wire [2:0]          S_ARPROT,
    input  wire [3:0]          S_ARQOS,
    input  wire                S_ARVALID,
    output reg                 S_ARREADY,

    // R channel
    output reg  [ID_WIDTH-1:0] S_RID,
    output wire [31:0]         S_RDATA,
    output wire [1:0]          S_RRESP,
    output wire                S_RLAST,
    output reg                 S_RVALID,
    input  wire                S_RREADY,

    // UART pins
    output wire uart_tx,
    input  wire uart_rx,
    output wire irq
);

    // Decoupled AW/W logic
    reg aw_handled;
    reg w_handled;
    reg [31:0] aw_addr_reg;
    reg [31:0] wdata_reg;
    reg [ID_WIDTH-1:0] aw_id_reg;
    reg we_pulse;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            S_AWREADY <= 1'b0;
            S_WREADY  <= 1'b0;
            S_BVALID  <= 1'b0;
            S_BID     <= {ID_WIDTH{1'b0}};
            aw_handled <= 1'b0;
            w_handled  <= 1'b0;
            we_pulse   <= 1'b0;
            aw_addr_reg <= 32'd0;
            wdata_reg <= 32'd0;
            aw_id_reg <= {ID_WIDTH{1'b0}};
        end else begin
            // Accept AW
            if (S_AWVALID && !S_AWREADY && !aw_handled) begin
                S_AWREADY <= 1'b1;
                aw_handled <= 1'b1;
                aw_addr_reg <= S_AWADDR;
                aw_id_reg <= S_AWID;
            end else begin
                S_AWREADY <= 1'b0;
            end
            
            // Accept W
            if (S_WVALID && !S_WREADY && !w_handled) begin
                S_WREADY <= 1'b1;
                w_handled <= 1'b1;
                wdata_reg <= S_WDATA;
            end else begin
                S_WREADY <= 1'b0;
            end

            // Assert write enable pulse
            if (aw_handled && w_handled && !we_pulse && !S_BVALID) begin
                we_pulse <= 1'b1;
            end else begin
                we_pulse <= 1'b0;
            end

            // Complete Write and Send B Response
            if (we_pulse) begin
                S_BVALID <= 1'b1;
                S_BID <= aw_id_reg;
                aw_handled <= 1'b0;
                w_handled <= 1'b0;
            end else if (S_BVALID && S_BREADY) begin
                S_BVALID <= 1'b0;
            end
        end
    end
    assign S_BRESP = 2'b00;

    // Decoupled AR/R logic
    reg ar_handled;
    reg [31:0] ar_addr_reg;
    reg re_pulse;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            S_ARREADY <= 1'b0;
            S_RVALID  <= 1'b0;
            S_RID     <= {ID_WIDTH{1'b0}};
            ar_handled <= 1'b0;
            ar_addr_reg <= 32'd0;
            re_pulse <= 1'b0;
        end else begin
            if (S_ARVALID && !S_ARREADY && !ar_handled) begin
                S_ARREADY <= 1'b1;
                ar_handled <= 1'b1;
                ar_addr_reg <= S_ARADDR;
                S_RID <= S_ARID;
                re_pulse <= 1'b1;
            end else begin
                S_ARREADY <= 1'b0;
                re_pulse <= 1'b0;
            end
            
            if (ar_handled && !S_RVALID) begin
                S_RVALID <= 1'b1;
            end else if (S_RVALID && S_RREADY) begin
                S_RVALID <= 1'b0;
                ar_handled <= 1'b0;
            end
        end
    end
    assign S_RRESP = 2'b00;
    assign S_RLAST = 1'b1;

    wire we = we_pulse;
    wire re = re_pulse;
    wire [3:0] addr = we ? aw_addr_reg[3:0] : ar_addr_reg[3:0];
    wire [31:0] wdata = wdata_reg;
    wire [31:0] uart_rdata;

    reg [31:0] S_RDATA_reg;
    always @(posedge clk) begin
        if (re_pulse) S_RDATA_reg <= uart_rdata;
    end
    assign S_RDATA = S_RDATA_reg;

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
        .rdata(uart_rdata),
        .uart_tx(uart_tx),
        .uart_rx(uart_rx),
        .irq(irq)
    );

endmodule
