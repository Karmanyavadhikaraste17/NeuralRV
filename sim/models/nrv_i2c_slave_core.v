// =============================================================================
// nrv_i2c_slave_core.v - behavioural I2C slave engine for simulation models
// (sim only; used by ina226_model.v and adxl345_model.v, Dec 2026).
//
// Sampled design: SCL/SDA are sampled with the testbench clock (which must be
// much faster than SCL - true for the bit-banged master of sdk/drivers/i2c_soft.c).
// Detects START / repeated START / STOP, matches the 7-bit address, ACKs
// address and written bytes, and shifts out read bytes MSB first. The device
// model sees a byte interface:
//   wr_o    pulse, wr_data/wr_index valid: byte written by the master
//           (wr_index 0 = first byte after the address = register pointer)
//   rd_req  pulse: the core has just latched rd_data (combinational from the
//           device) as the next byte to send; the device advances its pointer
//   start_o / stop_o pulses
// sda_low = 1 pulls the open-drain SDA line low.
// =============================================================================
`timescale 1ns/1ps
module nrv_i2c_slave_core #(
    parameter [6:0] ADDR = 7'h40
) (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       scl,
    input  wire       sda,
    output reg        sda_low,
    output reg        start_o,
    output reg        stop_o,
    output reg        wr_o,
    output reg  [7:0] wr_data,
    output reg  [7:0] wr_index,
    output reg        rd_req,
    input  wire [7:0] rd_data
);
    localparam IDLE = 3'd0, ADR = 3'd1, ADR_ACK = 3'd2, WR = 3'd3, WR_ACK = 3'd4, RD = 3'd5, RD_ACK = 3'd6;
    reg [2:0] st;
    reg       scl_q, sda_q, rw, mack;
    reg [3:0] cnt;
    reg [7:0] sh, tx;

    wire scl_r = scl & ~scl_q;
    wire scl_f = ~scl & scl_q;
    wire cond_start = scl & scl_q & sda_q & ~sda;
    wire cond_stop  = scl & scl_q & ~sda_q & sda;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            st <= IDLE; scl_q <= 1'b1; sda_q <= 1'b1; sda_low <= 1'b0;
            start_o <= 1'b0; stop_o <= 1'b0; wr_o <= 1'b0; rd_req <= 1'b0;
            wr_data <= 8'd0; wr_index <= 8'd0; rw <= 1'b0; mack <= 1'b0;
            cnt <= 4'd0; sh <= 8'd0; tx <= 8'd0;
        end else begin
            scl_q <= scl; sda_q <= sda;
            start_o <= 1'b0; stop_o <= 1'b0; wr_o <= 1'b0; rd_req <= 1'b0;
            if (cond_start) begin
                st <= ADR; cnt <= 4'd0; sda_low <= 1'b0; start_o <= 1'b1;
            end else if (cond_stop) begin
                st <= IDLE; sda_low <= 1'b0; stop_o <= 1'b1;
            end else begin
                case (st)
                    ADR: if (scl_r) begin
                             sh <= {sh[6:0], sda}; cnt <= cnt + 4'd1;
                         end else if (scl_f && cnt == 4'd8) begin
                             if (sh[7:1] == ADDR) begin
                                 sda_low <= 1'b1; rw <= sh[0]; st <= ADR_ACK;
                             end else st <= IDLE;
                         end
                    ADR_ACK: if (scl_f) begin
                             cnt <= 4'd0;
                             if (!rw) begin
                                 sda_low <= 1'b0; wr_index <= 8'd0; st <= WR;
                             end else begin
                                 tx <= rd_data; sda_low <= ~rd_data[7]; rd_req <= 1'b1; st <= RD;
                             end
                         end
                    WR: if (scl_r) begin
                            sh <= {sh[6:0], sda}; cnt <= cnt + 4'd1;
                        end else if (scl_f && cnt == 4'd8) begin
                            wr_o <= 1'b1; wr_data <= sh; sda_low <= 1'b1; st <= WR_ACK;
                        end
                    WR_ACK: if (scl_f) begin
                            sda_low <= 1'b0; cnt <= 4'd0; wr_index <= wr_index + 8'd1; st <= WR;
                        end
                    RD: if (scl_f) begin
                            if (cnt == 4'd7) begin
                                sda_low <= 1'b0; st <= RD_ACK;
                            end else begin
                                sda_low <= ~tx[6]; tx <= {tx[6:0], 1'b0};
                            end
                            cnt <= cnt + 4'd1;
                        end
                    RD_ACK: if (scl_r) begin
                            mack <= ~sda;
                        end else if (scl_f) begin
                            if (mack) begin
                                tx <= rd_data; sda_low <= ~rd_data[7]; rd_req <= 1'b1; cnt <= 4'd0; st <= RD;
                            end else begin
                                sda_low <= 1'b0; st <= IDLE;
                            end
                        end
                    default: ;
                endcase
            end
        end
    end
endmodule
