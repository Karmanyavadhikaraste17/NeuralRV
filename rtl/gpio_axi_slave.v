// -----------------------------------------------------------------------
// gpio_axi_slave.v
//
// AXI4-Lite read/write slave wrapper around the plain gpio.v peripheral
// (unchanged from Phase 1 / original GPIO design). gpio.v's read is
// combinational (correct for a tiny control/status register block, not
// a candidate for Block RAM), so this wrapper registers RVALID/RDATA by
// one cycle to present the SAME timing as every other AXI4-Lite slave
// in this SoC (imem, data_mem) - keeping the master bridge simple and
// uniform regardless of which slave answered.
// -----------------------------------------------------------------------
module gpio_axi_slave #(
    parameter WIDTH = 32
) (
    input  wire        clk,
    input  wire        rst_n,

    input  wire [31:0] S_AWADDR,
    input  wire        S_AWVALID,
    output wire         S_AWREADY,

    input  wire [31:0] S_WDATA,
    input  wire [3:0]  S_WSTRB,
    input  wire        S_WVALID,
    output wire         S_WREADY,

    output wire [1:0]  S_BRESP,
    output reg          S_BVALID,
    input  wire         S_BREADY,

    input  wire [31:0] S_ARADDR,
    input  wire        S_ARVALID,
    output wire         S_ARREADY,

    output reg  [31:0] S_RDATA,
    output wire [1:0]  S_RRESP,
    output reg          S_RVALID,
    input  wire         S_RREADY,

    output wire [WIDTH-1:0] gpio_oe,
    output wire [WIDTH-1:0] gpio_out,
    input  wire [WIDTH-1:0] gpio_in
);
    assign S_AWREADY = !S_BVALID || S_BREADY;
    assign S_WREADY  = !S_BVALID || S_BREADY;
    assign S_ARREADY = !S_RVALID || S_RREADY;
    assign S_BRESP   = 2'b00;
    assign S_RRESP   = 2'b00;

    wire do_write = S_AWVALID & S_AWREADY & S_WVALID & S_WREADY;
    wire do_read  = S_ARVALID & S_ARREADY;

    wire [31:0] gpio_rdata_c;

    gpio #(.WIDTH(WIDTH)) u_gpio (
        .clk(clk), .rst_n(rst_n),
        .we(do_write),
        .re(do_read),
        .addr(do_write ? S_AWADDR[3:0] : S_ARADDR[3:0]),
        .wdata(S_WDATA),
        .rdata(gpio_rdata_c),
        .gpio_oe(gpio_oe),
        .gpio_out(gpio_out),
        .gpio_in(gpio_in)
    );

    // Hold BVALID/RVALID until BREADY/RREADY is seen. "New request
    // accepted" is checked BEFORE "clear" so back-to-back requests (old
    // response consumed the same cycle a new one arrives) don't glitch.
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            S_BVALID <= 1'b0;
            S_RVALID <= 1'b0;
            S_RDATA  <= 32'd0;
        end else begin
            if (do_write)                  S_BVALID <= 1'b1;
            else if (S_BVALID && S_BREADY) S_BVALID <= 1'b0;

            if (do_read) begin
                S_RVALID <= 1'b1;
                S_RDATA  <= gpio_rdata_c;
            end else if (S_RVALID && S_RREADY) begin
                S_RVALID <= 1'b0;
            end
        end
    end
endmodule
