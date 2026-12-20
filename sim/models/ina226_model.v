// =============================================================================
// ina226_model.v - behavioural TI INA226 power monitor for simulation (Dec 2026)
//
// I2C address ADDR (default 0x40). Registers (16-bit, MSB first, no auto-increment):
//   00 CONFIG (reset 0x4127; bit 15 = reset)   01 SHUNT  (2.5 uV/LSB)
//   02 BUS (1.25 mV/LSB)   03 POWER (25*I_lsb)   04 CURRENT   05 CALIBRATION
//   06 MASK/ENABLE (bit 3 CVRF, cleared when read)   07 ALERT LIMIT
//   FE manufacturer 0x5449   FF die 0x2260
// The supply current comes from the testbench (i_ua, microamps). It is averaged
// over CONV_CYCLES clocks (+ina_conv=N) (stands in for AVG x conversion time; the CONFIG
// averaging/conversion fields are stored but not modelled) and then converted
// exactly like the datasheet: SHUNT = I*R/2.5uV, CURRENT = SHUNT*CAL/2048,
// POWER = CURRENT*BUS/20000.
// =============================================================================
`timescale 1ns/1ps
module ina226_model #(
    parameter [6:0] ADDR        = 7'h40,
    parameter       SHUNT_MOHM  = 100,      // shunt resistor
    parameter       BUS_MV      = 3300,     // supply voltage seen on VBUS
    parameter       CONV_CYCLES = 25000     // averaging window in clk cycles (1 ms @ 25 MHz); +ina_conv=N overrides
) (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        scl,
    input  wire        sda,
    output wire        sda_low,
    input  wire [31:0] i_ua                 // instantaneous supply current (uA)
);
    wire start_o, stop_o, wr_o, rd_req;
    wire [7:0] wr_data, wr_index;
    reg  [7:0] ptr;
    reg        byte_sel;
    reg [15:0] r_cfg, r_shunt, r_bus, r_pow, r_cur, r_cal, r_mask, r_alert;
    reg [15:0] rsel;
    reg [7:0]  wr_msb;

    always @(*) begin
        case (ptr)
            8'h00: rsel = r_cfg;   8'h01: rsel = r_shunt; 8'h02: rsel = r_bus;  8'h03: rsel = r_pow;
            8'h04: rsel = r_cur;   8'h05: rsel = r_cal;   8'h06: rsel = r_mask; 8'h07: rsel = r_alert;
            8'hFE: rsel = 16'h5449; 8'hFF: rsel = 16'h2260;
            default: rsel = 16'h0000;
        endcase
    end
    wire [7:0] rd_data = byte_sel ? rsel[7:0] : rsel[15:8];

    nrv_i2c_slave_core #(.ADDR(ADDR)) u_core (
        .clk(clk), .rst_n(rst_n), .scl(scl), .sda(sda), .sda_low(sda_low),
        .start_o(start_o), .stop_o(stop_o), .wr_o(wr_o), .wr_data(wr_data), .wr_index(wr_index),
        .rd_req(rd_req), .rd_data(rd_data));

    // conversion engine
    reg [63:0] acc;
    integer    n, conv;
    initial if (!$value$plusargs("ina_conv=%d", conv)) conv = CONV_CYCLES;
    reg signed [31:0] sh_lsb, cur_lsb;
    reg [31:0] pow_lsb;
    reg        cvrf;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            acc <= 0; n <= 0; r_shunt <= 0; r_bus <= 0; r_pow <= 0; r_cur <= 0; cvrf <= 0;
        end else begin
            if (n >= conv - 1) begin
                sh_lsb  = ((acc + i_ua) / conv) * SHUNT_MOHM / 2500;    // uA*mOhm = nV; /2500 nV
                if (sh_lsb > 32767) sh_lsb = 32767;
                cur_lsb = (sh_lsb * $signed({16'd0, r_cal})) / 2048;
                if (cur_lsb > 32767) cur_lsb = 32767;
                r_shunt <= sh_lsb[15:0];
                r_bus   <= (BUS_MV * 4) / 5;
                r_cur   <= cur_lsb[15:0];
                pow_lsb  = (cur_lsb * ((BUS_MV * 4) / 5)) / 20000;
                r_pow   <= pow_lsb[15:0];
                cvrf    <= 1'b1;
                acc <= 0; n <= 0;
            end else begin
                acc <= acc + i_ua; n <= n + 1;
            end
            if (rd_req && ptr == 8'h06 && byte_sel) cvrf <= 1'b0;   // read of MASK clears CVRF
        end
    end

    // register interface
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            ptr <= 8'd0; byte_sel <= 1'b0; wr_msb <= 8'd0;
            r_cfg <= 16'h4127; r_cal <= 16'h0000; r_alert <= 16'h0000;
        end else begin
            if (start_o) byte_sel <= 1'b0;
            if (rd_req) byte_sel <= ~byte_sel;
            if (wr_o) begin
                if (wr_index == 8'd0) ptr <= wr_data;
                else if (wr_index == 8'd1) wr_msb <= wr_data;
                else if (wr_index == 8'd2) begin
                    case (ptr)
                        8'h00: begin
                            if (wr_msb[7]) begin r_cfg <= 16'h4127; r_cal <= 16'h0000; end
                            else r_cfg <= {wr_msb, wr_data};
                        end
                        8'h05: r_cal   <= {1'b0, wr_msb[6:0], wr_data};
                        8'h07: r_alert <= {wr_msb, wr_data};
                        default: ;
                    endcase
                end
            end
        end
    end
    always @(*) r_mask = {12'd0, cvrf, 3'd0};
endmodule
