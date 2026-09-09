module timer (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        we,
    input  wire        re,
    input  wire [3:0]  addr,
    input  wire [31:0] wdata,
    output reg  [31:0] rdata,
    output wire        irq
);

    reg [63:0] mtime;
    reg [63:0] mtimecmp;

    assign irq = (mtime >= mtimecmp);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            mtime <= 64'd0;
            mtimecmp <= 64'hFFFF_FFFF_FFFF_FFFF;
        end else begin
            mtime <= mtime + 64'd1;
            if (we) begin
                case (addr)
                    4'h0: mtime[31:0]     <= wdata;
                    4'h4: mtime[63:32]    <= wdata;
                    4'h8: mtimecmp[31:0]  <= wdata;
                    4'hC: mtimecmp[63:32] <= wdata;
                    default: ;
                endcase
            end
        end
    end

    always @(*) begin
        rdata = 32'd0;
        if (re) begin
            case (addr)
                4'h0: rdata = mtime[31:0];
                4'h4: rdata = mtime[63:32];
                4'h8: rdata = mtimecmp[31:0];
                4'hC: rdata = mtimecmp[63:32];
                default: rdata = 32'd0;
            endcase
        end
    end

endmodule
