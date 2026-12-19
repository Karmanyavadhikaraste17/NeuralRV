// =============================================================================
// Module Name:   timer
// Subsystem:     Peripheral Subsystem / Real-Time System Timer (mtime/mtimecmp)
// Architecture:  Standard RISC-V 64-Bit Machine Timer
// Purpose:       Provides a high-precision, monotonically increasing 64-bit real-time
//                counter (`mtime`) and programmable 64-bit comparator (`mtimecmp`)
//                compliant with the RISC-V privileged architecture specification.
//                Generates a level-sensitive interrupt (`irq`) to the CPU core
//                whenever `mtime >= mtimecmp` to drive operating system scheduling
//                ticks and real-time timeouts.
// Register Map:  - 0x0: MTIME Low Word       (mtime[31:0])     - RW
//                - 0x4: MTIME High Word      (mtime[63:32])    - RW
//                - 0x8: MTIMECMP Low Word    (mtimecmp[31:0])  - RW
//                - 0xC: MTIMECMP High Word   (mtimecmp[63:32]) - RW
// Clock/Reset:   - clk:   Core system clock
//                - rst_n: Asynchronous active-low reset
// Interfaces:    - Memory-mapped bus interface (we, re, addr, wdata, rdata)
//                - Timer interrupt: irq (connected to RISC-V CSR MTIP line)
// Parameters:    None
// =============================================================================

`timescale 1ns/1ps

module timer (
    input  wire        clk,   // Core system clock
    input  wire        rst_n, // Asynchronous active-low reset
    input  wire        we,    // Register write enable strobe
    input  wire        re,    // Register read enable strobe
    input  wire [3:0]  addr,  // 4-bit byte address offset (0x0, 0x4, 0x8, 0xC)
    input  wire [31:0] wdata, // 32-bit write data payload
    input  wire [3:0]  wstrb, // byte enables (AXI WSTRB; added Dec 2026 for sb/sh)
    output reg  [31:0] rdata, // 32-bit multiplexed read data output
    output wire        irq    // Active-high level-sensitive timer interrupt
);

    // -------------------------------------------------------------------------
    // Architectural 64-Bit Counter and Comparator Registers
    // -------------------------------------------------------------------------
    reg [63:0] mtime;    // Monotonically running 64-bit real-time clock counter
    reg [63:0] mtimecmp; // 64-bit comparator threshold register

    // Interrupt condition: asserted whenever running counter reaches or exceeds comparator
    assign irq = (mtime >= mtimecmp);

    // Byte-enable merge: lanes with wstrb=0 keep the old value
    function [31:0] bmerge(input [31:0] old, input [31:0] nw, input [3:0] be);
        bmerge = {be[3] ? nw[31:24] : old[31:24], be[2] ? nw[23:16] : old[23:16],
                  be[1] ? nw[15:8]  : old[15:8],  be[0] ? nw[7:0]   : old[7:0]};
    endfunction

    // -------------------------------------------------------------------------
    // Sequential Counter Increment & Register Write Process
    // -------------------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            mtime    <= 64'd0;
            mtimecmp <= 64'hFFFF_FFFF_FFFF_FFFF; // Initialize to maximum value to suppress spurious interrupts
        end else begin
            mtime <= mtime + 64'd1; // Increment every system clock cycle

            if (we) begin
                case ({addr[3:2], 2'b00})
                    4'h0:    mtime[31:0]     <= bmerge(mtime[31:0] + 32'd1, wdata, wstrb);
                    4'h4:    mtime[63:32]    <= bmerge(mtime[63:32],        wdata, wstrb);
                    4'h8:    mtimecmp[31:0]  <= bmerge(mtimecmp[31:0],      wdata, wstrb);
                    4'hC:    mtimecmp[63:32] <= bmerge(mtimecmp[63:32],     wdata, wstrb);
                    default: ;
                endcase
            end
        end
    end

    // -------------------------------------------------------------------------
    // Combinational Register Read Multiplexer
    // -------------------------------------------------------------------------
    always @(*) begin
        rdata = 32'd0;
        if (re) begin
            case ({addr[3:2], 2'b00})
                4'h0:    rdata = mtime[31:0];
                4'h4:    rdata = mtime[63:32];
                4'h8:    rdata = mtimecmp[31:0];
                4'hC:    rdata = mtimecmp[63:32];
                default: rdata = 32'd0;
            endcase
        end
    end

endmodule
