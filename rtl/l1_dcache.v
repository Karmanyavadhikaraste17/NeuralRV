// =============================================================================
// Module Name:   l1_dcache
// Subsystem:     CPU Core Pipeline / Memory Subsystem & L1 Data Cache
// Architecture:  2-Way Set-Associative Write-Through L1 Data Cache with MMIO Bypass
// Purpose:       Provides high-performance data access for CPU load/store instructions.
//                Features 2-way set associativity, write-through policy, pseudo-LRU
//                line replacement, and full AXI4 master burst refill interface.
//                Includes an MMIO bypass mechanism: peripheral transactions (address
//                bit 31 asserted) bypass cache tag lookups and execute as strict
//                single-beat AXI4 transactions to ensure memory-mapped I/O correctness.
// Clock/Reset:   - clk:   System clock
//                - rst_n: Asynchronous active-low reset
// Interfaces:    - CPU Memory stage port: cpu_addr, cpu_wdata, cpu_wstrb, cpu_we,
//                  cpu_re, cpu_rdata, cpu_hit, cpu_miss, cpu_done
//                - Full AXI4 Master interface (AW, W, B, AR, R channels)
// Parameters:    - NUM_SETS: Number of cache sets (default 16)
//                - WORDS_PER_LINE: Words per cache line (default 4 -> 16 bytes)
//                - NUM_WAYS: Degree of set associativity (default 2)
//                - ID_WIDTH: AXI transaction ID bus width (default 4)
//
// BLOCK-RAM VERSION (Dec 2026). Tag and data arrays are synchronous-read
// memories without reset (one per way, byte-enable writes), so they map to M9K
// block RAM instead of ~5 k flip-flops. The pipeline supplies cpu_addr_next (the
// address the MEM stage will hold after the next edge: EX's ALU result, or the
// current address while stalled); the arrays are read with it one cycle early,
// so load hits are still single-cycle. valid[] and lru[] stay in flip-flops.
// A refill ends with one RD_WAIT cycle so the new line is re-read, and the load
// then completes as a normal hit (miss latency +2 cycles vs the FF version).
// Requires NUM_WAYS == 2 (as before).
// =============================================================================

`timescale 1ns/1ps

module l1_dcache #(
    parameter NUM_SETS       = 16, // Number of cache sets (power of 2)
    parameter WORDS_PER_LINE = 4,  // Line size in 32-bit words (4 words = 16 bytes)
    parameter NUM_WAYS       = 2,  // 2-way set-associative organization
    parameter ID_WIDTH       = 4   // AXI4 Master transaction ID bit width
) (
    input  wire        clk,        // Core system clock
    input  wire        rst_n,      // Asynchronous active-low reset
    input  wire        flush,      // Synchronous cache invalidation flush pulse

    // =========================================================================
    // CPU Core Memory (MEM) Stage Interface
    // =========================================================================
    input  wire [31:0] cpu_addr,   // 32-bit memory access byte address
    input  wire [31:0] cpu_addr_next, // value cpu_addr takes at the next clock edge
    input  wire [31:0] cpu_wdata,  // 32-bit store data payload
    input  wire [3:0]  cpu_wstrb,  // 4-bit byte write strobes for byte/halfword stores
    input  wire        cpu_we,     // CPU memory write enable strobe
    input  wire        cpu_re,     // CPU memory read request strobe
    output wire [31:0] cpu_rdata,  // 32-bit load data returned to CPU datapath
    output wire        cpu_hit,    // High when request hits in cache
    output wire        cpu_miss,   // High when cacheable load request misses
    output wire        cpu_done,   // Memory transaction completion handshake to un-stall CPU
    output wire        idle,       // FSM in IDLE (used by the core's WFI clock gate, Dec 2026)

    // =========================================================================
    // AXI4 Master Interface (Read/Write Memory & MMIO Bus Access)
    // =========================================================================
    // Write Address (AW) Channel
    output wire [ID_WIDTH-1:0] M_AWID,    // Write transaction ID
    output reg  [31:0]         M_AWADDR,  // Write transaction address
    output wire [7:0]          M_AWLEN,   // Burst length: 8'd0 (single-beat write-through)
    output wire [2:0]          M_AWSIZE,  // Burst size: 3'b010 (4 bytes per beat)
    output wire [1:0]          M_AWBURST, // Burst type: 2'b01 (Incremental burst - INCR)
    output wire                M_AWLOCK,  // Atomic lock indicator
    output wire [3:0]          M_AWCACHE, // Cache attributes: 4'b0011 (Modifiable/Bufferable)
    output wire [2:0]          M_AWPROT,  // Protection level: 3'b000
    output wire [3:0]          M_AWQOS,   // Quality of Service signaling
    output reg                 M_AWVALID, // Write address valid handshake
    input  wire                M_AWREADY, // Write address ready handshake

    // Write Data (W) Channel
    output reg  [31:0]         M_WDATA,   // Write data beat payload
    output reg  [3:0]          M_WSTRB,   // Write byte enable strobes
    output wire                M_WLAST,   // Final beat indicator (always 1 for single-beat)
    output reg                 M_WVALID,  // Write data valid handshake
    input  wire                M_WREADY,  // Write data ready handshake

    // Write Response (B) Channel
    input  wire [ID_WIDTH-1:0] M_BID,     // Write response transaction ID
    input  wire [1:0]          M_BRESP,   // Write response status (2'b00 = OKAY)
    input  wire                M_BVALID,  // Write response valid handshake
    output reg                 M_BREADY,  // Write response ready handshake

    // Read Address (AR) Channel
    output wire [ID_WIDTH-1:0] M_ARID,    // Read transaction ID
    output reg  [31:0]         M_ARADDR,  // Read address (line-aligned for refill, exact for MMIO)
    output wire [7:0]          M_ARLEN,   // Burst length: 8'd0 (MMIO) or WORDS_PER_LINE-1 (refill)
    output wire [2:0]          M_ARSIZE,  // Burst size: 3'b010 (4 bytes per beat)
    output wire [1:0]          M_ARBURST, // Burst type: 2'b01 (INCR)
    output wire                M_ARLOCK,  // Atomic lock indicator
    output wire [3:0]          M_ARCACHE, // Cache attributes: 4'b0011
    output wire [2:0]          M_ARPROT,  // Protection level: 3'b000
    output wire [3:0]          M_ARQOS,   // Quality of Service signaling
    output reg                 M_ARVALID, // Read address valid handshake
    input  wire                M_ARREADY, // Read address ready handshake

    // Read Data (R) Channel
    input  wire [ID_WIDTH-1:0] M_RID,     // Read response ID tag
    input  wire [31:0]         M_RDATA,   // Read beat data payload
    input  wire [1:0]          M_RRESP,   // Read response status
    input  wire                M_RLAST,   // Final beat of burst indicator
    input  wire                M_RVALID,  // Read data valid handshake
    output reg                 M_RREADY   // Read data ready handshake
);

    // -------------------------------------------------------------------------
    // Address Bitfield Slicing Calculations
    // -------------------------------------------------------------------------
    localparam LINE_LSB = $clog2(WORDS_PER_LINE) + 2;            // Byte offset in line (4 bits for 16B)
    localparam TAG_LSB  = LINE_LSB + $clog2(NUM_SETS);           // Set index base bit (8 bits for 16 sets)
    localparam TAG_W    = 32 - TAG_LSB;                          // Tag width (24 bits)
    localparam SET_W    = $clog2(NUM_SETS);                      // Set index width (4 bits)
    localparam WORD_W   = $clog2(WORDS_PER_LINE);                 // Word offset within line (2 bits)
    
    // Address field extraction
    wire [TAG_W-1:0]  cpu_tag = cpu_addr[31:TAG_LSB];
    wire [SET_W-1:0]  cpu_set = (NUM_SETS > 1) ? cpu_addr[TAG_LSB-1:LINE_LSB] : {SET_W{1'b0}};
    wire [WORD_W-1:0] cpu_off = (WORDS_PER_LINE > 1) ? cpu_addr[LINE_LSB-1:2] : {WORD_W{1'b0}};
    
    // MMIO Space Detection: Bit 31 set identifies peripheral / MMIO memory regions (>= 0x80000000)
    wire is_mmio = cpu_addr[31];
    reg  is_mmio_req;       // Registered request type flag across FSM states
    reg  [31:0] mmio_rdata; // Latched read data returned by single-beat MMIO access
    
    wire [SET_W-1:0]  nxt_set = (NUM_SETS > 1) ? cpu_addr_next[TAG_LSB-1:LINE_LSB] : {SET_W{1'b0}};
    wire [WORD_W-1:0] nxt_off = (WORDS_PER_LINE > 1) ? cpu_addr_next[LINE_LSB-1:2] : {WORD_W{1'b0}};

    // -------------------------------------------------------------------------
    // Arrays: tags/data in block RAM (no reset), valid/lru in flip-flops
    // -------------------------------------------------------------------------
    reg [TAG_W-1:0] tag_w0  [0:NUM_SETS-1];
    reg [TAG_W-1:0] tag_w1  [0:NUM_SETS-1];
    reg [31:0]      data_w0 [0:NUM_SETS*WORDS_PER_LINE-1];
    reg [31:0]      data_w1 [0:NUM_SETS*WORDS_PER_LINE-1];
    reg [NUM_SETS-1:0] valid0, valid1;
    reg [NUM_SETS-1:0] lru;            // 0 = Way 0 is LRU, 1 = Way 1 is LRU

    reg [TAG_W-1:0] tag_q0, tag_q1;
    reg [31:0]      data_q0, data_q1;
    always @(posedge clk) begin
        tag_q0  <= tag_w0[nxt_set];
        tag_q1  <= tag_w1[nxt_set];
        data_q0 <= data_w0[{nxt_set, nxt_off}];
        data_q1 <= data_w1[{nxt_set, nxt_off}];
    end

    // -------------------------------------------------------------------------
    // FSM State Encodings
    // -------------------------------------------------------------------------
    localparam IDLE       = 3'b000; // Idle monitoring for CPU requests
    localparam RD_AR      = 3'b001; // Issuing burst read address for cache line refill
    localparam RD_REFILL  = 3'b010; // Receiving burst read data beats for refill
    localparam WR_AW_W    = 3'b011; // Issuing write address & data (write-through single beat)
    localparam WR_B       = 3'b100; // Awaiting write response handshake on B channel
    localparam MMIO_RD_AR = 3'b101; // Issuing single-beat read address for MMIO peripheral
    localparam MMIO_RD_R  = 3'b110; // Receiving single-beat read data for MMIO peripheral
    localparam RD_WAIT    = 3'b111; // One cycle after a refill: arrays re-read

    reg [2:0] state;

    // -------------------------------------------------------------------------
    // Hit Detection (IDLE only; MMIO accesses never hit)
    // -------------------------------------------------------------------------
    wire way0_hit  = (state == IDLE) && valid0[cpu_set] && (tag_q0 == cpu_tag) && !is_mmio;
    wire way1_hit  = (state == IDLE) && valid1[cpu_set] && (tag_q1 == cpu_tag) && !is_mmio;
    wire cache_hit = way0_hit || way1_hit;

    assign cpu_hit  = (cpu_re || cpu_we) && cache_hit;
    assign cpu_miss = (cpu_re) && !cache_hit;
    assign idle     = (state == IDLE);

    wire evict_way = lru[cpu_set];
    reg  refill_way;                 // way chosen at miss time
    reg  ld_pend;                    // refilled load waiting to complete as a hit
                                     // (the core drops cpu_re after the first cycle)
    reg [WORD_W-1:0] refill_cnt;

    // Block-RAM write ports: store hits (byte enables) and refill beats
    wire st_hit  = (state == IDLE) && cpu_we && cache_hit;
    wire rf_beat = (state == RD_REFILL) && M_RVALID && M_RREADY;
    wire [SET_W+WORD_W-1:0] st_addr = {cpu_set, cpu_off};
    wire [SET_W+WORD_W-1:0] rf_addr = {cpu_set, refill_cnt};
    always @(posedge clk) begin
        if (st_hit && way0_hit) begin
            if (cpu_wstrb[0]) data_w0[st_addr][7:0]   <= cpu_wdata[7:0];
            if (cpu_wstrb[1]) data_w0[st_addr][15:8]  <= cpu_wdata[15:8];
            if (cpu_wstrb[2]) data_w0[st_addr][23:16] <= cpu_wdata[23:16];
            if (cpu_wstrb[3]) data_w0[st_addr][31:24] <= cpu_wdata[31:24];
        end else if (rf_beat && !refill_way)
            data_w0[rf_addr] <= M_RDATA;
        if (st_hit && way1_hit) begin
            if (cpu_wstrb[0]) data_w1[st_addr][7:0]   <= cpu_wdata[7:0];
            if (cpu_wstrb[1]) data_w1[st_addr][15:8]  <= cpu_wdata[15:8];
            if (cpu_wstrb[2]) data_w1[st_addr][23:16] <= cpu_wdata[23:16];
            if (cpu_wstrb[3]) data_w1[st_addr][31:24] <= cpu_wdata[31:24];
        end else if (rf_beat && refill_way)
            data_w1[rf_addr] <= M_RDATA;
        if (rf_beat && M_RLAST && !refill_way) tag_w0[cpu_set] <= cpu_tag;
        if (rf_beat && M_RLAST &&  refill_way) tag_w1[cpu_set] <= cpu_tag;
    end

    // Data Read Multiplexer: cache hit data or bypass MMIO data
    assign cpu_rdata = is_mmio ? ((state == MMIO_RD_R) ? M_RDATA : mmio_rdata) :
                       way0_hit ? data_q0 :
                       way1_hit ? data_q1 : 32'h0;

    // Static AXI4 Read Channel Attributes
    assign M_ARID    = {ID_WIDTH{1'b0}};
    assign M_ARLEN   = is_mmio_req ? 8'd0 : (WORDS_PER_LINE - 1); // MMIO = 1 beat; Refill = burst
    assign M_ARSIZE  = 3'b010;                                    // 4 bytes per transfer
    assign M_ARBURST = 2'b01;                                     // INCR burst
    assign M_ARLOCK  = 1'b0;
    assign M_ARCACHE = 4'b0011;
    assign M_ARPROT  = 3'b000;
    assign M_ARQOS   = 4'b0000;
    
    // Static AXI4 Write Channel Attributes (Write-Through is always single-beat)
    assign M_AWID    = {ID_WIDTH{1'b0}};
    assign M_AWLEN   = 8'd0;   // Single-beat write
    assign M_AWSIZE  = 3'b010; // 4 bytes per transfer
    assign M_AWBURST = 2'b01;  // INCR burst
    assign M_AWLOCK  = 1'b0;
    assign M_AWCACHE = 4'b0011;
    assign M_AWPROT  = 3'b000;
    assign M_AWQOS   = 4'b0000;
    assign M_WLAST   = 1'b1;   // Single-beat is always last

    // CPU Done Handshake: un-stalls CPU pipeline when transaction completes
    assign cpu_done = ((state == IDLE) && ((cpu_re || ld_pend) && cache_hit)) ||
                      ((state == MMIO_RD_R) && M_RVALID && M_RREADY) ||
                      ((state == WR_B) && M_BVALID && M_BREADY);


    // -------------------------------------------------------------------------
    // Main Cache and AXI4 Master Sequential Process
    // -------------------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state       <= IDLE;
            M_ARVALID   <= 1'b0;
            M_RREADY    <= 1'b0;
            M_AWVALID   <= 1'b0;
            M_WVALID    <= 1'b0;
            M_BREADY    <= 1'b0;
            refill_cnt  <= {WORD_W{1'b0}};
            M_ARADDR    <= 32'd0;
            M_AWADDR    <= 32'd0;
            M_WDATA     <= 32'd0;
            M_WSTRB     <= 4'b0000;
            is_mmio_req <= 1'b0;
            mmio_rdata  <= 32'd0;
            refill_way  <= 1'b0;
            ld_pend     <= 1'b0;
            lru         <= {NUM_SETS{1'b0}};
            valid0      <= {NUM_SETS{1'b0}};
            valid1      <= {NUM_SETS{1'b0}};
        end else if (flush) begin
            // Synchronous flush: invalidate all cache lines immediately
            state     <= IDLE;
            M_ARVALID <= 1'b0;
            M_RREADY  <= 1'b0;
            M_AWVALID <= 1'b0;
            M_WVALID  <= 1'b0;
            M_BREADY  <= 1'b0;
            valid0    <= {NUM_SETS{1'b0}};
            valid1    <= {NUM_SETS{1'b0}};
        end else begin
            // Update LRU tracking on a successful cache read hit
            if ((cpu_re || ld_pend) && cache_hit)
                lru[cpu_set] <= way0_hit;
            if (ld_pend && state == IDLE && cache_hit)
                ld_pend <= 1'b0;
            
            case (state)
                // -------------------------------------------------------------
                // IDLE: Dispatch CPU Memory Read / Write Requests
                // -------------------------------------------------------------
                IDLE: begin
                    is_mmio_req <= is_mmio;
                    if (cpu_we) begin
                        // Write-Through: Update cache line in place if present
                        if (cache_hit)               // data written by the RAM port above
                            lru[cpu_set] <= way0_hit;
                        // Always propagate write to memory / bus (Write-Through policy)
                        state     <= WR_AW_W;
                        M_AWADDR  <= {cpu_addr[31:2], 2'b00};
                        M_AWVALID <= 1'b1;
                        M_WDATA   <= cpu_wdata;
                        M_WSTRB   <= cpu_wstrb;
                        M_WVALID  <= 1'b1;
                        M_BREADY  <= 1'b0;
                    end else if (cpu_re && cpu_miss) begin
                        if (is_mmio) begin
                            // MMIO Single-Beat Read: bypass cache, request exact word address
                            state     <= MMIO_RD_AR;
                            M_ARVALID <= 1'b1;
                            M_ARADDR  <= {cpu_addr[31:2], 2'b00};
                            M_RREADY  <= 1'b0;
                        end else begin
                            // Cacheable Line Miss: issue burst read for entire cache line
                            state      <= RD_AR;
                            M_ARVALID  <= 1'b1;
                            M_ARADDR   <= {cpu_addr[31:LINE_LSB], {LINE_LSB{1'b0}}};
                            M_RREADY   <= 1'b0;
                            refill_cnt <= {WORD_W{1'b0}};
                            refill_way <= evict_way;
                            ld_pend    <= 1'b1;
                        end
                    end
                end
                
                // -------------------------------------------------------------
                // MMIO Single-Beat Read Sequence
                // -------------------------------------------------------------
                MMIO_RD_AR: begin
                    if (M_ARREADY && M_ARVALID) begin
                        M_ARVALID <= 1'b0;
                        state     <= MMIO_RD_R;
                        M_RREADY  <= 1'b1;
                    end
                end

                MMIO_RD_R: begin
                    if (M_RVALID && M_RREADY) begin
                        mmio_rdata <= M_RDATA;
                        if (M_RLAST) begin
                            state    <= IDLE;
                            M_RREADY <= 1'b0;
                        end
                    end
                end

                // -------------------------------------------------------------
                // Cache Line Multi-Beat Burst Refill Sequence
                // -------------------------------------------------------------
                RD_AR: begin
                    if (M_ARREADY && M_ARVALID) begin
                        M_ARVALID <= 1'b0;
                        state     <= RD_REFILL;
                        M_RREADY  <= 1'b1;
                    end
                end

                RD_REFILL: begin
                    if (M_RVALID && M_RREADY) begin
                        refill_cnt <= refill_cnt + 1'b1;
                        if (M_RLAST) begin
                            if (refill_way) valid1[cpu_set] <= 1'b1;
                            else            valid0[cpu_set] <= 1'b1;
                            lru[cpu_set] <= ~refill_way;
                            state        <= RD_WAIT;
                            M_RREADY     <= 1'b0;
                        end
                    end
                end

                // RD_WAIT: arrays re-read with the new line; the load then hits in IDLE
                RD_WAIT: state <= IDLE;
                
                // -------------------------------------------------------------
                // Write-Through Single-Beat Sequence (AW and W Handshakes)
                // -------------------------------------------------------------
                WR_AW_W: begin
                    if (M_AWREADY && M_AWVALID)
                        M_AWVALID <= 1'b0;
                    if (M_WREADY && M_WVALID)
                        M_WVALID  <= 1'b0;
                    if ((!M_AWVALID || M_AWREADY) && (!M_WVALID || M_WREADY)) begin
                        state    <= WR_B;
                        M_BREADY <= 1'b1; // Ready to receive write response
                    end
                end

                // -------------------------------------------------------------
                // WR_B: Await Write Response (B Channel Handshake)
                // -------------------------------------------------------------
                WR_B: begin
                    if (M_BVALID && M_BREADY) begin
                        M_BREADY <= 1'b0;
                        state    <= IDLE;
                    end
                end

                default: state <= IDLE;
            endcase
        end
    end

endmodule
