// l1_dcache.v - L1 Data Cache
// 2-way set-associative, write-through policy, full AXI4 master
// Enhanced with MMIO Bypass: Memory accesses with bit 31 set bypass the cache
// and perform single-beat AXI transactions instead of bursts.
module l1_dcache #(
    parameter NUM_SETS       = 16,
    parameter WORDS_PER_LINE = 4,
    parameter NUM_WAYS       = 2,
    parameter ID_WIDTH       = 4
) (
    input  wire clk, rst_n, flush,
    // CPU side
    input  wire [31:0] cpu_addr,
    input  wire [31:0] cpu_wdata,
    input  wire [3:0]  cpu_wstrb,
    input  wire        cpu_we, cpu_re,
    output wire [31:0] cpu_rdata,
    output wire        cpu_hit,
    output wire        cpu_miss,
    output wire        cpu_done,
    // Full AXI4 master
    output wire [ID_WIDTH-1:0] M_AWID,
    output reg [31:0] M_AWADDR, output wire [7:0] M_AWLEN, output wire [2:0] M_AWSIZE, output wire [1:0] M_AWBURST,
    output wire M_AWLOCK, output wire [3:0] M_AWCACHE, output wire [2:0] M_AWPROT, output wire [3:0] M_AWQOS,
    output reg M_AWVALID, input wire M_AWREADY,
    output reg [31:0] M_WDATA, output reg [3:0] M_WSTRB, output wire M_WLAST, output reg M_WVALID, input wire M_WREADY,
    input wire [ID_WIDTH-1:0] M_BID, input wire [1:0] M_BRESP, input wire M_BVALID, output reg M_BREADY,
    output wire [ID_WIDTH-1:0] M_ARID,
    output reg [31:0] M_ARADDR, output wire [7:0] M_ARLEN, output wire [2:0] M_ARSIZE, output wire [1:0] M_ARBURST,
    output wire M_ARLOCK, output wire [3:0] M_ARCACHE, output wire [2:0] M_ARPROT, output wire [3:0] M_ARQOS,
    output reg M_ARVALID, input wire M_ARREADY,
    input wire [ID_WIDTH-1:0] M_RID, input wire [31:0] M_RDATA, input wire [1:0] M_RRESP, input wire M_RLAST, input wire M_RVALID,
    output reg M_RREADY
);
    localparam LINE_LSB = $clog2(WORDS_PER_LINE) + 2;
    localparam TAG_LSB  = LINE_LSB + $clog2(NUM_SETS);
    localparam TAG_W    = 32 - TAG_LSB;
    localparam SET_W    = $clog2(NUM_SETS);
    localparam WORD_W   = $clog2(WORDS_PER_LINE);
    
    wire [TAG_W-1:0]  cpu_tag = cpu_addr[31:TAG_LSB];
    wire [SET_W-1:0]  cpu_set = (NUM_SETS > 1) ? cpu_addr[TAG_LSB-1:LINE_LSB] : 1'b0;
    wire [WORD_W-1:0] cpu_off = (WORDS_PER_LINE > 1) ? cpu_addr[LINE_LSB-1:2] : 1'b0;
    
    wire is_mmio = cpu_addr[31]; // High bit indicates peripheral space
    reg is_mmio_req;             // Registered during FSM
    reg [31:0] mmio_rdata;       // Holds result of MMIO single-beat read
    
    reg [TAG_W-1:0] tags  [0:NUM_SETS-1][0:NUM_WAYS-1];
    reg             valid [0:NUM_SETS-1][0:NUM_WAYS-1];
    reg [31:0]      data  [0:NUM_SETS-1][0:NUM_WAYS-1][0:WORDS_PER_LINE-1];
    reg             lru   [0:NUM_SETS-1];

    // MMIO accesses NEVER hit in the cache
    wire way0_hit = valid[cpu_set][0] && (tags[cpu_set][0] == cpu_tag) && !is_mmio;
    wire way1_hit = valid[cpu_set][1] && (tags[cpu_set][1] == cpu_tag) && !is_mmio;
    wire cache_hit = way0_hit || way1_hit;
    
    assign cpu_hit = (cpu_re || cpu_we) && cache_hit;
    assign cpu_miss = (cpu_re) && !cache_hit;
    
    localparam IDLE = 3'b000, RD_AR = 3'b001, RD_REFILL = 3'b010, WR_AW_W = 3'b011, WR_B = 3'b100, MMIO_RD_AR = 3'b101, MMIO_RD_R = 3'b110;
    reg [2:0] state;

    wire evict_way = lru[cpu_set];
    reg [WORD_W-1:0] refill_cnt;

    wire is_refill_done = (state == RD_REFILL && M_RVALID && M_RREADY && M_RLAST);
    wire [31:0] refill_rdata = (cpu_off == refill_cnt) ? M_RDATA : data[cpu_set][evict_way][cpu_off];

    // Mux cache hit data or MMIO bypass data (route M_RDATA directly on completion cycle)
    assign cpu_rdata = is_mmio ? ((state == MMIO_RD_R) ? M_RDATA : mmio_rdata) : 
                       way0_hit ? data[cpu_set][0][cpu_off] : 
                       way1_hit ? data[cpu_set][1][cpu_off] : 
                       is_refill_done ? refill_rdata : 32'h0;
    
    assign M_ARID = 0;
    assign M_ARLEN = is_mmio_req ? 8'd0 : (WORDS_PER_LINE - 1); // MMIO gets single-beat!
    assign M_ARSIZE = 3'b010;
    assign M_ARBURST = 2'b01;
    assign M_ARLOCK = 0;
    assign M_ARCACHE = 4'b0011;
    assign M_ARPROT = 0;
    assign M_ARQOS = 0;
    
    assign M_AWID = 0;
    assign M_AWLEN = 0; // Writes are ALWAYS write-through single beat
    assign M_AWSIZE = 3'b010;
    assign M_AWBURST = 2'b01;
    assign M_AWLOCK = 0;
    assign M_AWCACHE = 4'b0011;
    assign M_AWPROT = 0;
    assign M_AWQOS = 0;
    assign M_WLAST = 1'b1;

    assign cpu_done = ((state == IDLE) && (cpu_re && cache_hit)) ||
                      ((state == RD_REFILL) && M_RVALID && M_RREADY && M_RLAST) ||
                      ((state == MMIO_RD_R) && M_RVALID && M_RREADY) ||
                      ((state == WR_B) && M_BVALID && M_BREADY);

    integer i, j, k;


    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= IDLE;
            M_ARVALID <= 0;
            M_RREADY <= 0;
            M_AWVALID <= 0;
            M_WVALID <= 0;
            M_BREADY <= 0;
            refill_cnt <= 0;
            M_ARADDR <= 0;
            M_AWADDR <= 0;
            M_WDATA <= 0;
            M_WSTRB <= 0;
            is_mmio_req <= 0;
            mmio_rdata <= 0;
            for (i=0; i<NUM_SETS; i=i+1) begin
                lru[i] <= 0;
                for (j=0; j<NUM_WAYS; j=j+1) begin
                    valid[i][j] <= 0;
                    tags[i][j] <= 0;
                    for (k=0; k<WORDS_PER_LINE; k=k+1) data[i][j][k] <= 0;
                end
            end
        end else if (flush) begin
            state <= IDLE;
            M_ARVALID <= 0;
            M_RREADY <= 0;
            M_AWVALID <= 0;
            M_WVALID <= 0;
            M_BREADY <= 0;
            for (i=0; i<NUM_SETS; i=i+1) begin
                for (j=0; j<NUM_WAYS; j=j+1) valid[i][j] <= 0;
            end
        end else begin
            if (cpu_re && cache_hit) lru[cpu_set] <= way0_hit;
            
            case (state)
                IDLE: begin
                    is_mmio_req <= is_mmio;
                    if (cpu_we) begin
                        if (cache_hit) begin // Update cache if present (write-through)
                            if (cpu_wstrb[0]) data[cpu_set][way1_hit][cpu_off][7:0] <= cpu_wdata[7:0];
                            if (cpu_wstrb[1]) data[cpu_set][way1_hit][cpu_off][15:8] <= cpu_wdata[15:8];
                            if (cpu_wstrb[2]) data[cpu_set][way1_hit][cpu_off][23:16] <= cpu_wdata[23:16];
                            if (cpu_wstrb[3]) data[cpu_set][way1_hit][cpu_off][31:24] <= cpu_wdata[31:24];
                            lru[cpu_set] <= way0_hit;
                        end
                        // Always send to memory (Write Through)
                        state <= WR_AW_W;
                        M_AWADDR <= {cpu_addr[31:2], 2'b00};
                        M_AWVALID <= 1'b1;
                        M_WDATA <= cpu_wdata;
                        M_WSTRB <= cpu_wstrb;
                        M_WVALID <= 1'b1;
                        M_BREADY <= 1'b0;
                    end else if (cpu_re && cpu_miss) begin
                        if (is_mmio) begin
                            state <= MMIO_RD_AR;
                            M_ARVALID <= 1'b1;
                            M_ARADDR <= {cpu_addr[31:2], 2'b00}; // Exact address for MMIO
                            M_RREADY <= 1'b0;
                        end else begin
                            state <= RD_AR;
                            M_ARVALID <= 1'b1;
                            M_ARADDR <= {cpu_addr[31:LINE_LSB], {LINE_LSB{1'b0}}}; // Block aligned
                            M_RREADY <= 1'b0;
                            refill_cnt <= 0;
                        end
                    end
                end
                
                // ---- MMIO Single Beat Read ----
                MMIO_RD_AR: begin
                    if (M_ARREADY && M_ARVALID) begin
                        M_ARVALID <= 1'b0;
                        state <= MMIO_RD_R;
                        M_RREADY <= 1'b1;
                    end
                end
                MMIO_RD_R: begin
                    if (M_RVALID && M_RREADY) begin
                        mmio_rdata <= M_RDATA;
                        if (M_RLAST) begin
                            state <= IDLE;
                            M_RREADY <= 1'b0;
                        end
                    end
                end

                // ---- Cache Line Burst Refill ----
                RD_AR: begin
                    if (M_ARREADY && M_ARVALID) begin
                        M_ARVALID <= 1'b0;
                        state <= RD_REFILL;
                        M_RREADY <= 1'b1;
                    end
                end
                RD_REFILL: begin
                    if (M_RVALID && M_RREADY) begin
                        data[cpu_set][evict_way][refill_cnt] <= M_RDATA;
                        refill_cnt <= refill_cnt + 1;
                        if (M_RLAST) begin
                            tags[cpu_set][evict_way] <= cpu_tag;
                            valid[cpu_set][evict_way] <= 1'b1;
                            lru[cpu_set] <= ~evict_way;
                            state <= IDLE;
                            M_RREADY <= 1'b0;
                        end
                    end
                end
                
                // ---- Write-Through (Single Beat) ----
                WR_AW_W: begin
                    if (M_AWREADY && M_AWVALID) M_AWVALID <= 1'b0;
                    if (M_WREADY && M_WVALID) M_WVALID <= 1'b0;
                    if ((!M_AWVALID || M_AWREADY) && (!M_WVALID || M_WREADY)) begin
                        state <= WR_B;
                        M_BREADY <= 1'b1;
                    end
                end
                WR_B: begin
                    if (M_BVALID && M_BREADY) begin
                        M_BREADY <= 1'b0;
                        state <= IDLE;
                    end
                end
            endcase
        end
    end
endmodule
