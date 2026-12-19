// =============================================================================
// Module Name:   gpio
// Subsystem:     Peripheral Subsystem / General Purpose Input/Output (GPIO)
// Architecture:  Memory-Mapped Tri-State Split GPIO Controller
// Purpose:       Provides configurable general-purpose digital I/O pins for off-chip
//                interfacing (push-buttons, LEDs, switches, DHT11 sensors, etc.).
//                Features a clean, pad-agnostic architecture: exposes direction
//                output enable (gpio_oe), output drive data (gpio_out), and input
//                monitor (gpio_in) signals, offloading physical pad instantiation
//                to the top-level board module. Includes a two-stage flip-flop
//                synchronizer on all inputs to prevent metastability.
// Register Map:  - 0x0 (GPIO_DIR): 1 = Pin drives output, 0 = High-Z input (R/W)
//                - 0x4 (GPIO_OUT): Output logic level driven when DIR=1 (R/W)
//                - 0x8 (GPIO_IN):  Double-synchronized pin input level (RO)
// Clock/Reset:   - clk:   Bus system clock
//                - rst_n: Asynchronous active-low reset
// Interfaces:    - Memory-mapped bus interface (we, re, addr, wdata, rdata)
//                - Pad control triplet (gpio_oe, gpio_out, gpio_in)
// Parameters:    - WIDTH: Number of GPIO lines (default 32)
// =============================================================================

`timescale 1ns/1ps

module gpio #(
    parameter WIDTH = 32 // Bit width of GPIO port
) (
    input  wire              clk,       // System bus clock
    input  wire              rst_n,     // Asynchronous active-low reset

    // =========================================================================
    // Memory-Mapped Peripheral Bus Interface
    // =========================================================================
    input  wire              we,        // Write enable strobe
    input  wire              re,        // Read enable strobe
    input  wire [3:0]        addr,      // 4-bit byte address offset (0x0, 0x4, 0x8)
    input  wire [31:0]       wdata,     // 32-bit write data payload
    input  wire [3:0]        wstrb,     // byte enables (AXI WSTRB; added Dec 2026 for sb/sh)
    output reg  [31:0]       rdata,     // 32-bit registered/multiplexed read data

    // =========================================================================
    // Physical Pad Interface Triplet (Pad Buffering Resolved at Top Level)
    // =========================================================================
    output wire [WIDTH-1:0]  gpio_oe,   // Output enable mask: 1 = drive pad, 0 = input
    output wire [WIDTH-1:0]  gpio_out,  // Output data driven to pin when gpio_oe = 1
    input  wire [WIDTH-1:0]  gpio_in    // Raw asynchronous input sampled from pin
);

    // -------------------------------------------------------------------------
    // Architectural Register Storage
    // -------------------------------------------------------------------------
    reg [WIDTH-1:0] dir_reg; // Direction register (1=Output, 0=Input)
    reg [WIDTH-1:0] out_reg; // Output state register

    // Two-stage synchronizer flip-flops to suppress metastability on external inputs
    reg [WIDTH-1:0] in_sync0, in_sync1;

    // Byte-enable merge (lanes with wstrb=0 keep their old value)
    function [WIDTH-1:0] bmerge(input [WIDTH-1:0] old, input [WIDTH-1:0] nw, input [3:0] be);
        integer i;
        begin
            for (i = 0; i < WIDTH; i = i + 1)
                bmerge[i] = be[i/8] ? nw[i] : old[i];
        end
    endfunction

    // -------------------------------------------------------------------------
    // Register Write Process
    // -------------------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            dir_reg <= {WIDTH{1'b0}};
            out_reg <= {WIDTH{1'b0}};
        end else if (we) begin
            case ({addr[3:2], 2'b00})
                4'h0: dir_reg <= bmerge(dir_reg, wdata[WIDTH-1:0], wstrb);
                4'h4: out_reg <= bmerge(out_reg, wdata[WIDTH-1:0], wstrb);
                default: ; // 0x8 (GPIO_IN) is strictly read-only
            endcase
        end
    end

    // -------------------------------------------------------------------------
    // Two-Stage Metastability Hardening Input Synchronizer
    // -------------------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            in_sync0 <= {WIDTH{1'b0}};
            in_sync1 <= {WIDTH{1'b0}};
        end else begin
            in_sync0 <= gpio_in;
            in_sync1 <= in_sync0;
        end
    end

    // -------------------------------------------------------------------------
    // Output Drive Assignments
    // -------------------------------------------------------------------------
    assign gpio_oe  = dir_reg;
    assign gpio_out = out_reg;

    // -------------------------------------------------------------------------
    // Combinational Register Read Process
    // -------------------------------------------------------------------------
    always @(*) begin
        case ({addr[3:2], 2'b00})
            4'h0:    rdata = {{(32-WIDTH){1'b0}}, dir_reg};
            4'h4:    rdata = {{(32-WIDTH){1'b0}}, out_reg};
            4'h8:    rdata = {{(32-WIDTH){1'b0}}, in_sync1};
            default: rdata = 32'd0;
        endcase
    end

endmodule
