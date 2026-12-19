// =============================================================================
// Module Name:   axi4_gpio_slave
// Subsystem:     Peripheral Subsystem / GPIO AXI4 Slave Wrapper
// Architecture:  Full AXI4 Single-Beat Peripheral Bus Slave
// Purpose:       Adapts the memory-mapped GPIO peripheral (gpio.v) to the AXI4
//                interconnect crossbar (Slave 1 at 0x8000_0000). Features decoupled
//                Write Address (AW) and Write Data (W) channel acceptance, allowing
//                either phase of an AXI write transaction to arrive first without
//                deadlock. Multiplexes read and write access to the underlying
//                single-port GPIO register file, echoes transaction IDs, and returns
//                OKAY responses.
// Clock/Reset:   - clk:   Bus system clock
//                - rst_n: Asynchronous active-low reset
// Interfaces:    - AXI4 Slave Write Channels (AW, W, B)
//                - AXI4 Slave Read Channels (AR, R)
//                - Physical GPIO Triplet (gpio_oe, gpio_out, gpio_in)
// Parameters:    - WIDTH:    GPIO port pin width (default 32)
//                - ID_WIDTH: AXI transaction ID bit width (default 4)
// =============================================================================

`timescale 1ns/1ps

module axi4_gpio_slave #(
    parameter WIDTH    = 32, // GPIO line count
    parameter ID_WIDTH = 4   // AXI ID width
) (
    input  wire                   clk,        // System bus clock
    input  wire                   rst_n,      // Asynchronous active-low reset

    // =========================================================================
    // AXI4 Slave Write Channels
    // =========================================================================
    input  wire [ID_WIDTH-1:0]    S_AWID,     // Write address transaction ID
    input  wire [31:0]            S_AWADDR,   // Write byte address
    input  wire [7:0]             S_AWLEN,    // Write burst beat length
    input  wire [2:0]             S_AWSIZE,   // Write transfer size
    input  wire [1:0]             S_AWBURST,  // Write burst type
    input  wire                   S_AWLOCK,   // Atomic lock indicator
    input  wire [3:0]             S_AWCACHE,  // Cache attributes
    input  wire [2:0]             S_AWPROT,   // Protection attributes
    input  wire [3:0]             S_AWQOS,    // QoS attributes
    input  wire                   S_AWVALID,  // Write address valid handshake
    output wire                   S_AWREADY,  // Write address ready handshake

    input  wire [31:0]            S_WDATA,    // Write data payload
    input  wire [3:0]             S_WSTRB,    // Byte write strobes
    input  wire                   S_WLAST,    // Write burst last indicator
    input  wire                   S_WVALID,   // Write data valid handshake
    output wire                   S_WREADY,   // Write data ready handshake

    output reg  [ID_WIDTH-1:0]    S_BID,      // Write response ID (echoes S_AWID)
    output wire [1:0]             S_BRESP,    // Write response status (2'b00 = OKAY)
    output reg                    S_BVALID,   // Write response valid handshake
    input  wire                   S_BREADY,   // Write response ready handshake

    // =========================================================================
    // AXI4 Slave Read Channels
    // =========================================================================
    input  wire [ID_WIDTH-1:0]    S_ARID,     // Read address transaction ID
    input  wire [31:0]            S_ARADDR,   // Read byte address
    input  wire [7:0]             S_ARLEN,    // Read burst beat length
    input  wire [2:0]             S_ARSIZE,   // Read transfer size
    input  wire [1:0]             S_ARBURST,  // Read burst type
    input  wire                   S_ARLOCK,   // Atomic lock indicator
    input  wire [3:0]             S_ARCACHE,  // Cache attributes
    input  wire [2:0]             S_ARPROT,   // Protection attributes
    input  wire [3:0]             S_ARQOS,    // QoS attributes
    input  wire                   S_ARVALID,  // Read address valid handshake
    output wire                   S_ARREADY,  // Read address ready handshake

    output reg  [ID_WIDTH-1:0]    S_RID,      // Read response ID (echoes S_ARID)
    output reg  [31:0]            S_RDATA,    // Read data payload
    output wire [1:0]             S_RRESP,    // Read response status (2'b00 = OKAY)
    output wire                   S_RLAST,    // Read burst last indicator (always 1'b1)
    output reg                    S_RVALID,   // Read data valid handshake
    input  wire                   S_RREADY,   // Read data ready handshake

    // =========================================================================
    // Physical GPIO Pin Interface Triplet
    // =========================================================================
    output wire [WIDTH-1:0]       gpio_oe,    // Pin output driver enables
    output wire [WIDTH-1:0]       gpio_out,   // Pin output data levels
    input  wire [WIDTH-1:0]       gpio_in     // Pin input monitored levels
);

    assign S_BRESP = 2'b00; // Always return OKAY on writes
    assign S_RRESP = 2'b00; // Always return OKAY on reads
    assign S_RLAST = 1'b1;  // Single-beat peripheral access only

    // -------------------------------------------------------------------------
    // Decoupled Write Channel Acceptance Logic
    // -------------------------------------------------------------------------
    reg        aw_received, w_received;
    reg [31:0] aw_addr_r, w_data_r;
    reg [3:0]  w_strb_r;
    wire       do_write = aw_received && w_received;

    assign S_AWREADY = !S_BVALID && !aw_received;
    assign S_WREADY  = !S_BVALID && !w_received;

    // -------------------------------------------------------------------------
    // GPIO Read/Write Address & Data Multiplexing
    // -------------------------------------------------------------------------
    wire        gpio_we   = do_write;
    wire        gpio_re   = S_ARVALID && S_ARREADY;
    wire [3:0]  gpio_addr = gpio_we ? aw_addr_r[3:0] : S_ARADDR[3:0];
    wire [31:0] gpio_rdata;

    // Instantiate Memory-Mapped GPIO Core
    gpio #(
        .WIDTH(WIDTH)
    ) u_gpio (
        .clk(clk),
        .rst_n(rst_n),
        .we(gpio_we),
        .re(gpio_re),
        .addr(gpio_addr),
        .wdata(w_data_r),
        .wstrb(w_strb_r),
        .rdata(gpio_rdata),
        .gpio_oe(gpio_oe),
        .gpio_out(gpio_out),
        .gpio_in(gpio_in)
    );

    // -------------------------------------------------------------------------
    // Write FSM (Handles Independent Arrival of AW and W Handshakes)
    // -------------------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            aw_received <= 1'b0;
            w_received  <= 1'b0;
            aw_addr_r   <= 32'd0;
            w_data_r    <= 32'd0;
            w_strb_r    <= 4'h0;
            S_BID       <= {ID_WIDTH{1'b0}};
            S_BVALID    <= 1'b0;
        end else begin
            // Latch write address channel parameters
            if (S_AWVALID && S_AWREADY) begin
                aw_received <= 1'b1;
                aw_addr_r   <= S_AWADDR;
                S_BID       <= S_AWID;
            end
            // Latch write data channel parameters
            if (S_WVALID && S_WREADY) begin
                w_received  <= 1'b1;
                w_data_r    <= S_WDATA;
                w_strb_r    <= S_WSTRB;
            end
            // When both address and data are received, commit write and assert BVALID
            if (do_write) begin
                aw_received <= 1'b0;
                w_received  <= 1'b0;
                S_BVALID    <= 1'b1;
            end
            // Clear BVALID upon master acknowledgment
            if (S_BVALID && S_BREADY) begin
                S_BVALID <= 1'b0;
            end
        end
    end

    // -------------------------------------------------------------------------
    // Read FSM (Single-Beat Register Read Handshake)
    // -------------------------------------------------------------------------
    assign S_ARREADY = !S_RVALID || S_RREADY;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            S_RVALID <= 1'b0;
            S_RID    <= {ID_WIDTH{1'b0}};
            S_RDATA  <= 32'd0;
        end else begin
            if (S_ARVALID && S_ARREADY) begin
                S_RVALID <= 1'b1;
                S_RID    <= S_ARID;
                S_RDATA  <= gpio_rdata; // Combinational register read from core
            end else if (S_RVALID && S_RREADY) begin
                S_RVALID <= 1'b0;
            end
        end
    end

endmodule
