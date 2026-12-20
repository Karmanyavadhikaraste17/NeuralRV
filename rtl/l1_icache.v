// =============================================================================
// Module Name:   l1_icache
// Subsystem:     CPU Core Pipeline / Memory Subsystem & L1 Instruction Cache
// Architecture:  2-Way Set-Associative Read-Only L1 Cache with AXI4 Burst Refill
// Purpose:       Provides low-latency single-cycle instruction access for the
//                CPU fetch stage. Features 2-way set associativity, pseudo-LRU
//                line replacement, block-aligned multi-beat burst line refills
//                via an AXI4 read master interface, and cache flush capability.
// Clock/Reset:   - clk:   System clock
//                - rst_n: Asynchronous active-low reset
// Interfaces:    - CPU Fetch interface: cpu_addr, cpu_req, cpu_rdata, cpu_hit, cpu_miss
//                - AXI4 Master Read Address (AR) Channel
//                - AXI4 Master Read Data (R) Channel
// Parameters:    - NUM_SETS: Number of cache sets (default 16)
//                - WORDS_PER_LINE: Number of 32-bit words per line (default 4 -> 16 bytes)
//                - NUM_WAYS: Degree of set associativity (default 2)
//                - ID_WIDTH: AXI transaction ID bus width (default 4)
//
// BLOCK-RAM VERSION (Dec 2026). Tag and data arrays are now plain synchronous-
// read memories without reset (one per way), so Quartus/Yosys map them to M9K
// block RAM instead of ~5 k flip-flops per cache. To keep single-cycle hits the
// pipeline supplies cpu_addr_next (the value cpu_addr will hold after the next
// clock edge); the arrays are read with it one cycle early, so their registered
// outputs always belong to the current cpu_addr. Only valid[] and lru[] stay in
// flip-flops (resettable / flushable). Behavioural differences:
//   * after the last refill beat the FSM spends one cycle in RF_WAIT so the
//     freshly written word/tag is re-read (block RAM returns old data on a
//     same-edge read/write); a miss costs +1 cycle;
//   * hits are only reported in IDLE (no hit-under-refill).
// Requires NUM_WAYS == 2 (as before).
// =============================================================================

`timescale 1ns/1ps

module l1_icache #(
    parameter NUM_SETS       = 16, // Number of sets (must be power of 2)
    parameter WORDS_PER_LINE = 4,  // Line length in 32-bit words (e.g., 4 words = 16 bytes)
    parameter NUM_WAYS       = 2,  // 2-way set-associative organization
    parameter ID_WIDTH       = 4   // AXI4 Master ID width
) (
    input  wire        clk,        // Core system clock
    input  wire        rst_n,      // Asynchronous active-low reset
    input  wire        flush,      // Synchronous cache invalidation flush pulse

    // =========================================================================
    // CPU Core Instruction Fetch Port
    // =========================================================================
    input  wire [31:0] cpu_addr,   // 32-bit instruction virtual/physical fetch address
    input  wire [31:0] cpu_addr_next, // value cpu_addr takes at the next clock edge
    input  wire        cpu_req,    // Instruction fetch request strobe
    output wire [31:0] cpu_rdata,  // 32-bit instruction payload returned to fetch stage
    output wire        cpu_hit,    // High when requested address hits in Way 0 or Way 1
    output wire        cpu_miss,   // High when requested address misses, triggering refill
    output wire        idle,       // No refill in progress (used by the core's WFI clock gate, Dec 2026)

    // =========================================================================
    // AXI4 Master Read-Only Refill Interface
    // =========================================================================
    // Read Address (AR) Channel
    output wire [ID_WIDTH-1:0] M_ARID,    // Read transaction ID tag
    output reg  [31:0]         M_ARADDR,  // Read burst base address (aligned to cache line)
    output wire [7:0]          M_ARLEN,   // Burst length: WORDS_PER_LINE - 1 (e.g., 3 for 4 beats)
    output wire [2:0]          M_ARSIZE,  // Burst beat size: 3'b010 (4 bytes / 32 bits per transfer)
    output wire [1:0]          M_ARBURST, // Burst type: 2'b01 (Incremental burst - INCR)
    output wire                M_ARLOCK,  // Atomic lock indicator
    output wire [3:0]          M_ARCACHE, // Cache attributes: 4'b0011 (Modifiable/Bufferable)
    output wire [2:0]          M_ARPROT,  // Protection level: 3'b000 (Privileged/Secure access)
    output wire [3:0]          M_ARQOS,   // Quality of Service signaling
    output reg                 M_ARVALID, // Read address valid handshake
    input  wire                M_ARREADY, // Read address ready handshake

    // Read Data (R) Channel
    input  wire [ID_WIDTH-1:0] M_RID,     // Read response ID tag
    input  wire [31:0]         M_RDATA,   // Read beat data payload
    input  wire [1:0]          M_RRESP,   // Read response status
    input  wire                M_RLAST,   // Final beat indicator of the burst transfer
    input  wire                M_RVALID,  // Read data valid handshake
    output reg                 M_RREADY   // Read data ready handshake
);

    // -------------------------------------------------------------------------
    // Address Bitfield Slicing Calculations
    // -------------------------------------------------------------------------
    localparam LINE_LSB = $clog2(WORDS_PER_LINE) + 2;            // Byte offset within cache line (4 bits for 16B)
    localparam TAG_LSB  = LINE_LSB + $clog2(NUM_SETS);           // Set index base bit (8 bits for 16 sets)
    localparam TAG_W    = 32 - TAG_LSB;                          // Tag width (24 bits)
    localparam SET_W    = $clog2(NUM_SETS);                      // Set index width (4 bits)
    localparam WORD_W   = $clog2(WORDS_PER_LINE);                 // Word offset within line (2 bits)
    
    // Address field extraction
    wire [TAG_W-1:0]  cpu_tag = cpu_addr[31:TAG_LSB];
    wire [SET_W-1:0]  cpu_set = (NUM_SETS > 1) ? cpu_addr[TAG_LSB-1:LINE_LSB] : {SET_W{1'b0}};
    wire [WORD_W-1:0] cpu_off = (WORDS_PER_LINE > 1) ? cpu_addr[LINE_LSB-1:2] : {WORD_W{1'b0}};
    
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
    reg [NUM_SETS-1:0] lru;            // 0 = Way 0 is LRU (evict Way 0), 1 = Way 1 is LRU

    // Synchronous reads, addressed with next-cycle address
    reg [TAG_W-1:0] tag_q0, tag_q1;
    reg [31:0]      data_q0, data_q1;
    always @(posedge clk) begin
        tag_q0  <= tag_w0[nxt_set];
        tag_q1  <= tag_w1[nxt_set];
        data_q0 <= data_w0[{nxt_set, nxt_off}];
        data_q1 <= data_w1[{nxt_set, nxt_off}];
    end

    // -------------------------------------------------------------------------
    // AXI4 Master Controller FSM State Encodings
    // -------------------------------------------------------------------------
    localparam IDLE     = 2'b00; // Idle monitoring for CPU fetch misses
    localparam AR_ISSUE = 2'b01; // Issuing burst read address on AXI4 AR channel
    localparam REFILL   = 2'b10; // Receiving burst read data beats on AXI4 R channel
    localparam RF_WAIT  = 2'b11; // One cycle: re-read the arrays after the refill

    reg [1:0] state;

    // -------------------------------------------------------------------------
    // Tag Comparison and Hit Detection (only in IDLE, see header)
    // -------------------------------------------------------------------------
    wire way0_hit = (state == IDLE) && valid0[cpu_set] && (tag_q0 == cpu_tag);
    wire way1_hit = (state == IDLE) && valid1[cpu_set] && (tag_q1 == cpu_tag);

    assign cpu_hit   = cpu_req && (way0_hit || way1_hit);
    assign cpu_miss  = cpu_req && !(way0_hit || way1_hit);
    assign idle      = (state == IDLE);
    assign cpu_rdata = way0_hit ? data_q0 : way1_hit ? data_q1 : 32'h0;

    // Determine target way for eviction based on LRU state
    wire evict_way = lru[cpu_set];

    // FIX (Dec 2026): set/tag/way of the line being refilled are latched when
    // the miss is detected (the fetch PC can be redirected during the burst).
    reg [SET_W-1:0] refill_set;
    reg [TAG_W-1:0] refill_tag;
    reg             refill_way;
    reg [WORD_W-1:0] refill_cnt; // Beat counter within the refill burst

    // Block-RAM write ports (refill only)
    wire rf_beat = (state == REFILL) && M_RVALID && M_RREADY;
    always @(posedge clk) begin
        if (rf_beat && !refill_way) data_w0[{refill_set, refill_cnt}] <= M_RDATA;
        if (rf_beat &&  refill_way) data_w1[{refill_set, refill_cnt}] <= M_RDATA;
        if (rf_beat && M_RLAST && !refill_way) tag_w0[refill_set] <= refill_tag;
        if (rf_beat && M_RLAST &&  refill_way) tag_w1[refill_set] <= refill_tag;
    end

    // Static AXI4 bus attributes
    assign M_ARID    = {ID_WIDTH{1'b0}};
    assign M_ARLEN   = WORDS_PER_LINE - 1; // 4 words -> length of 3 (4 beats)
    assign M_ARSIZE  = 3'b010;             // 4 bytes per transfer beat
    assign M_ARBURST = 2'b01;              // INCR burst mode
    assign M_ARLOCK  = 1'b0;
    assign M_ARCACHE = 4'b0011;            // Modifiable and bufferable
    assign M_ARPROT  = 3'b000;
    assign M_ARQOS   = 4'b0000;
    
    // -------------------------------------------------------------------------
    // Cache Control and Refill State Machine
    // -------------------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state      <= IDLE;
            M_ARVALID  <= 1'b0;
            M_RREADY   <= 1'b0;
            refill_cnt <= {WORD_W{1'b0}};
            M_ARADDR   <= 32'd0;
            refill_set <= {SET_W{1'b0}};
            refill_tag <= {TAG_W{1'b0}};
            refill_way <= 1'b0;
            lru        <= {NUM_SETS{1'b0}};
            valid0     <= {NUM_SETS{1'b0}};
            valid1     <= {NUM_SETS{1'b0}};
        end else if (flush) begin
            // Synchronous flush: invalidate all cache lines immediately
            state     <= IDLE;
            M_ARVALID <= 1'b0;
            M_RREADY  <= 1'b0;
            valid0    <= {NUM_SETS{1'b0}};
            valid1    <= {NUM_SETS{1'b0}};
        end else begin
            // Update LRU tracking on a successful cache hit
            if (cpu_hit)
                lru[cpu_set] <= way0_hit; // If Way 0 hit, Way 1 becomes LRU (1)

            case (state)
                IDLE: begin
                    if (cpu_miss) begin
                        state      <= AR_ISSUE;
                        M_ARVALID  <= 1'b1;
                        M_ARADDR   <= {cpu_addr[31:LINE_LSB], {LINE_LSB{1'b0}}};
                        M_RREADY   <= 1'b0;
                        refill_cnt <= {WORD_W{1'b0}};
                        refill_set <= cpu_set;
                        refill_tag <= cpu_tag;
                        refill_way <= evict_way;
                    end
                end

                AR_ISSUE: begin
                    if (M_ARREADY && M_ARVALID) begin
                        M_ARVALID <= 1'b0;
                        state     <= REFILL;
                        M_RREADY  <= 1'b1;
                    end
                end

                REFILL: begin
                    if (M_RVALID && M_RREADY) begin
                        refill_cnt <= refill_cnt + 1'b1;
                        if (M_RLAST) begin
                            if (refill_way) valid1[refill_set] <= 1'b1;
                            else            valid0[refill_set] <= 1'b1;
                            lru[refill_set] <= ~refill_way;
                            state           <= RF_WAIT;
                            M_RREADY        <= 1'b0;
                        end
                    end
                end

                RF_WAIT: state <= IDLE;   // arrays re-read with the new contents

                default: state <= IDLE;
            endcase
        end
    end

endmodule
