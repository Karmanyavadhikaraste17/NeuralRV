// -----------------------------------------------------------------------
// seg7_driver.v — 7-Segment Display Controller for DE2-115
//
// Provides 8 seven-segment displays (HEX0–HEX7) memory-mapped via AXI.
// Each display is controlled by a 4-bit nibble in two 32-bit registers:
//   Reg 0x00 (DISP_LO):  HEX3[15:12] HEX2[11:8] HEX1[7:4] HEX0[3:0]
//   Reg 0x04 (DISP_HI):  HEX7[15:12] HEX6[11:8] HEX5[7:4] HEX4[3:0]
//   Reg 0x08 (DISP_RAW): Raw 7-seg patterns for HEX0-3 (7 bits each)
//   Reg 0x0C (DISP_RAW_HI): Raw 7-seg patterns for HEX4-7
//   Reg 0x10 (DISP_MODE): Bit 0 = 1 means use RAW mode, 0 = hex nibble mode
//   Reg 0x14 (DISP_EN):  Bit[i] = 1 means HEXi is enabled (blank if 0)
//
// In nibble mode, each 4-bit nibble is decoded to display 0–F.
// In raw mode, each 7-bit field directly drives segments a–g.
//
// DE2-115 segments are active LOW: output inverted before pins.
// -----------------------------------------------------------------------
module seg7_driver (
    input  wire        clk,
    input  wire        rst_n,
    // Register interface
    input  wire        we,
    input  wire        re,
    input  wire [4:0]  addr,
    input  wire [31:0] wdata,
    output reg  [31:0] rdata,
    // 7-segment outputs (active LOW for DE2-115)
    output wire [6:0]  hex0, hex1, hex2, hex3,
    output wire [6:0]  hex4, hex5, hex6, hex7
);

    // Registers
    reg [31:0] disp_lo;      // 8 nibbles for HEX0–HEX3
    reg [31:0] disp_hi;      // 8 nibbles for HEX4–HEX7
    reg [31:0] disp_raw_lo;  // raw 7-seg for HEX0–3
    reg [31:0] disp_raw_hi;  // raw 7-seg for HEX4–7
    reg        disp_mode;    // 0=hex nibble, 1=raw
    reg [7:0]  disp_en;      // per-digit enable

    // Hex-to-7seg decoder (active HIGH output, inverted at pins)
    //   Segment encoding: bit[0]=a, bit[1]=b, ... bit[6]=g
    //     _a_
    //    |   |
    //    f   b
    //    |_g_|
    //    |   |
    //    e   c
    //    |_d_|
    function [6:0] hex_decode(input [3:0] nibble);
        case (nibble)
            4'h0: hex_decode = 7'b0111111; // 0
            4'h1: hex_decode = 7'b0000110; // 1
            4'h2: hex_decode = 7'b1011011; // 2
            4'h3: hex_decode = 7'b1001111; // 3
            4'h4: hex_decode = 7'b1100110; // 4
            4'h5: hex_decode = 7'b1101101; // 5
            4'h6: hex_decode = 7'b1111101; // 6
            4'h7: hex_decode = 7'b0000111; // 7
            4'h8: hex_decode = 7'b1111111; // 8
            4'h9: hex_decode = 7'b1101111; // 9
            4'hA: hex_decode = 7'b1110111; // A
            4'hB: hex_decode = 7'b1111100; // b
            4'hC: hex_decode = 7'b0111001; // C
            4'hD: hex_decode = 7'b1011110; // d
            4'hE: hex_decode = 7'b1111001; // E
            4'hF: hex_decode = 7'b1110001; // F
        endcase
    endfunction

    // Character to 7-seg (for text display: H E L O r d)
    // This decoding is done purely in hex_decode above for now.

    // Compute each display's 7-seg pattern (active HIGH internally)
    wire [6:0] seg_nibble [0:7];
    assign seg_nibble[0] = hex_decode(disp_lo[3:0]);
    assign seg_nibble[1] = hex_decode(disp_lo[7:4]);
    assign seg_nibble[2] = hex_decode(disp_lo[11:8]);
    assign seg_nibble[3] = hex_decode(disp_lo[15:12]);
    assign seg_nibble[4] = hex_decode(disp_hi[3:0]);
    assign seg_nibble[5] = hex_decode(disp_hi[7:4]);
    assign seg_nibble[6] = hex_decode(disp_hi[11:8]);
    assign seg_nibble[7] = hex_decode(disp_hi[15:12]);

    wire [6:0] seg_raw [0:7];
    assign seg_raw[0] = disp_raw_lo[6:0];
    assign seg_raw[1] = disp_raw_lo[14:8];
    assign seg_raw[2] = disp_raw_lo[22:16];
    assign seg_raw[3] = disp_raw_lo[30:24];
    assign seg_raw[4] = disp_raw_hi[6:0];
    assign seg_raw[5] = disp_raw_hi[14:8];
    assign seg_raw[6] = disp_raw_hi[22:16];
    assign seg_raw[7] = disp_raw_hi[30:24];

    wire [6:0] seg_active [0:7];
    genvar gi;
    generate
        for (gi = 0; gi < 8; gi = gi + 1) begin : seg_mux
            assign seg_active[gi] = disp_en[gi] ? (disp_mode ? seg_raw[gi] : seg_nibble[gi]) : 7'b0000000;
        end
    endgenerate

    // Active-LOW output for DE2-115
    assign hex0 = ~seg_active[0];
    assign hex1 = ~seg_active[1];
    assign hex2 = ~seg_active[2];
    assign hex3 = ~seg_active[3];
    assign hex4 = ~seg_active[4];
    assign hex5 = ~seg_active[5];
    assign hex6 = ~seg_active[6];
    assign hex7 = ~seg_active[7];

    // Register write
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            disp_lo     <= 32'd0;
            disp_hi     <= 32'd0;
            disp_raw_lo <= 32'd0;
            disp_raw_hi <= 32'd0;
            disp_mode   <= 1'b0;
            disp_en     <= 8'hFF; // All enabled by default
        end else if (we) begin
            case (addr[4:0])
                5'h00: disp_lo     <= wdata;
                5'h04: disp_hi     <= wdata;
                5'h08: disp_raw_lo <= wdata;
                5'h0C: disp_raw_hi <= wdata;
                5'h10: disp_mode   <= wdata[0];
                5'h14: disp_en     <= wdata[7:0];
            endcase
        end
    end

    // Register read
    always @(*) begin
        case (addr[4:0])
            5'h00: rdata = disp_lo;
            5'h04: rdata = disp_hi;
            5'h08: rdata = disp_raw_lo;
            5'h0C: rdata = disp_raw_hi;
            5'h10: rdata = {31'd0, disp_mode};
            5'h14: rdata = {24'd0, disp_en};
            default: rdata = 32'd0;
        endcase
    end

endmodule
