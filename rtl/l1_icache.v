// l1_icache.v - L1 Instruction Cache
// 2-way set-associative, read-only with AXI4 master for miss refills
module l1_icache #(
    parameter NUM_SETS       = 16,
    parameter WORDS_PER_LINE = 4,
    parameter NUM_WAYS       = 2,
    parameter ID_WIDTH       = 4
) (
    input  wire clk, rst_n, flush,
    // CPU side
    input  wire [31:0] cpu_addr,
    input  wire        cpu_req,
    output wire [31:0] cpu_rdata,
    output wire        cpu_hit,
    output wire        cpu_miss,
    // AXI4 master (read-only refill)
    output wire [ID_WIDTH-1:0] M_ARID,
    output reg  [31:0] M_ARADDR,
    output wire [7:0]  M_ARLEN,
    output wire [2:0]  M_ARSIZE,
    output wire [1:0]  M_ARBURST,
    output wire M_ARLOCK,
    output wire [3:0] M_ARCACHE,
    output wire [2:0] M_ARPROT,
    output wire [3:0] M_ARQOS,
    output reg  M_ARVALID,
    input  wire M_ARREADY,
    input  wire [ID_WIDTH-1:0] M_RID,
    input  wire [31:0] M_RDATA,
    input  wire [1:0]  M_RRESP,
    input  wire M_RLAST,
    input  wire M_RVALID,
    output reg  M_RREADY
);

    localparam LINE_LSB = $clog2(WORDS_PER_LINE) + 2;
    localparam TAG_LSB  = LINE_LSB + $clog2(NUM_SETS);
    localparam TAG_W    = 32 - TAG_LSB;
    localparam SET_W    = $clog2(NUM_SETS);
    localparam WORD_W   = $clog2(WORDS_PER_LINE);
    
    wire [TAG_W-1:0]  cpu_tag = cpu_addr[31:TAG_LSB];
    wire [SET_W-1:0]  cpu_set = (NUM_SETS > 1) ? cpu_addr[TAG_LSB-1:LINE_LSB] : 1'b0;
    wire [WORD_W-1:0] cpu_off = (WORDS_PER_LINE > 1) ? cpu_addr[LINE_LSB-1:2] : 1'b0;
    
    reg [TAG_W-1:0] tags  [0:NUM_SETS-1][0:NUM_WAYS-1];
    reg             valid [0:NUM_SETS-1][0:NUM_WAYS-1];
    reg [31:0]      data  [0:NUM_SETS-1][0:NUM_WAYS-1][0:WORDS_PER_LINE-1];
    reg             lru   [0:NUM_SETS-1];

    wire way0_hit = valid[cpu_set][0] && (tags[cpu_set][0] == cpu_tag);
    wire way1_hit = valid[cpu_set][1] && (tags[cpu_set][1] == cpu_tag);
    
    assign cpu_hit = cpu_req && (way0_hit || way1_hit);
    assign cpu_miss = cpu_req && !cpu_hit;
    assign cpu_rdata = way0_hit ? data[cpu_set][0][cpu_off] : (way1_hit ? data[cpu_set][1][cpu_off] : 32'h0);

    localparam IDLE = 2'b00, AR_ISSUE = 2'b01, REFILL = 2'b10;
    reg [1:0] state;
    
    wire evict_way = lru[cpu_set];
    reg [WORD_W-1:0] refill_cnt;
    
    assign M_ARID = 0;
    assign M_ARLEN = WORDS_PER_LINE - 1;
    assign M_ARSIZE = 3'b010;
    assign M_ARBURST = 2'b01;
    assign M_ARLOCK = 0;
    assign M_ARCACHE = 4'b0011;
    assign M_ARPROT = 0;
    assign M_ARQOS = 0;
    
    integer i, j, k;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= IDLE;
            M_ARVALID <= 0;
            M_RREADY <= 0;
            refill_cnt <= 0;
            M_ARADDR <= 0;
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
            for (i=0; i<NUM_SETS; i=i+1) begin
                for (j=0; j<NUM_WAYS; j=j+1) valid[i][j] <= 0;
            end
        end else begin
            if (cpu_hit) lru[cpu_set] <= way0_hit;
            
            case (state)
                IDLE: begin
                    if (cpu_miss) begin
                        state <= AR_ISSUE;
                        M_ARVALID <= 1'b1;
                        M_ARADDR <= {cpu_addr[31:LINE_LSB], {LINE_LSB{1'b0}}};
                        M_RREADY <= 1'b0;
                        refill_cnt <= 0;
                    end
                end
                AR_ISSUE: begin
                    if (M_ARREADY && M_ARVALID) begin
                        M_ARVALID <= 1'b0;
                        state <= REFILL;
                        M_RREADY <= 1'b1;
                    end
                end
                REFILL: begin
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
            endcase
        end
    end
endmodule
