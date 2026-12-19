
module axi4_npu_stream #(
    parameter ARRAY_SIZE  = 4,
    parameter DATA_WIDTH  = 8,
    parameter ACCUM_WIDTH = 32,
    parameter ID_WIDTH    = 4,
    parameter INPUT_FIFO_DEPTH = 16
) (
    input  wire clk,
    input  wire rst_n,
    
    // Full AXI4 slave port
    input  wire [ID_WIDTH-1:0] S_AWID,   input wire [31:0] S_AWADDR,
    input  wire [7:0] S_AWLEN, input wire [2:0] S_AWSIZE, input wire [1:0] S_AWBURST,
    input  wire S_AWLOCK, input wire [3:0] S_AWCACHE, input wire [2:0] S_AWPROT, input wire [3:0] S_AWQOS,
    input  wire S_AWVALID, output wire S_AWREADY,
    
    input  wire [31:0] S_WDATA, input wire [3:0] S_WSTRB, input wire S_WLAST,
    input  wire S_WVALID, output wire S_WREADY,
    
    output reg  [ID_WIDTH-1:0] S_BID, output wire [1:0] S_BRESP,
    output reg  S_BVALID, input wire S_BREADY,
    
    input  wire [ID_WIDTH-1:0] S_ARID, input wire [31:0] S_ARADDR,
    input  wire [7:0] S_ARLEN, input wire [2:0] S_ARSIZE, input wire [1:0] S_ARBURST,
    input  wire S_ARLOCK, input wire [3:0] S_ARCACHE, input wire [2:0] S_ARPROT, input wire [3:0] S_ARQOS,
    input  wire S_ARVALID, output wire S_ARREADY,
    
    output reg  [ID_WIDTH-1:0] S_RID, output reg [31:0] S_RDATA,
    output wire [1:0] S_RRESP, output reg S_RLAST,
    output reg  S_RVALID, input wire S_RREADY,
    
    output wire irq
);

    assign S_BRESP = 2'b00;
    assign S_RRESP = 2'b00;

    localparam ROW_WIDTH = ARRAY_SIZE * DATA_WIDTH;
    localparam WORDS_PER_ROW = (ROW_WIDTH + 31) / 32;

    // Small Sync FIFOs
    wire in_fifo_full, in_fifo_empty;
    reg in_fifo_rd;
    wire [31:0] in_fifo_dout;
    
    wire out_fifo_full, out_fifo_empty;
    reg out_fifo_wr;
    reg [31:0] out_fifo_din;
    
    // We'll use INPUT_FIFO_DEPTH for both input and output since it's symmetric enough
    localparam FIFO_PTR_WIDTH = $clog2(INPUT_FIFO_DEPTH);
    
    reg [31:0] in_ram [0:INPUT_FIFO_DEPTH-1];
    reg [FIFO_PTR_WIDTH:0] in_wr_ptr, in_rd_ptr;
    
    reg [31:0] out_ram [0:INPUT_FIFO_DEPTH-1];
    reg [FIFO_PTR_WIDTH:0] out_wr_ptr, out_rd_ptr;

    assign in_fifo_full = (in_wr_ptr[FIFO_PTR_WIDTH-1:0] == in_rd_ptr[FIFO_PTR_WIDTH-1:0]) && (in_wr_ptr[FIFO_PTR_WIDTH] != in_rd_ptr[FIFO_PTR_WIDTH]);
    assign in_fifo_empty = (in_wr_ptr == in_rd_ptr);
    assign in_fifo_dout = in_ram[in_rd_ptr[FIFO_PTR_WIDTH-1:0]];

    assign out_fifo_full = (out_wr_ptr[FIFO_PTR_WIDTH-1:0] == out_rd_ptr[FIFO_PTR_WIDTH-1:0]) && (out_wr_ptr[FIFO_PTR_WIDTH] != out_rd_ptr[FIFO_PTR_WIDTH]);
    assign out_fifo_empty = (out_wr_ptr == out_rd_ptr);
    
    // AXI Write Channel -> Input FIFO
    reg aw_received; reg [ID_WIDTH-1:0] awid_r;
    assign S_AWREADY = !aw_received && !S_BVALID;
    assign S_WREADY  = !in_fifo_full && !S_BVALID;
    
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            S_BVALID <= 0; aw_received <= 0; in_wr_ptr <= 0; S_BID <= 0;
        end else begin
            if (S_AWVALID && S_AWREADY) begin
            $display("[%0t] NPU_STREAM AW_ACCEPT S_AWADDR=%x", $time, S_AWADDR);
                aw_received <= 1; awid_r <= S_AWID;
            end
            if (S_WVALID && S_WREADY) begin
            $display("[%0t] NPU_STREAM W_ACCEPT S_WDATA=%x", $time, S_WDATA);
                in_ram[in_wr_ptr[FIFO_PTR_WIDTH-1:0]] <= S_WDATA;
                in_wr_ptr <= in_wr_ptr + 1;
                if (S_WLAST) begin
                    S_BVALID <= 1; S_BID <= awid_r; aw_received <= 0;
                end
            end
            if (S_BVALID && S_BREADY) S_BVALID <= 0;
        end
    end

    // AXI Read Channel <- Output FIFO
    reg ar_received; reg [ID_WIDTH-1:0] arid_r; reg [7:0] arlen_r;
    assign S_ARREADY = !ar_received && !S_RVALID;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            S_RVALID <= 0; ar_received <= 0; out_rd_ptr <= 0; S_RID <= 0; S_RLAST <= 0;
            S_RDATA <= 0; arlen_r <= 0;
        end else begin
            if (S_ARVALID && S_ARREADY) begin
                ar_received <= 1; arid_r <= S_ARID; arlen_r <= S_ARLEN;
            end
            
            if (ar_received && !S_RVALID && !out_fifo_empty) begin
                S_RVALID <= 1;
                S_RDATA <= out_ram[out_rd_ptr[FIFO_PTR_WIDTH-1:0]];
                out_rd_ptr <= out_rd_ptr + 1;
                S_RID <= arid_r;
                if (arlen_r == 0) begin
                    S_RLAST <= 1;
                end else begin
                    S_RLAST <= 0;
                    arlen_r <= arlen_r - 1;
                end
            end
            
            if (S_RVALID && S_RREADY) begin
                if (S_RLAST) begin
                    S_RVALID <= 0; S_RLAST <= 0; ar_received <= 0;
                end else begin
                    if (!out_fifo_empty) begin
                        S_RDATA <= out_ram[out_rd_ptr[FIFO_PTR_WIDTH-1:0]];
                        out_rd_ptr <= out_rd_ptr + 1;
                        if (arlen_r == 0) S_RLAST <= 1;
                        else arlen_r <= arlen_r - 1;
                    end else begin
                        S_RVALID <= 0; // Wait for data
                    end
                end
            end
        end
    end

    // NPU Engine
    reg sys_enable, sys_load_wt, sys_clear;
    wire [ROW_WIDTH-1:0] sys_weight;
    wire [ROW_WIDTH-1:0] sys_act;
    wire [(ARRAY_SIZE*ACCUM_WIDTH)-1:0] sys_bias;
    wire [(ARRAY_SIZE*ACCUM_WIDTH)-1:0] sys_accum_out;
    wire sys_out_valid;

    // Internal buffering
    localparam WEIGHT_WORDS = ARRAY_SIZE * WORDS_PER_ROW;
    localparam BIAS_WORDS = (ARRAY_SIZE * ACCUM_WIDTH + 31) / 32;
    
    reg [31:0] weight_buf [0:WEIGHT_WORDS-1];
    reg [31:0] act_buf [0:WORDS_PER_ROW-1];
    reg [31:0] bias_buf [0:BIAS_WORDS-1];
    reg en_bias, en_relu;

    genvar i;
    generate
        for (i=0; i<WORDS_PER_ROW; i=i+1) begin : gen_w
            // sys_weight is just one row. We feed one row at a time.
            // Wait, we need to mux the weight_buf based on the row we are loading!
            // Actually, we can just feed it dynamically.
        end
        for (i=0; i<ARRAY_SIZE; i=i+1) begin : gen_b
            assign sys_bias[i*32 +: 32] = bias_buf[i];
        end
    endgenerate

    // Dynamic weight row selector
    reg [31:0] item_idx, word_idx;
    wire [31:0] current_weight_row = item_idx;
    generate
        for (i=0; i<WORDS_PER_ROW; i=i+1) begin : gen_w2
            assign sys_weight[i*32 +: 32] = weight_buf[current_weight_row * WORDS_PER_ROW + i];
            assign sys_act[i*32 +: 32] = act_buf[i];
        end
    endgenerate

    npu_systolic_array #(.ARRAY_SIZE(ARRAY_SIZE), .DATA_WIDTH(DATA_WIDTH), .ACCUM_WIDTH(ACCUM_WIDTH)) u_npu (
        .clk(clk), .rst_n(rst_n & ~sys_clear), .enable(sys_enable), .load_weights(sys_load_wt),
        .weight_in(sys_weight), .activation_in(sys_act), .bias_in(sys_bias),
        .enable_bias(en_bias), .enable_relu(en_relu), .accum_out(sys_accum_out), .out_valid(sys_out_valid)
    );

    // Stream FSM
    localparam ST_HDR = 0, ST_W = 1, ST_B = 2, ST_A = 3, ST_LOAD_W = 4, ST_COMPUTE = 5, ST_WRITE = 6, ST_LOAD_W_WAIT = 7;
    reg [3:0] state;
    
    
    
    reg [(ARRAY_SIZE*ACCUM_WIDTH)-1:0] shift_bias;
    
    reg has_weights, has_biases, do_compute;

    assign irq = 0; // Not used for stream

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= ST_HDR; in_fifo_rd <= 0; out_fifo_wr <= 0; out_fifo_din <= 0;
            sys_enable <= 0; sys_load_wt <= 0; sys_clear <= 0;
            item_idx <= 0; word_idx <= 0; shift_bias <= 0; 
            has_weights <= 0; has_biases <= 0; do_compute <= 0;
            in_rd_ptr <= 0; out_wr_ptr <= 0;
        end else begin
            in_fifo_rd <= 0; out_fifo_wr <= 0; sys_load_wt <= 0; sys_clear <= 0; sys_enable <= 0;
            
            case (state)
                ST_HDR: begin
                    
                    if (!in_fifo_empty) begin
                        in_fifo_rd <= 1;
                        has_weights <= in_fifo_dout[0];
                        has_biases <= in_fifo_dout[1];
                        do_compute <= in_fifo_dout[2];
                        en_bias <= in_fifo_dout[1];
                        en_relu <= in_fifo_dout[3]; // Now controllable via bit 3
                        sys_clear <= 1; // Reset NPU for fresh run
                        
                        item_idx <= 0; word_idx <= 0;
                        if (in_fifo_dout[0]) state <= ST_W;
                        else if (in_fifo_dout[1]) state <= ST_B;
                        else if (in_fifo_dout[2]) state <= ST_A;
                        else state <= ST_HDR;
                    end
                end
                
                ST_W: begin
                    if (!in_fifo_empty) begin
                        in_fifo_rd <= 1;
                        weight_buf[item_idx * WORDS_PER_ROW + word_idx] <= in_fifo_dout;
                        if (word_idx == WORDS_PER_ROW - 1) begin
                            word_idx <= 0;
                            if (item_idx == ARRAY_SIZE - 1) begin
                                item_idx <= 0;
                                if (has_biases) state <= ST_B;
                                else if (do_compute) state <= ST_A;
                                else state <= ST_HDR;
                            end else item_idx <= item_idx + 1;
                        end else word_idx <= word_idx + 1;
                    end
                end
                
                ST_B: begin
                    if (!in_fifo_empty) begin
                        in_fifo_rd <= 1;
                        bias_buf[item_idx] <= in_fifo_dout;
                        if (item_idx == ARRAY_SIZE - 1) begin
                            item_idx <= 0;
                            if (do_compute) state <= ST_A;
                            else state <= ST_HDR;
                        end else item_idx <= item_idx + 1;
                    end
                end
                
                ST_A: begin
                    if (!in_fifo_empty) begin
                        in_fifo_rd <= 1;
                        act_buf[word_idx] <= in_fifo_dout;
                        if (word_idx == WORDS_PER_ROW - 1) begin
                            item_idx <= 0; word_idx <= 0;
                            state <= ST_LOAD_W;
                        end else word_idx <= word_idx + 1;
                    end
                end
                
                ST_LOAD_W: begin
                    sys_load_wt <= 1;
                    
                    state <= ST_LOAD_W_WAIT;
                end
                ST_LOAD_W_WAIT: begin
                    if (item_idx == ARRAY_SIZE - 1) begin
                        state <= ST_COMPUTE;
                        sys_enable <= 1;
                        item_idx <= 0;
                    end else begin
                        item_idx <= item_idx + 1;
                        state <= ST_LOAD_W;
                    end
                end
                
                ST_COMPUTE: begin
                    $display("[%0t] NPU ST_COMPUTE", $time);
                    sys_enable <= 1;
                    if (sys_out_valid) begin 
                        item_idx <= 0; state <= ST_WRITE; shift_bias <= sys_accum_out; 
                        sys_enable <= 0;
                    end
                end
                
                ST_WRITE: begin
                    $display("[%0t] NPU ST_WRITE. out_fifo_wr=%b", $time, !out_fifo_full);
                    if (!out_fifo_full) begin
                        out_fifo_wr <= 1;
                        out_fifo_din <= shift_bias[31:0];
                        shift_bias <= {{32{1'b0}}, shift_bias[(ARRAY_SIZE*ACCUM_WIDTH)-1:32]};
                        if (item_idx == ARRAY_SIZE - 1) begin state <= ST_HDR; end
                        else begin item_idx <= item_idx + 1; end
                    end
                end
            endcase
            
            // Advance in_rd_ptr only on the cycle AFTER in_fifo_rd, 
            // since in_fifo_dout is combinational. Actually, standard FWFT FIFO needs ptr inc.
            if (in_fifo_rd) in_rd_ptr <= in_rd_ptr + 1;
            if (out_fifo_wr) begin
                out_ram[out_wr_ptr[FIFO_PTR_WIDTH-1:0]] <= out_fifo_din;
                out_wr_ptr <= out_wr_ptr + 1;
            end
        end
    end
endmodule
