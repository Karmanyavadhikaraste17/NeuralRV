// =============================================================================
// Module Name:   usb_controller
// Subsystem:     Peripheral Subsystem / USB Host Controller & DMA Engine
// Architecture:  EHCI/xHCI-Style Simplified USB 2.0 Host Controller with DMA
// STATUS (Dec 2026): STUB-LEVEL. Register file + a descriptor-fetch loop only;
//                there is no USB PHY / packet engine (usb_dp_tx/dn_tx are
//                constants). Do not claim USB functionality.
// Purpose:       Provides USB Host Controller capabilities supporting external USB
//                devices (mice, keyboards, serial converters, mass storage). Implements
//                an EHCI-compatible memory-mapped register space (USBCMD, USBSTS,
//                USBINTR, PORTSC, ASYNCLISTADDR) via an AXI4 slave interface, coupled
//                with an autonomous AXI4 master DMA engine to fetch asynchronous
//                transfer descriptors from main memory.
// Register Map:  - 0x00: USBCMD        (Command Register: bit 0 = Run/Stop)
//                - 0x04: USBSTS        (Status Register: write-1-to-clear)
//                - 0x08: USBINTR       (Interrupt Enable Mask)
//                - 0x0C: PORTSC        (Port Status and Control)
//                - 0x10: ASYNCLISTADDR (DMA Memory Descriptor Base Pointer)
// Clock/Reset:   - clk:   Bus and USB clock
//                - rst_n: Asynchronous active-low reset
// Interfaces:    - Upstream AXI4 Slave interface (for CPU register programming)
//                - Downstream AXI4 Master interface (for descriptor/data DMA)
//                - Hardware interrupt output (irq)
//                - Physical USB PHY differential line interface (usb_dp/dn)
// Parameters:    - ID_WIDTH: AXI transaction ID bit width (default 4)
// =============================================================================

`timescale 1ns / 1ps

module usb_controller #(
    parameter ID_WIDTH = 4 // AXI transaction ID bit width
) (
    input  wire                   clk,        // Core system clock
    input  wire                   rst_n,      // Asynchronous active-low reset

    // =========================================================================
    // AXI4 Slave Interface (Control and Status Registers)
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
    
    input  wire [31:0]         S_WDATA,
    input  wire [3:0]          S_WSTRB,
    input  wire                S_WLAST,
    input  wire                S_WVALID,
    output reg                 S_WREADY,
    
    output reg  [ID_WIDTH-1:0] S_BID,
    output wire [1:0]          S_BRESP,
    output reg                 S_BVALID,
    input  wire                S_BREADY,
    
    input  wire [ID_WIDTH-1:0] S_ARID,
    input  wire [31:0]         S_ARADDR,
    input  wire [7:0]          S_ARLEN,
    input  wire [2:0]          S_ARSIZE,
    input  wire [1:0]          S_ARBURST,
    input  wire                S_ARLOCK,
    input  wire [3:0]          S_ARCACHE,
    input  wire [2:0]          S_ARPROT,
    input  wire [3:0]          S_ARQOS,
    input  wire                S_ARVALID,
    output reg                 S_ARREADY,
    
    output reg  [ID_WIDTH-1:0] S_RID,
    output wire [31:0]         S_RDATA,
    output wire [1:0]          S_RRESP,
    output wire                S_RLAST,
    output reg                 S_RVALID,
    input  wire                S_RREADY,

    // AXI4 Master interface (DMA)
    output wire [ID_WIDTH-1:0] M_AWID,
    output wire [31:0]         M_AWADDR,
    output wire [7:0]          M_AWLEN,
    output wire [2:0]          M_AWSIZE,
    output wire [1:0]          M_AWBURST,
    output wire                M_AWLOCK,
    output wire [3:0]          M_AWCACHE,
    output wire [2:0]          M_AWPROT,
    output wire [3:0]          M_AWQOS,
    output reg                 M_AWVALID,
    input  wire                M_AWREADY,
    
    output reg  [31:0]         M_WDATA,
    output wire [3:0]          M_WSTRB,
    output reg                 M_WLAST,
    output reg                 M_WVALID,
    input  wire                M_WREADY,
    
    input  wire [ID_WIDTH-1:0] M_BID,
    input  wire [1:0]          M_BRESP,
    input  wire                M_BVALID,
    output reg                 M_BREADY,
    
    output wire [ID_WIDTH-1:0] M_ARID,
    output reg  [31:0]         M_ARADDR,
    output wire [7:0]          M_ARLEN,
    output wire [2:0]          M_ARSIZE,
    output wire [1:0]          M_ARBURST,
    output wire                M_ARLOCK,
    output wire [3:0]          M_ARCACHE,
    output wire [2:0]          M_ARPROT,
    output wire [3:0]          M_ARQOS,
    output reg                 M_ARVALID,
    input  wire                M_ARREADY,
    
    input  wire [ID_WIDTH-1:0] M_RID,
    input  wire [31:0]         M_RDATA,
    input  wire [1:0]          M_RRESP,
    input  wire                M_RLAST,
    input  wire                M_RVALID,
    output reg                 M_RREADY,

    // Interrupt
    output wire irq,
    
    // USB PHY Interface placeholders (simplified)
    output wire usb_dp_tx,
    output wire usb_dn_tx,
    output wire usb_tx_en,
    input  wire usb_dp_rx,
    input  wire usb_dn_rx
);

    // ==========================================
    // Register Map (EHCI/xHCI-like simplified)
    // 0x00: USBCMD (Command)
    // 0x04: USBSTS (Status)
    // 0x08: USBINTR (Interrupt Enable)
    // 0x0C: PORTSC (Port Status & Control)
    // 0x10: ASYNCLISTADDR (DMA Address for Async List)
    // ==========================================

    reg [31:0] r_usbcmd;
    reg [31:0] r_usbsts;
    reg [31:0] r_usbintr;
    reg [31:0] r_portsc;
    reg [31:0] r_asynclistaddr;

    assign irq = (r_usbsts & r_usbintr) != 0;

    // Decoupled AW/W logic (Slave)
    reg aw_handled;
    reg w_handled;
    reg [31:0] aw_addr_reg;
    reg [31:0] wdata_reg;
    reg [ID_WIDTH-1:0] aw_id_reg;
    reg we_pulse;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            S_AWREADY <= 1'b0;
            S_WREADY  <= 1'b0;
            S_BVALID  <= 1'b0;
            S_BID     <= {ID_WIDTH{1'b0}};
            aw_handled <= 1'b0;
            w_handled  <= 1'b0;
            we_pulse   <= 1'b0;
            aw_addr_reg <= 32'd0;
            wdata_reg <= 32'd0;
            aw_id_reg <= {ID_WIDTH{1'b0}};
        end else begin
            if (S_AWVALID && !S_AWREADY && !aw_handled) begin
                S_AWREADY <= 1'b1;
                aw_handled <= 1'b1;
                aw_addr_reg <= S_AWADDR;
                aw_id_reg <= S_AWID;
            end else begin
                S_AWREADY <= 1'b0;
            end
            
            if (S_WVALID && !S_WREADY && !w_handled) begin
                S_WREADY <= 1'b1;
                w_handled <= 1'b1;
                wdata_reg <= S_WDATA;
            end else begin
                S_WREADY <= 1'b0;
            end

            if (aw_handled && w_handled && !we_pulse && !S_BVALID) begin
                we_pulse <= 1'b1;
            end else begin
                we_pulse <= 1'b0;
            end

            if (we_pulse) begin
                S_BVALID <= 1'b1;
                S_BID <= aw_id_reg;
                aw_handled <= 1'b0;
                w_handled <= 1'b0;
            end else if (S_BVALID && S_BREADY) begin
                S_BVALID <= 1'b0;
            end
        end
    end
    assign S_BRESP = 2'b00;

    // Decoupled AR/R logic (Slave)
    reg ar_handled;
    reg [31:0] ar_addr_reg;
    reg re_pulse;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            S_ARREADY <= 1'b0;
            S_RVALID  <= 1'b0;
            S_RID     <= {ID_WIDTH{1'b0}};
            ar_handled <= 1'b0;
            ar_addr_reg <= 32'd0;
            re_pulse <= 1'b0;
        end else begin
            if (S_ARVALID && !S_ARREADY && !ar_handled) begin
                S_ARREADY <= 1'b1;
                ar_handled <= 1'b1;
                ar_addr_reg <= S_ARADDR;
                S_RID <= S_ARID;
                re_pulse <= 1'b1;
            end else begin
                S_ARREADY <= 1'b0;
                re_pulse <= 1'b0;
            end
            
            if (ar_handled && !S_RVALID) begin
                S_RVALID <= 1'b1;
            end else if (S_RVALID && S_RREADY) begin
                S_RVALID <= 1'b0;
                ar_handled <= 1'b0;
            end
        end
    end
    assign S_RRESP = 2'b00;
    assign S_RLAST = 1'b1;

    // Register Write Logic
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            r_usbcmd <= 32'd0;
            r_usbsts <= 32'd0;
            r_usbintr <= 32'd0;
            r_portsc <= 32'd0;
            r_asynclistaddr <= 32'd0;
        end else begin
            // Clear status bits if written 1
            if (we_pulse && aw_addr_reg[7:0] == 8'h04) begin
                r_usbsts <= r_usbsts & ~wdata_reg;
            end

            if (we_pulse) begin
                case (aw_addr_reg[7:0])
                    8'h00: r_usbcmd <= wdata_reg;
                    8'h08: r_usbintr <= wdata_reg;
                    8'h0C: r_portsc <= wdata_reg;
                    8'h10: r_asynclistaddr <= wdata_reg;
                    default: ;
                endcase
            end
        end
    end

    // Register Read Logic
    reg [31:0] rdata_reg;
    always @(posedge clk) begin
        if (re_pulse) begin
            case (ar_addr_reg[7:0])
                8'h00: rdata_reg <= r_usbcmd;
                8'h04: rdata_reg <= r_usbsts;
                8'h08: rdata_reg <= r_usbintr;
                8'h0C: rdata_reg <= r_portsc;
                8'h10: rdata_reg <= r_asynclistaddr;
                default: rdata_reg <= 32'd0;
            endcase
        end
    end
    assign S_RDATA = rdata_reg;

    // ==========================================
    // DMA Master State Machine (Boilerplate)
    // ==========================================

    localparam DMA_IDLE  = 3'd0;
    localparam DMA_READ_REQ  = 3'd1;
    localparam DMA_READ_DATA = 3'd2;
    localparam DMA_PROCESS = 3'd3;

    reg [2:0] dma_state;

    // Tie off unused Master signals (simplification for single beat transfers)
    assign M_AWID = 0;
    assign M_AWLEN = 8'd0;
    assign M_AWSIZE = 3'b010; // 4 bytes
    assign M_AWBURST = 2'b01; // INCR
    assign M_AWLOCK = 1'b0;
    assign M_AWCACHE = 4'b0011;
    assign M_AWPROT = 3'b000;
    assign M_AWQOS = 4'd0;
    assign M_WSTRB = 4'hF;
    // The descriptor-fetch engine never writes; drive the write channel to
    // constants (M_AWADDR was an undriven 'z' net before Dec 2026).
    assign M_AWADDR = 32'd0;
    assign M_ARID = 0;
    assign M_ARLEN = 8'd0;
    assign M_ARSIZE = 3'b010; // 4 bytes
    assign M_ARBURST = 2'b01; // INCR
    assign M_ARLOCK = 1'b0;
    assign M_ARCACHE = 4'b0011;
    assign M_ARPROT = 3'b000;
    assign M_ARQOS = 4'd0;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            dma_state <= DMA_IDLE;
            M_ARVALID <= 1'b0;
            M_ARADDR <= 32'd0;
            M_RREADY <= 1'b0;
            M_AWVALID <= 1'b0;
            M_WVALID <= 1'b0;
            M_WDATA <= 32'd0;
            M_WLAST <= 1'b0;
            M_BREADY <= 1'b0;
        end else begin
            case (dma_state)
                DMA_IDLE: begin
                    if (r_usbcmd[0]) begin // If Run/Stop bit is set
                        dma_state <= DMA_READ_REQ;
                        M_ARADDR <= r_asynclistaddr;
                        M_ARVALID <= 1'b1;
                    end
                end
                
                DMA_READ_REQ: begin
                    if (M_ARVALID && M_ARREADY) begin
                        M_ARVALID <= 1'b0;
                        M_RREADY <= 1'b1;
                        dma_state <= DMA_READ_DATA;
                    end
                end
                
                DMA_READ_DATA: begin
                    if (M_RVALID && M_RREADY) begin
                        M_RREADY <= 1'b0;
                        // Data from memory is in M_RDATA
                        // In a real controller, parse Transfer Descriptor
                        dma_state <= DMA_PROCESS;
                    end
                end
                
                DMA_PROCESS: begin
                    // Simulate processing and then return to idle
                    dma_state <= DMA_IDLE;
                end
                
                default: dma_state <= DMA_IDLE;
            endcase
        end
    end

    // USB PHY Stubs
    assign usb_dp_tx = 1'b1;
    assign usb_dn_tx = 1'b0;
    assign usb_tx_en = 1'b0;

endmodule
