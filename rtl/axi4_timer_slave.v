// =============================================================================
// Module Name:   axi4_timer_slave
// Subsystem:     Peripheral Subsystem / System Timer AXI4 Slave Wrapper
// Architecture:  Full AXI4 Single-Beat System Timer Bus Slave
// Purpose:       Adapts the 64-bit RISC-V real-time system timer (timer.v) to the
//                AXI4 system interconnect (Slave 3 at 0x8000_2000). Features decoupled
//                Write Address (AW) and Write Data (W) handshaking to eliminate
//                deadlock risks, single-beat AR and R channel transaction management,
//                sub-word address decoding, and direct propagation of the hardware
//                timer interrupt to the core CSR unit.
// Clock/Reset:   - clk:   Bus system clock
//                - rst_n: Asynchronous active-low reset
// Interfaces:    - AXI4 Slave Write Channels (AW, W, B)
//                - AXI4 Slave Read Channels (AR, R)
//                - Timer interrupt: irq (output to CPU core)
// Parameters:    - ID_WIDTH: AXI transaction ID bit width (default 4)
//
// Added Dec 2026:
//   * WSTRB honoured (byte/halfword stores to mtime/mtimecmp).
//   * External-interrupt aggregator ("PLIC-lite") at offset 0x100 of this window
//     (0x8000_2100). The core has a single MEIP line; this block ORs the enabled
//     peripheral sources onto it:
//        0x100 IRQ_PENDING  R : bit0 UART RX (level, = RX FIFO not empty)
//                               bit1 NPU command done (sticky, set by the NPU's
//                                    1-cycle irq pulse; write 1 to clear)
//                               bit2 DMA done (level, = DMA STATUS.DONE & IRQ_EN;
//                                    clear it in the DMA STATUS register)
//                           W : write-1-to-clear for sticky bits (bit1)
//        0x104 IRQ_ENABLE   RW: per-source enable, reset value 0x1 (UART only, so
//                               software written before this block existed keeps
//                               working unchanged)
//      ext_irq = |(IRQ_PENDING & IRQ_ENABLE)  -> cores' ext_irq (mip.MEIP)
// =============================================================================

`timescale 1ns/1ps

module axi4_timer_slave #(
    parameter ID_WIDTH = 4 // AXI ID width
) (
    input  wire                   clk,        // System clock
    input  wire                   rst_n,      // Asynchronous active-low reset

    // =========================================================================
    // AXI4 Slave Write Channels
    // =========================================================================
    input  wire [ID_WIDTH-1:0]    S_AWID,
    input  wire [31:0]            S_AWADDR,
    input  wire [7:0]             S_AWLEN,
    input  wire [2:0]             S_AWSIZE,
    input  wire [1:0]             S_AWBURST,
    input  wire                   S_AWLOCK,
    input  wire [3:0]             S_AWCACHE,
    input  wire [2:0]             S_AWPROT,
    input  wire [3:0]             S_AWQOS,
    input  wire                   S_AWVALID,
    output reg                    S_AWREADY,

    input  wire [31:0]            S_WDATA,
    input  wire [3:0]             S_WSTRB,
    input  wire                   S_WLAST,
    input  wire                   S_WVALID,
    output reg                    S_WREADY,

    output reg  [ID_WIDTH-1:0]    S_BID,
    output wire [1:0]             S_BRESP,
    output reg                    S_BVALID,
    input  wire                   S_BREADY,

    // =========================================================================
    // AXI4 Slave Read Channels
    // =========================================================================
    input  wire [ID_WIDTH-1:0]    S_ARID,
    input  wire [31:0]            S_ARADDR,
    input  wire [7:0]             S_ARLEN,
    input  wire [2:0]             S_ARSIZE,
    input  wire [1:0]             S_ARBURST,
    input  wire                   S_ARLOCK,
    input  wire [3:0]             S_ARCACHE,
    input  wire [2:0]             S_ARPROT,
    input  wire [3:0]             S_ARQOS,
    input  wire                   S_ARVALID,
    output reg                    S_ARREADY,

    output reg  [ID_WIDTH-1:0]    S_RID,
    output wire [31:0]            S_RDATA,
    output wire [1:0]             S_RRESP,
    output wire                   S_RLAST,
    output reg                    S_RVALID,
    input  wire                   S_RREADY,

    // =========================================================================
    // Interrupt Line
    // =========================================================================
    output wire                   irq,        // Timer interrupt to CPU core

    // External-interrupt aggregator (see header)
    input  wire                   src_uart_irq,  // level
    input  wire                   src_npu_irq,   // 1-cycle pulse -> sticky pending bit
    input  wire                   src_dma_irq,   // level
    output wire                   ext_irq        // to the cores' ext_irq (MEIP)
);

    // -------------------------------------------------------------------------
    // Decoupled Write Channel Handshake Tracking
    // -------------------------------------------------------------------------
    reg        aw_handled;
    reg        w_handled;
    reg [31:0] aw_addr_reg;
    reg [31:0] wdata_reg;
    reg [3:0]  wstrb_reg;
    reg [ID_WIDTH-1:0] aw_id_reg;
    reg        we_pulse;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            S_AWREADY   <= 1'b0;
            S_WREADY    <= 1'b0;
            S_BVALID    <= 1'b0;
            S_BID       <= {ID_WIDTH{1'b0}};
            aw_handled  <= 1'b0;
            w_handled   <= 1'b0;
            we_pulse    <= 1'b0;
            aw_addr_reg <= 32'd0;
            wdata_reg   <= 32'd0;
            wstrb_reg   <= 4'h0;
            aw_id_reg   <= {ID_WIDTH{1'b0}};
        end else begin
            // Accept Write Address phase independently
            if (S_AWVALID && !S_AWREADY && !aw_handled) begin
                S_AWREADY   <= 1'b1;
                aw_handled  <= 1'b1;
                aw_addr_reg <= S_AWADDR;
                aw_id_reg   <= S_AWID;
            end else begin
                S_AWREADY   <= 1'b0;
            end
            
            // Accept Write Data phase independently
            if (S_WVALID && !S_WREADY && !w_handled) begin
                S_WREADY  <= 1'b1;
                w_handled <= 1'b1;
                wdata_reg <= S_WDATA;
                wstrb_reg <= S_WSTRB;
            end else begin
                S_WREADY  <= 1'b0;
            end

            // Assert write strobe when both phases are registered
            if (aw_handled && w_handled && !we_pulse && !S_BVALID) begin
                we_pulse <= 1'b1;
            end else begin
                we_pulse <= 1'b0;
            end

            // Commit write and emit response on B channel
            if (we_pulse) begin
                S_BVALID   <= 1'b1;
                S_BID      <= aw_id_reg;
                aw_handled <= 1'b0;
                w_handled  <= 1'b0;
            end else if (S_BVALID && S_BREADY) begin
                S_BVALID   <= 1'b0;
            end
        end
    end

    assign S_BRESP = 2'b00; // Return OKAY response

    // -------------------------------------------------------------------------
    // Decoupled Read Channel Handshake Tracking
    // -------------------------------------------------------------------------
    reg        ar_handled;
    reg [31:0] ar_addr_reg;
    reg        re_pulse;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            S_ARREADY   <= 1'b0;
            S_RVALID    <= 1'b0;
            S_RID       <= {ID_WIDTH{1'b0}};
            ar_handled  <= 1'b0;
            ar_addr_reg <= 32'd0;
            re_pulse    <= 1'b0;
        end else begin
            if (S_ARVALID && !S_ARREADY && !ar_handled) begin
                S_ARREADY   <= 1'b1;
                ar_handled  <= 1'b1;
                ar_addr_reg <= S_ARADDR;
                S_RID       <= S_ARID;
                re_pulse    <= 1'b1;
            end else begin
                S_ARREADY   <= 1'b0;
                re_pulse    <= 1'b0;
            end
            
            if (ar_handled && !S_RVALID) begin
                S_RVALID <= 1'b1;
            end else if (S_RVALID && S_RREADY) begin
                S_RVALID   <= 1'b0;
                ar_handled <= 1'b0;
            end
        end
    end

    assign S_RRESP = 2'b00; // Return OKAY response
    assign S_RLAST = 1'b1;  // Single-beat read transaction

    // -------------------------------------------------------------------------
    // Core Address and Data Routing
    // -------------------------------------------------------------------------
    // offset bit 8 selects the interrupt aggregator (0x100-0x1FF), else the timer
    wire        w_irqblk = aw_addr_reg[8];
    wire        r_irqblk = ar_addr_reg[8];
    wire        we    = we_pulse & ~w_irqblk;
    wire        re    = re_pulse & ~r_irqblk;
    wire [3:0]  addr  = we_pulse ? aw_addr_reg[3:0] : ar_addr_reg[3:0];
    wire [31:0] wdata = wdata_reg;
    wire [31:0] timer_rdata;

    // ---------------------------------------------------------------- PLIC-lite
    reg        npu_pend;
    reg  [2:0] irq_en;
    wire [2:0] irq_pend = {src_dma_irq, npu_pend, src_uart_irq};
    assign ext_irq = |(irq_pend & irq_en);
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            npu_pend <= 1'b0;
            irq_en   <= 3'b001;
        end else begin
            if (we_pulse && w_irqblk && aw_addr_reg[3:2] == 2'd0 && wstrb_reg[0] && wdata_reg[1])
                npu_pend <= 1'b0;
            if (src_npu_irq)                      // set wins over a simultaneous clear
                npu_pend <= 1'b1;
            if (we_pulse && w_irqblk && aw_addr_reg[3:2] == 2'd1 && wstrb_reg[0])
                irq_en <= wdata_reg[2:0];
        end
    end
    wire [31:0] irqblk_rdata = (ar_addr_reg[3:2] == 2'd0) ? {29'd0, irq_pend} :
                               (ar_addr_reg[3:2] == 2'd1) ? {29'd0, irq_en}   : 32'd0;

    // Register read data pipeline staging
    reg [31:0] S_RDATA_reg;
    always @(posedge clk) begin
        if (re_pulse)
            S_RDATA_reg <= r_irqblk ? irqblk_rdata : timer_rdata;
    end
    assign S_RDATA = S_RDATA_reg;

    // Instantiate 64-Bit RISC-V Timer Core
    timer u_timer (
        .clk(clk),
        .rst_n(rst_n),
        .we(we),
        .re(re),
        .addr(addr),
        .wdata(wdata),
        .wstrb(wstrb_reg),
        .rdata(timer_rdata),
        .irq(irq)
    );

endmodule
