// =============================================================================
// Module Name:   seg7_driver
// Subsystem:     Peripheral Subsystem / 7-Segment LED Display Controller
// Architecture:  Memory-Mapped Multi-Digit Hexadecimal and Raw Segment Driver
// Purpose:       Drives 8 seven-segment LED display digits (HEX0 through HEX7)
//                on the Altera DE2-115 development board. Supports dual operational
//                modes: automated hexadecimal nibble decoding (0-F) and direct
//                raw segment bit-pattern control (segments a through g). Provides
//                individual per-digit blanking enable controls and drives active-low
//                physical segment outputs.
// Register Map:  - 0x00 (DISP_LO):     Hex nibbles for HEX3[15:12], HEX2[11:8], HEX1[7:4], HEX0[3:0] (RW)
//                - 0x04 (DISP_HI):     Hex nibbles for HEX7[15:12], HEX6[11:8], HEX5[7:4], HEX4[3:0] (RW)
//                - 0x08 (DISP_RAW_LO): Raw segment patterns for digits HEX0-3 (RW)
//                - 0x0C (DISP_RAW_HI): Raw segment patterns for digits HEX4-7 (RW)
//                - 0x10 (DISP_MODE):   Operating mode: 0=Hex nibble decode, 1=Raw segment drive (RW)
//                - 0x14 (DISP_EN):     Per-digit display enable mask (Bit[i]=1 enables HEXi) (RW)
// Clock/Reset:   - clk:   System bus clock
//                - rst_n: Asynchronous active-low reset
// Interfaces:    - Memory-mapped bus interface (we, re, addr, wdata, rdata)
//                - Active-low physical display pins: hex0, hex1, hex2, hex3, hex4, hex5, hex6, hex7
// Parameters:    None
// =============================================================================

`timescale 1ns/1ps

module seg7_driver (
    input  wire        clk,        // Core system clock
    input  wire        rst_n,      // Asynchronous active-low reset

    // =========================================================================
    // Memory-Mapped Register Interface
    // =========================================================================
    input  wire        we,         // Register write enable strobe
    input  wire        re,         // Register read enable strobe
    input  wire [4:0]  addr,       // 5-bit byte address offset
    input  wire [31:0] wdata,      // 32-bit write data payload
    input  wire [3:0]  wstrb,      // byte enables (AXI WSTRB; added Dec 2026)
    output reg  [31:0] rdata,      // 32-bit multiplexed read data

    // =========================================================================
    // Physical 7-Segment Output Pins (Active-Low for DE2-115 Hardware)
    // =========================================================================
    output wire [6:0]  hex0, hex1, hex2, hex3,
    output wire [6:0]  hex4, hex5, hex6, hex7
);

    // -------------------------------------------------------------------------
    // Architectural Configuration Registers
    // -------------------------------------------------------------------------
    reg [31:0] disp_lo;     // Packed nibbles for digits 0 through 3
    reg [31:0] disp_hi;     // Packed nibbles for digits 4 through 7
    reg [31:0] disp_raw_lo; // Direct segment patterns for digits 0 through 3
    reg [31:0] disp_raw_hi; // Direct segment patterns for digits 4 through 7
    reg        disp_mode;   // 0 = automated hex decoding, 1 = direct raw segment patterns
    reg [7:0]  disp_en;     // 8-bit individual digit enable mask

    // -------------------------------------------------------------------------
    // Hexadecimal to 7-Segment Combinational Decoder Function
    // -------------------------------------------------------------------------
    // Segment layout: bit[0]=a, bit[1]=b, bit[2]=c, bit[3]=d, bit[4]=e, bit[5]=f, bit[6]=g
    // Outputs active-high internally, inverted at physical pin assignments.
    function [6:0] hex_decode(input [3:0] nibble);
        case (nibble)
            4'h0: hex_decode = 7'b0111111; // 0: segments a, b, c, d, e, f
            4'h1: hex_decode = 7'b0000110; // 1: segments b, c
            4'h2: hex_decode = 7'b1011011; // 2: segments a, b, d, e, g
            4'h3: hex_decode = 7'b1001111; // 3: segments a, b, c, d, g
            4'h4: hex_decode = 7'b1100110; // 4: segments b, c, f, g
            4'h5: hex_decode = 7'b1101101; // 5: segments a, c, d, f, g
            4'h6: hex_decode = 7'b1111101; // 6: segments a, c, d, e, f, g
            4'h7: hex_decode = 7'b0000111; // 7: segments a, b, c
            4'h8: hex_decode = 7'b1111111; // 8: all segments
            4'h9: hex_decode = 7'b1101111; // 9: segments a, b, c, d, f, g
            4'hA: hex_decode = 7'b1110111; // A: segments a, b, c, e, f, g
            4'hB: hex_decode = 7'b1111100; // b: segments c, d, e, f, g
            4'hC: hex_decode = 7'b0111001; // C: segments a, d, e, f
            4'hD: hex_decode = 7'b1011110; // d: segments b, c, d, e, g
            4'hE: hex_decode = 7'b1111001; // E: segments a, d, e, f, g
            4'hF: hex_decode = 7'b1110001; // F: segments a, e, f, g
        endcase
    endfunction

    // -------------------------------------------------------------------------
    // Nibble Decode Array Generation
    // -------------------------------------------------------------------------
    wire [6:0] seg_nibble [0:7];
    assign seg_nibble[0] = hex_decode(disp_lo[3:0]);
    assign seg_nibble[1] = hex_decode(disp_lo[7:4]);
    assign seg_nibble[2] = hex_decode(disp_lo[11:8]);
    assign seg_nibble[3] = hex_decode(disp_lo[15:12]);
    assign seg_nibble[4] = hex_decode(disp_hi[3:0]);
    assign seg_nibble[5] = hex_decode(disp_hi[7:4]);
    assign seg_nibble[6] = hex_decode(disp_hi[11:8]);
    assign seg_nibble[7] = hex_decode(disp_hi[15:12]);

    // -------------------------------------------------------------------------
    // Raw Pattern Array Extraction
    // -------------------------------------------------------------------------
    wire [6:0] seg_raw [0:7];
    assign seg_raw[0] = disp_raw_lo[6:0];
    assign seg_raw[1] = disp_raw_lo[14:8];
    assign seg_raw[2] = disp_raw_lo[22:16];
    assign seg_raw[3] = disp_raw_lo[30:24];
    assign seg_raw[4] = disp_raw_hi[6:0];
    assign seg_raw[5] = disp_raw_hi[14:8];
    assign seg_raw[6] = disp_raw_hi[22:16];
    assign seg_raw[7] = disp_raw_hi[30:24];

    // -------------------------------------------------------------------------
    // Mode Multiplexing and Blanking Enable Logic
    // -------------------------------------------------------------------------
    wire [6:0] seg_active [0:7];
    genvar gi;
    generate
        for (gi = 0; gi < 8; gi = gi + 1) begin : seg_mux
            assign seg_active[gi] = disp_en[gi] ? (disp_mode ? seg_raw[gi] : seg_nibble[gi]) : 7'b0000000;
        end
    endgenerate

    // Active-low inversion for physical FPGA board drive
    assign hex0 = ~seg_active[0];
    assign hex1 = ~seg_active[1];
    assign hex2 = ~seg_active[2];
    assign hex3 = ~seg_active[3];
    assign hex4 = ~seg_active[4];
    assign hex5 = ~seg_active[5];
    assign hex6 = ~seg_active[6];
    assign hex7 = ~seg_active[7];

    // -------------------------------------------------------------------------
    // Register Write Process
    // -------------------------------------------------------------------------
    // Byte-enable merge (lanes with wstrb=0 keep their old value; added Dec 2026)
    function [31:0] bmerge(input [31:0] old, input [31:0] nw, input [3:0] be);
        bmerge = {be[3] ? nw[31:24] : old[31:24], be[2] ? nw[23:16] : old[23:16],
                  be[1] ? nw[15:8]  : old[15:8],  be[0] ? nw[7:0]   : old[7:0]};
    endfunction
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            disp_lo     <= 32'd0;
            disp_hi     <= 32'd0;
            disp_raw_lo <= 32'd0;
            disp_raw_hi <= 32'd0;
            disp_mode   <= 1'b0;
            disp_en     <= 8'hFF; // All 8 digits enabled by default
        end else if (we) begin
            case ({addr[4:2], 2'b00})
                5'h00: disp_lo     <= bmerge(disp_lo,     wdata, wstrb);
                5'h04: disp_hi     <= bmerge(disp_hi,     wdata, wstrb);
                5'h08: disp_raw_lo <= bmerge(disp_raw_lo, wdata, wstrb);
                5'h0C: disp_raw_hi <= bmerge(disp_raw_hi, wdata, wstrb);
                5'h10: if (wstrb[0]) disp_mode <= wdata[0];
                5'h14: if (wstrb[0]) disp_en   <= wdata[7:0];
                default: ;
            endcase
        end
    end

    // -------------------------------------------------------------------------
    // Combinational Register Read Process
    // -------------------------------------------------------------------------
    always @(*) begin
        case ({addr[4:2], 2'b00})
            5'h00:   rdata = disp_lo;
            5'h04:   rdata = disp_hi;
            5'h08:   rdata = disp_raw_lo;
            5'h0C:   rdata = disp_raw_hi;
            5'h10:   rdata = {31'd0, disp_mode};
            5'h14:   rdata = {24'd0, disp_en};
            default: rdata = 32'd0;
        endcase
    end

endmodule
