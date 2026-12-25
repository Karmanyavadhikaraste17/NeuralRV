// =============================================================================
// Module Name:   axi4_dma
// Subsystem:     Accelerator Infrastructure / Direct Memory Access Controller
// Architecture:  2D Multi-Channel AXI4 Burst-Capable DMA Controller
// Purpose:       Provides high-throughput autonomous memory-to-memory and memory-
//                to-accelerator block data transfers. Offloads large payload
//                movements between system RAM (SDRAM/BRAM) and the NPU ping-pong
//                activation/weight buffers. Features 2D stride stepping for tensor
//                sub-window extraction, an internal 256-word FIFO buffer, programmable
//                burst length/mode, hardware interrupt generation upon completion,
//                and direct hardware start overrides triggered by custom RISC-V
//                coprocessor instructions.
// Clock/Reset:   - clk:   System bus clock
//                - rst_n: Asynchronous active-low reset
// Interfaces:    - Upstream AXI4 Slave (for CPU memory-mapped register programming)
//                - Downstream AXI4 Master (for autonomous read/write burst accesses)
//                - Hardware override triggers from CPU EX stage (ctrl_start_override, custom_*)
//                - Interrupt output (irq) to CPU core
// Parameters:    - ID_WIDTH: AXI transaction ID bit width (default 4)
// =============================================================================

`timescale 1ns / 1ps

// Debug prints are off by default (they flooded every simulation log).
// Compile with +define+NEURALRV_DMA_DEBUG to get them back.
`ifdef NEURALRV_DMA_DEBUG
  `define DMA_DBG_ON 1
`endif

module axi4_dma #(
    parameter ID_WIDTH = 4 // AXI ID width
) (
    input  wire                   clk,        // System bus clock
    input  wire                   rst_n,      // Asynchronous active-low reset

    // =========================================================================
    // AXI4 Slave Interface (CPU Memory-Mapped Register Configuration)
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
    output reg  [1:0]             S_BRESP,
    output reg                    S_BVALID,
    input  wire                   S_BREADY,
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
    output reg  [31:0]            S_RDATA,
    output reg  [1:0]             S_RRESP,
    output reg                    S_RLAST,
    output reg                    S_RVALID,
    input  wire                   S_RREADY,

    // =========================================================================
    // AXI4 Master Interface (Autonomous Read / Write Memory Bus Engine)
    // =========================================================================
    output wire [ID_WIDTH-1:0]    M_AWID,
    output reg  [31:0]            M_AWADDR,
    output wire [7:0]             M_AWLEN,
    output wire [2:0]             M_AWSIZE,
    output wire [1:0]             M_AWBURST,
    output reg                    M_AWVALID,
    input  wire                   M_AWREADY,
    output reg  [31:0]            M_WDATA,
    output reg  [3:0]             M_WSTRB,
    output reg                    M_WLAST,
    output reg                    M_WVALID,
    input  wire                   M_WREADY,
    input  wire [ID_WIDTH-1:0]    M_BID,
    input  wire [1:0]             M_BRESP,
    input  wire                   M_BVALID,
    output reg                    M_BREADY,
    output wire [ID_WIDTH-1:0]    M_ARID,
    output reg  [31:0]            M_ARADDR,
    output wire [7:0]             M_ARLEN,
    output wire [2:0]             M_ARSIZE,
    output wire [1:0]             M_ARBURST,
    output reg                    M_ARVALID,
    input  wire                   M_ARREADY,
    input  wire [ID_WIDTH-1:0]    M_RID,
    input  wire [31:0]            M_RDATA,
    input  wire [1:0]             M_RRESP,
    input  wire                   M_RLAST,
    input  wire                   M_RVALID,
    output reg                    M_RREADY,

    // =========================================================================
    // Custom Instruction Direct Hardware Triggers & Interrupt Line
    // =========================================================================
    input  wire                   ctrl_start_override, // Hardware start pulse from CPU
    input  wire [31:0]            custom_src,          // Hardware source address override
    input  wire [31:0]            custom_dst,          // Hardware destination address override
    input  wire [31:0]            custom_cfg,          // Hardware configuration/length override
    output wire                   irq,                 // DMA transfer completion interrupt
    output wire                   busy                 // transfer running or about to start (npu.wait)
);

    // -------------------------------------------------------------------------
    // Memory-Mapped Configuration & Status Registers
    // -------------------------------------------------------------------------
    reg [31:0] reg_control;
    reg [31:0] reg_status;
    reg [31:0] reg_src_addr;
    reg [31:0] reg_dst_addr;
    reg [31:0] reg_length;
    reg [31:0] reg_stride;
    reg [31:0] reg_config;
    reg [31:0] reg_src_stride;
    reg [31:0] reg_dst_stride;
    reg [31:0] reg_row_count;

    // Latched values at start of transfer (for master state machine)
    reg [31:0] latched_src_addr;
    reg [31:0] latched_dst_addr;
    reg [31:0] latched_length;
    reg [31:0] latched_config;

    // Use custom instruction values if override is active, otherwise use memory-mapped registers
    wire [31:0] active_src_addr = ctrl_start_override ? custom_src : reg_src_addr;
    wire [31:0] active_dst_addr = ctrl_start_override ? custom_dst : reg_dst_addr;
    wire [31:0] active_config   = ctrl_start_override ? custom_cfg : reg_config;
    wire [31:0] active_length   = ctrl_start_override ? (custom_cfg & 32'h0000FFFF) : reg_length; // Use lower 16 bits of config as length for custom

    // Control bits
    wire ctrl_start      = reg_control[0] | ctrl_start_override;
    wire ctrl_soft_reset = reg_control[2];

    // FIX (Dec 2026): the IRQ enable for custom-instruction transfers was
    // derived from the 1-cycle start pulse itself, so 'done' never raised irq.
    // The enable is now latched when a transfer starts.
    reg  irq_en_latched;
    reg  m_start_pulse;
    assign irq = reg_status[1] && irq_en_latched;
    // for npu.wait: from the START write, or one cycle after npu.start, to the end of the last row (registers only)
    assign busy = reg_status[0] || reg_control[0] || m_start_pulse;

    reg m_done_pulse;
    reg m_row_done_pulse;
    reg m_err_pulse;
    reg m_err_is_read;

    // --- AXI4 Slave Write State Machine ---
    localparam W_IDLE = 2'd0, W_DATA = 2'd1, W_RESP = 2'd2;
    reg [1:0] w_state;
    reg [31:0] awaddr_latch;
    reg [ID_WIDTH-1:0] awid_latch;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            w_state <= W_IDLE;

            S_AWREADY <= 1'b0;
            S_WREADY <= 1'b0;
            S_BVALID <= 1'b0;
            S_BRESP <= 2'b00;
            S_BID <= 0;

            reg_control <= 32'h0;
            reg_status <= 32'h0;
            reg_src_addr <= 32'h0;
            reg_dst_addr <= 32'h0;
            reg_length <= 32'h0;
            reg_stride <= 32'h0;
            reg_config <= 32'h0;
            reg_src_stride <= 32'h0;
            reg_dst_stride <= 32'h0;
            reg_row_count <= 32'h0;
        end else begin
            // Clear start bit when DMA starts
            if (m_start_pulse) reg_control[0] <= 1'b0;
            if (m_row_done_pulse && reg_row_count > 0) reg_row_count <= reg_row_count - 1;
            // Master state machine can clear busy, set done
            if (m_done_pulse) begin
                reg_status[0] <= 1'b0; // busy = 0
                reg_status[1] <= 1'b1; // done = 1
            end
            if (m_start_pulse) begin
                reg_status[3:0] <= 4'b0001; // busy; done and the error bits of the previous transfer cleared
            end
            if (m_err_pulse) begin
                if (m_err_is_read) reg_status[2] <= 1'b1;
                else               reg_status[3] <= 1'b1;
            end

            case (w_state)
                W_IDLE: begin
                    S_AWREADY <= 1'b1;
                    if (S_AWVALID && S_AWREADY) begin
                        awaddr_latch <= S_AWADDR;

                        awid_latch <= S_AWID;
                        S_AWREADY <= 1'b0;
                        S_WREADY <= 1'b1;
                        w_state <= W_DATA;
                    end
                end
                W_DATA: begin
                    if (S_WVALID && S_WREADY) begin
                        if (S_WLAST) begin
                            S_WREADY <= 1'b0;
                            S_BVALID <= 1'b1;

                            S_BRESP <= 2'b00; // OKAY
                            S_BID <= awid_latch;
                            w_state <= W_RESP;

                            if (reg_status[0]) begin
                                // Ignore config writes if busy
                                `ifdef DMA_DBG_ON $display("[%0t] DMA WRITE IGNORED (busy) awaddr=%h", $time, awaddr_latch); `endif
                            end else begin
                                case (awaddr_latch[7:0])
                                    8'h00: begin reg_control <= S_WDATA; `ifdef DMA_DBG_ON $display("[%0t] DMA REG_CONTROL written=%x", $time, S_WDATA); `endif end
                                    8'h04: begin reg_status <= reg_status & ~S_WDATA; `ifdef DMA_DBG_ON $display("[%0t] DMA STATUS written=%x (mask %x)", $time, reg_status, S_WDATA); `endif end
                                    8'h08: begin reg_src_addr <= S_WDATA; `ifdef DMA_DBG_ON $display("[%0t] DMA SRC_ADDR written=%x", $time, S_WDATA); `endif end
                                    8'h0C: begin reg_dst_addr <= S_WDATA; `ifdef DMA_DBG_ON $display("[%0t] DMA DST_ADDR written=%x", $time, S_WDATA); `endif end
                                    8'h10: begin reg_length <= S_WDATA; `ifdef DMA_DBG_ON $display("[%0t] DMA LENGTH written=%x", $time, S_WDATA); `endif end
                                    8'h14: begin reg_stride <= S_WDATA; `ifdef DMA_DBG_ON $display("[%0t] DMA STRIDE written=%x", $time, S_WDATA); `endif end
                                    8'h18: begin reg_config <= S_WDATA; `ifdef DMA_DBG_ON $display("[%0t] DMA CONFIG written=%x", $time, S_WDATA); `endif end
                                    8'h1C: begin reg_src_stride <= S_WDATA; `ifdef DMA_DBG_ON $display("[%0t] DMA SRC_STRIDE written=%x", $time, S_WDATA); `endif end
                                    8'h20: begin reg_dst_stride <= S_WDATA; `ifdef DMA_DBG_ON $display("[%0t] DMA DST_STRIDE written=%x", $time, S_WDATA); `endif end
                                    8'h24: begin reg_row_count <= S_WDATA; `ifdef DMA_DBG_ON $display("[%0t] DMA ROW_COUNT written=%x", $time, S_WDATA); `endif end
                                    default: begin `ifdef DMA_DBG_ON $display("[%0t] DMA WRITE UNMAPPED ADDRESS %h", $time, awaddr_latch); `endif end
                                endcase
                            end
                        end
                    end
                end
                W_RESP: begin
                    if (S_BVALID && S_BREADY) begin
                        S_BVALID <= 1'b0;
                        w_state <= W_IDLE;

                    end
                end
                default: w_state <= W_IDLE;
            endcase
            // SOFT_RESET clears the registers (accepted only while idle, like every register write). FIX (25 Dec
            // 2026): it used to skip the bus state machine for one cycle, which could lose the BVALID handshake
            // and hang the next access to the DMA registers.
            if (ctrl_soft_reset) begin
                reg_control <= 32'h0;
                reg_status <= 32'h0;
                reg_src_addr <= 32'h0;
                reg_dst_addr <= 32'h0;
                reg_length <= 32'h0;
                reg_stride <= 32'h0;
                reg_config <= 32'h0;
                reg_src_stride <= 32'h0;
                reg_dst_stride <= 32'h0;
                reg_row_count <= 32'h0;
            end
        end
    end

    // --- AXI4 Slave Read State Machine ---
    localparam R_IDLE = 2'd0, R_DATA = 2'd1;
    reg [1:0] r_state;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            r_state <= R_IDLE;
            S_ARREADY <= 1'b0;
            S_RVALID <= 1'b0;
            S_RLAST <= 1'b0;
            S_RRESP <= 2'b00;
            S_RDATA <= 32'h0;
            S_RID <= 0;
        end else begin
            case (r_state)
                R_IDLE: begin
                    S_ARREADY <= 1'b1;
                    if (S_ARVALID && S_ARREADY) begin
                        S_ARREADY <= 1'b0;
                        S_RVALID <= 1'b1;
                        S_RLAST <= 1'b1;
                        S_RRESP <= 2'b00;
                        S_RID <= S_ARID;
                        r_state <= R_DATA;

                        case (S_ARADDR[7:0])
                            8'h00: S_RDATA <= reg_control;
                            8'h04: S_RDATA <= reg_status;
                            8'h08: S_RDATA <= reg_src_addr;
                            8'h0C: S_RDATA <= reg_dst_addr;
                            8'h10: S_RDATA <= reg_length;
                            8'h14: S_RDATA <= reg_stride;
                            8'h18: S_RDATA <= reg_config;
                            8'h1C: S_RDATA <= reg_src_stride;
                            8'h20: S_RDATA <= reg_dst_stride;
                            8'h24: S_RDATA <= reg_row_count;
                            default: S_RDATA <= 32'h0;
                        endcase
                    end
                end
                R_DATA: begin
                    if (S_RVALID && S_RREADY) begin
                        S_RVALID <= 1'b0;
                        S_RLAST <= 1'b0;
                        r_state <= R_IDLE;
                    end
                end
                default: r_state <= R_IDLE;
            endcase
        end
    end


    // --- AXI4 Master State Machine (Phase 3C: Burst Capable) ---
    localparam M_IDLE = 3'd0, M_ISSUE_READ = 3'd1, M_WAIT_READ = 3'd2, M_ISSUE_WRITE = 3'd3, M_WAIT_WRITE = 3'd4;
    reg [2:0] m_state;

    // Internal FIFO for burst buffering
    // AREA FIX (Dec 2026): the FIFO used to be written inside the async-reset
    // FSM block and read combinationally, which forces 256x32 = 8,192
    // flip-flops (Yosys: ~8.8k FFs / ~14k LUT4 for this module). It is now a
    // plain synchronous-write / registered-read RAM (one M9K on Cyclone IV).
    // M_WDATA is the RAM's registered output; the read is issued in exactly
    // the cycles where M_WDATA used to be loaded, so bus timing is unchanged.
    reg [31:0] fifo [0:255];
    reg [7:0] fifo_wr_ptr, fifo_rd_ptr;
    wire       fifo_we    = (m_state == M_WAIT_READ) && M_RVALID && M_RREADY && !ctrl_soft_reset;
    wire       fifo_re_aw = (m_state == M_ISSUE_WRITE) && M_AWVALID && M_AWREADY;
    wire       fifo_re_w  = (m_state == M_WAIT_WRITE) && M_WVALID && M_WREADY && !M_WLAST;
    wire [7:0] fifo_raddr = fifo_re_aw ? fifo_rd_ptr : (fifo_rd_ptr + 8'd1);
    reg [31:0] fifo_q;
    always @(posedge clk) begin
        if (fifo_we) fifo[fifo_wr_ptr] <= M_RDATA;
        if ((fifo_re_aw || fifo_re_w) && !ctrl_soft_reset) fifo_q <= fifo[fifo_raddr];
    end
    always @(*) M_WDATA = fifo_q;
    wire fifo_empty = (fifo_wr_ptr == fifo_rd_ptr);
    wire fifo_full = (fifo_wr_ptr + 1 == fifo_rd_ptr);

    reg [7:0] reads_left, writes_left;
    reg [31:0] rows_left;

    // Constant AXI values
    // FIX (Dec 2026): burst attributes come from the configuration latched at
    // start. They used to be driven from active_config, which falls back to
    // reg_config (usually 0 -> AxLEN = 0xFF) one cycle after a custom-
    // instruction start pulse, i.e. before the AR handshake.
    // FIX (25 Dec 2026): the burst length is LENGTH. It used to be CONFIG[7:0], and any difference between the two
    // (CONFIG forgotten, for example) left the bus blocked for ever. CONFIG[7:0] is now ignored.
    assign M_AWID = 0; assign M_AWLEN = latched_length[7:0] - 8'd1; assign M_AWSIZE = 3'b010;
    assign M_AWBURST = latched_config[8] ? 2'b00 : 2'b01; // 00=FIXED, 01=INCR
    assign M_ARID = 0; assign M_ARLEN = latched_length[7:0] - 8'd1; assign M_ARSIZE = 3'b010;
    assign M_ARBURST = latched_config[9] ? 2'b00 : 2'b01; // 00=FIXED, 01=INCR

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            m_state <= M_IDLE;
            M_ARVALID <= 1'b0;
            M_ARADDR <= 32'h0;
            M_RREADY <= 1'b0;
            M_AWVALID <= 1'b0;
            M_AWADDR <= 32'h0;
            M_WVALID <= 1'b0;
            M_WSTRB <= 4'h0;
            M_WLAST <= 1'b0;
            M_BREADY <= 1'b0;
            m_start_pulse <= 1'b0;
            m_done_pulse <= 1'b0;
            m_row_done_pulse <= 1'b0;
            m_err_pulse <= 1'b0;
            m_err_is_read <= 1'b0;
            irq_en_latched <= 1'b0;
            latched_config <= 32'h0;
            latched_length <= 32'h0;
            fifo_wr_ptr <= 0; fifo_rd_ptr <= 0;
            reads_left <= 0; writes_left <= 0;
            rows_left <= 0;
        end else if (ctrl_soft_reset) begin
            m_state <= M_IDLE;
            M_ARVALID <= 1'b0;
            M_RREADY <= 1'b0;
            M_AWVALID <= 1'b0;
            M_WVALID <= 1'b0;
            M_BREADY <= 1'b0;
        end else begin
            m_start_pulse <= 1'b0;
            m_done_pulse <= 1'b0;
            m_row_done_pulse <= 1'b0;
            m_err_pulse <= 1'b0;

            case (m_state)
                M_IDLE: begin
                    if (ctrl_start && !reg_status[0]) begin
                        `ifdef DMA_DBG_ON $display("[%0t] DMA START. src=%x, dst=%x, len=%d", $time, active_src_addr, active_dst_addr, active_length); `endif
                        m_start_pulse <= 1'b1;
                        // Latch the active values for the master state machine (for length and config)
                        latched_length <= active_length;
                        latched_config <= active_config;
                        irq_en_latched <= reg_control[1] | ctrl_start_override;
                        // Use the active values for the address (we don't latch the address because we only need it at the start)
                        M_ARADDR <= active_src_addr;
                        M_AWADDR <= active_dst_addr;
                        M_ARVALID <= 1'b1;
                        `ifdef DMA_DBG_ON $display("[%0t] DMA_MSTR SETS M_ARVALID=1", $time); `endif
                        reads_left <= active_length[7:0];  // LENGTH is limited to 1..255 words
                        writes_left <= active_length[7:0];
                        rows_left <= (reg_row_count > 0) ? reg_row_count - 1 : 0;
                        fifo_wr_ptr <= 0;
                        fifo_rd_ptr <= 0;
                        m_state <= M_ISSUE_READ;
                    end
                end

                M_ISSUE_READ: begin
                    if (M_ARVALID && M_ARREADY) begin
                        M_ARVALID <= 1'b0;
                        M_RREADY <= 1'b1;
                        m_state <= M_WAIT_READ;
                    end
                end

                M_WAIT_READ: begin
                    if (M_RVALID && M_RREADY) begin
                        if (M_RRESP[1]) begin m_err_pulse <= 1'b1; m_err_is_read <= 1'b1; end   // SLVERR / DECERR
                        `ifdef DMA_DBG_ON $display("[%0t] DMA_MSTR R_ACCEPT M_RDATA=%x", $time, M_RDATA); `endif
                        fifo_wr_ptr <= fifo_wr_ptr + 1;
                        reads_left <= reads_left - 1;

                        if (M_RLAST || reads_left == 1) begin
                            M_RREADY <= 1'b0;
                            M_AWVALID <= 1'b1;
                            m_state <= M_ISSUE_WRITE;
                        end
                    end
                end

                M_ISSUE_WRITE: begin
                    if (M_AWVALID && M_AWREADY) begin
                        M_AWVALID <= 1'b0;
                        M_WVALID <= 1'b1;
                        M_WSTRB <= 4'hF;
                        M_WLAST <= (writes_left == 1);
                        m_state <= M_WAIT_WRITE;
                    end
                end

                M_WAIT_WRITE: begin
                    if (M_WVALID && M_WREADY) begin
                        `ifdef DMA_DBG_ON $display("[%0t] DMA_MSTR W_ACCEPT", $time); `endif
                        fifo_rd_ptr <= fifo_rd_ptr + 1;
                        writes_left <= writes_left - 1;

                        if (M_WLAST) begin
                            M_WVALID <= 1'b0;
                            M_BREADY <= 1'b1;
                        end else begin
                            M_WLAST <= (writes_left == 2);
                        end
                    end

                    if (M_BVALID && M_BREADY) begin
                        if (M_BRESP[1]) begin m_err_pulse <= 1'b1; m_err_is_read <= 1'b0; end
                        M_BREADY <= 1'b0;
                        m_row_done_pulse <= 1'b1;
                        if (rows_left > 0) begin
                            rows_left <= rows_left - 1;
                            M_ARADDR <= M_ARADDR + reg_src_stride;
                            M_AWADDR <= M_AWADDR + reg_dst_stride;
                            reads_left <= latched_length[7:0];
                            writes_left <= latched_length[7:0];
                            fifo_wr_ptr <= 0;
                            fifo_rd_ptr <= 0;
                            M_ARVALID <= 1'b1;
                            m_state <= M_ISSUE_READ;
                        end else begin
                            m_done_pulse <= 1'b1; `ifdef DMA_DBG_ON $display("[%0t] DMA DONE", $time); `endif
                            m_state <= M_IDLE;
                        end
                    end
                end
                default: m_state <= M_IDLE;
            endcase
        end
    end
`ifdef FORMAL
    // Assertions for stability rules
    always @(posedge clk) begin
        if (M_ARVALID && !M_ARREADY && !$past(M_ARREADY)) begin
            assert(M_ARADDR == $past(M_ARADDR));
        end
        if (M_AWVALID && !M_AWREADY && !$past(M_AWREADY)) begin
            assert(M_AWADDR == $past(M_AWADDR));
        end
        if (M_WVALID && !M_WREADY && !$past(M_WREADY)) begin
            assert(M_WDATA == $past(M_WDATA));
            assert(M_WSTRB == $past(M_WSTRB));
            assert(M_WLAST == $past(M_WLAST));
        end
    end
`endif

endmodule
