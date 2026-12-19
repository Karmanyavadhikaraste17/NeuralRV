// =============================================================================
// nrv_dot4_wb.v -- NeuralRV loose-coupled INT8 dot-product peripheral
// -----------------------------------------------------------------------------
// Wishbone B4 classic slave, 32-bit, word addressed (LiteX convention:
// adr is a WORD address, i.e. byte_addr[31:2]). Single-cycle registered ack.
// Same datapath as cfu.v (nrv_dot4_core), so the loose-vs-tight comparison
// isolates the coupling cost.
//
// Register map (byte offsets from the peripheral base):
//   0x00  X       W   latch 4 x int8 activations
//   0x04  W_MAC   W   acc += dot(X, wdata)              (op 0)
//   0x08  W_CLR   W   acc  = dot(X, wdata)              (op 1)
//   0x0C  ACC     R   accumulator      W: acc = wdata   (op 2 / op 3)
//   0x10  OFF     RW  input offset (-x_zp), 9-bit signed (op 4)
//   0x14  -           reserved
//   0x18  ID      R   0x4E52_4434 ("NRD4")
// A program does, per 4 MACs: sw X ; sw W_MAC  (2 uncached stores)
// and once per output row: lw ACC.
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module nrv_dot4_wb (
    input  wire        clk,
    input  wire        rst,
    input  wire [29:0] wb_adr,
    input  wire [31:0] wb_dat_w,
    output reg  [31:0] wb_dat_r,
    input  wire [3:0]  wb_sel,
    input  wire        wb_cyc,
    input  wire        wb_stb,
    output reg         wb_ack,
    input  wire        wb_we,
    input  wire [2:0]  wb_cti,
    input  wire [1:0]  wb_bte,
    output wire        wb_err
);
    assign wb_err = 1'b0;

    reg  [31:0] x_reg;
    wire [2:0]  reg_idx = wb_adr[2:0];
    wire        req     = wb_cyc & wb_stb & ~wb_ack;
    wire        wr      = req &  wb_we;

    reg         op_valid;
    reg  [2:0]  op;
    always @(*) begin
        op_valid = 1'b0;
        op       = 3'd2;
        if (wr) begin
            case (reg_idx)
                3'd1: begin op_valid = 1'b1; op = 3'd0; end
                3'd2: begin op_valid = 1'b1; op = 3'd1; end
                3'd3: begin op_valid = 1'b1; op = 3'd3; end
                3'd4: begin op_valid = 1'b1; op = 3'd4; end
                default: ;
            endcase
        end
    end

    wire [31:0] acc_q;
    wire [8:0]  off_q;
    nrv_dot4_core u_core (
        .clk      (clk),
        .rst      (rst),
        .op_valid (op_valid),
        .op       (op),
        .x        (x_reg),
        .w        (wb_dat_w),
        .v        (wb_dat_w),
        .result   (),
        .acc_q    (acc_q),
        .off_q    (off_q)
    );

    always @(posedge clk) begin
        if (rst) begin
            wb_ack   <= 1'b0;
            wb_dat_r <= 32'd0;
            x_reg    <= 32'd0;
        end else begin
            wb_ack <= req;
            if (wr && reg_idx == 3'd0) x_reg <= wb_dat_w;
            if (req && !wb_we) begin
                case (reg_idx)
                    3'd0:    wb_dat_r <= x_reg;
                    3'd3:    wb_dat_r <= acc_q;
                    3'd4:    wb_dat_r <= {{23{off_q[8]}}, off_q};
                    3'd6:    wb_dat_r <= 32'h4E52_4434;
                    default: wb_dat_r <= 32'd0;
                endcase
            end
        end
    end

    wire unused = &{1'b0, wb_sel, wb_cti, wb_bte, wb_adr[29:3]};
endmodule

`default_nettype wire
