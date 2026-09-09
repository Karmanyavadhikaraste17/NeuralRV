module branch_predictor #(
    parameter BTB_ENTRIES = 64,
    parameter BHT_ENTRIES = 256
) (
    input  wire clk, rst_n,
    // Prediction (IF stage, combinational)
    input  wire [31:0] pc,
    output wire        pred_taken,
    output wire [31:0] pred_target,
    output wire        pred_valid,
    // Update (EX stage)
    input  wire        update_en,
    input  wire [31:0] update_pc,
    input  wire [31:0] update_target,
    input  wire        update_taken,
    input  wire        update_is_branch
);

    localparam BHT_IDX_BITS = 8;
    localparam BTB_IDX_BITS = 6;
    localparam BTB_TAG_BITS = 32 - BTB_IDX_BITS - 2;

    wire [BHT_IDX_BITS-1:0] bht_idx = pc[9:2];
    wire [BHT_IDX_BITS-1:0] update_bht_idx = update_pc[9:2];

    wire [BTB_IDX_BITS-1:0] btb_idx = pc[7:2];
    wire [BTB_TAG_BITS-1:0] btb_pc_tag = pc[31:8];
    wire [BTB_IDX_BITS-1:0] update_btb_idx = update_pc[7:2];
    wire [BTB_TAG_BITS-1:0] update_btb_tag = update_pc[31:8];

    reg [1:0]              bht [0:BHT_ENTRIES-1];
    reg [BTB_TAG_BITS-1:0] btb_tag [0:BTB_ENTRIES-1];
    reg [31:0]             btb_target [0:BTB_ENTRIES-1];
    reg [BTB_ENTRIES-1:0]  btb_valid;

    // Prediction logic
    assign pred_taken  = bht[bht_idx][1];
    assign pred_valid  = btb_valid[btb_idx] && (btb_tag[btb_idx] == btb_pc_tag);
    assign pred_target = btb_target[btb_idx];

    integer i;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            btb_valid <= {BTB_ENTRIES{1'b0}};
            for (i = 0; i < BHT_ENTRIES; i = i + 1) begin
                bht[i] <= 2'b01;
            end
        end else if (update_en && update_is_branch) begin
            // Update BHT
            if (update_taken) begin
                bht[update_bht_idx] <= (bht[update_bht_idx] == 2'b11) ? 2'b11 : bht[update_bht_idx] + 2'b01;
                // Update BTB
                btb_valid[update_btb_idx]  <= 1'b1;
                btb_tag[update_btb_idx]    <= update_btb_tag;
                btb_target[update_btb_idx] <= update_target;
            end else begin
                bht[update_bht_idx] <= (bht[update_bht_idx] == 2'b00) ? 2'b00 : bht[update_bht_idx] - 2'b01;
                // Invalidate BTB on not taken
                btb_valid[update_btb_idx]  <= 1'b0;
            end
        end
    end

endmodule
