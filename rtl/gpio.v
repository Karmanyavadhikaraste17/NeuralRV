// -----------------------------------------------------------------------
// gpio.v - memory-mapped GPIO peripheral
//
// Register map (word offsets from the peripheral's base address):
//   0x0  GPIO_DIR   RW   1 = pin drives out, 0 = pin is a high-Z input
//   0x4  GPIO_OUT   RW   value driven on pins where DIR=1
//   0x8  GPIO_IN    RO   synchronized value sampled on every pin
//
// `gpio_pins` is a true bidirectional (inout) bus so it can connect
// directly to FPGA top-level pins for LEDs, buttons, or any sensor that
// uses simple digital I/O (push-pull outputs or digital sensor inputs).
// Analog/I2C/SPI sensors would sit behind their own peripheral, but this
// gives a working push-button / digital-sensor / LED proof of concept.
// -----------------------------------------------------------------------
module gpio #(
    parameter WIDTH = 32
) (
    input  wire              clk,
    input  wire              rst_n,

    // memory-mapped bus
    input  wire               we,
    input  wire               re,
    input  wire [3:0]         addr,     // byte offset: 0x0/0x4/0x8
    input  wire [31:0]        wdata,
    output reg  [31:0]        rdata,

    // ---------------------------------------------------------------
    // Physical pin interface - OE / DOUT / DIN triplet.
    //
    // This peripheral is board-agnostic: it never touches a real
    // "inout" pin directly. It only exposes what it wants to drive
    // (gpio_out), whether it wants to drive it (gpio_oe), and what it
    // sees on the line (gpio_in). The actual tri-state pad buffering -
    // and the decision of which bits are genuinely bidirectional vs.
    // hardwired to a dedicated input/output pin on a given board - is
    // made exactly once, at the true chip/board boundary (fpga_top).
    // This is the same split used by real GPIO IP (e.g. ARM PL061,
    // Xilinx AXI GPIO): the core never instantiates the pad itself.
    // ---------------------------------------------------------------
    output wire [WIDTH-1:0]   gpio_oe,   // 1 = drive gpio_out onto the pin
    output wire [WIDTH-1:0]   gpio_out,  // value to drive when gpio_oe=1
    input  wire [WIDTH-1:0]   gpio_in    // synchronizer input, sampled from the pin
);
    reg [WIDTH-1:0] dir_reg;   // 1 = output
    reg [WIDTH-1:0] out_reg;

    reg [WIDTH-1:0] in_sync0, in_sync1; // 2-flop synchronizer

    // ---------------------------------------------------------------
    // Register writes
    // ---------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            dir_reg <= {WIDTH{1'b0}};
            out_reg <= {WIDTH{1'b0}};
        end else if (we) begin
            case (addr[3:0])
                4'h0: dir_reg <= wdata[WIDTH-1:0];
                4'h4: out_reg <= wdata[WIDTH-1:0];
                default: ; // GPIO_IN is read-only, ignore writes
            endcase
        end
    end

    // ---------------------------------------------------------------
    // Input synchronizer (cross clock/metastability safety for any
    // asynchronous sensor signal)
    // ---------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            in_sync0 <= {WIDTH{1'b0}};
            in_sync1 <= {WIDTH{1'b0}};
        end else begin
            in_sync0 <= gpio_in;
            in_sync1 <= in_sync0;
        end
    end

    // ---------------------------------------------------------------
    // Drive requests - no tri-state logic here at all. dir_reg IS the
    // output-enable vector and out_reg IS the data; the pad (if one
    // exists for a given bit on a given board) resolves these into an
    // actual inout pin at the top level.
    // ---------------------------------------------------------------
    assign gpio_oe  = dir_reg;
    assign gpio_out = out_reg;

    // ---------------------------------------------------------------
    // Register reads
    // ---------------------------------------------------------------
    always @(*) begin
        case (addr[3:0])
            4'h0: rdata = {{(32-WIDTH){1'b0}}, dir_reg};
            4'h4: rdata = {{(32-WIDTH){1'b0}}, out_reg};
            4'h8: rdata = {{(32-WIDTH){1'b0}}, in_sync1};
            default: rdata = 32'd0;
        endcase
    end

endmodule
