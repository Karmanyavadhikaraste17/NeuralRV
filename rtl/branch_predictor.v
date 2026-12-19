// =============================================================================
// Module Name:   branch_predictor
// Subsystem:     CPU Core Pipeline / Fetch (IF) & Execution (EX) Stages
// Architecture:  Advanced Hybrid Tournament Branch Predictor with BTB
// Purpose:       Provides low-latency dynamic branch direction and target address
//                prediction during the Instruction Fetch (IF) stage to mitigate
//                control hazards. Implements a tournament selector choosing between
//                a Local History Table (LHT) and a Global History Register (GHR)
//                indexed Pattern History Table (PHT) using 2-bit saturating counters,
//                coupled with a 64-entry Branch Target Buffer (BTB).
// Clock/Reset:   - clk:   System clock
//                - rst_n: Asynchronous active-low reset
// Interfaces:    - Prediction port (IF stage): pc, pred_taken, pred_target, pred_valid
//                - Update / Training port (EX stage): update_en, update_pc,
//                  update_target, update_taken, update_is_branch
// Parameters:    - BTB_ENTRIES: Number of Branch Target Buffer entries (default 64)
//                - LHT_PHT_ENTRIES: Depth of LHT, PHT, and CHS tables (default 512)
//                - GHR_BITS: Width of Global History Register (default 8)
//                - CTR_BITS: Width of saturating counters (default 2)
// =============================================================================

`timescale 1ns/1ps

module branch_predictor #(
    parameter BTB_ENTRIES     = 64,   // Branch Target Buffer entries (power of 2)
    parameter LHT_PHT_ENTRIES = 512,  // Local/Pattern History Table entries (power of 2)
    parameter GHR_BITS        = 8,    // Global History Register bit length
    parameter CTR_BITS        = 2     // 2-bit bimodal saturating counter width
) (
    input  wire                    clk,              // Core system clock
    input  wire                    rst_n,            // Asynchronous active-low reset

    // =========================================================================
    // Prediction Interface (Sampled during Instruction Fetch Stage)
    // =========================================================================
    input  wire [31:0]             pc,               // Current instruction fetch PC
    output wire                    pred_taken,       // Predicted branch direction (1=Taken, 0=Not-Taken)
    output wire [31:0]             pred_target,      // Predicted jump/branch target address from BTB
    output wire                    pred_valid,       // Asserted when BTB matches tag and entry is valid

    // =========================================================================
    // Update & Training Interface (Driven during Execution Stage Resolution)
    // =========================================================================
    input  wire                    update_en,        // Enables predictor tables update on branch commit
    input  wire [31:0]             update_pc,        // Original instruction PC of the resolved branch
    input  wire [31:0]             update_target,    // Architecturally calculated target address
    input  wire                    update_taken,     // Architecturally resolved direction (1=Taken, 0=Not-Taken)
    input  wire                    update_is_branch  // Identifies instruction as a conditional branch or jump
);

    // -------------------------------------------------------------------------
    // Indexing Bitfield Arithmetic
    // -------------------------------------------------------------------------
    localparam LHT_IDX_BITS = $clog2(LHT_PHT_ENTRIES);
    localparam BTB_IDX_BITS = $clog2(BTB_ENTRIES);
    localparam BTB_TAG_BITS = 32 - BTB_IDX_BITS - 2; // Word-aligned addresses ignore lower 2 bits

    // Global History Register: captures branch direction outcomes across the program
    reg [GHR_BITS-1:0] ghr;

    // -------------------------------------------------------------------------
    // Table Index Calculation
    // -------------------------------------------------------------------------
    // Local predictor index: extracted directly from the lower bits of the PC
    wire [LHT_IDX_BITS-1:0] lht_idx = pc[LHT_IDX_BITS+1:2];

    // Global predictor index: hashed combination of PC bits and GHR (gshare-style hash)
    // gshare-style hash; the concatenation is wider than the index and is
    // deliberately truncated to the low LHT_IDX_BITS bits.
    wire [LHT_IDX_BITS+GHR_BITS-1:0] pht_hash = {pc[LHT_IDX_BITS-1:0], ghr} ^ {{GHR_BITS{1'b0}}, pc[LHT_IDX_BITS+1:2]};
    wire [LHT_IDX_BITS-1:0] pht_idx = pht_hash[LHT_IDX_BITS-1:0];

    // Tournament choice selector index: mapped from PC
    wire [LHT_IDX_BITS-1:0] chs_idx = pc[LHT_IDX_BITS+1:2];

    // BTB indexing and tag fields for query and update
    wire [BTB_IDX_BITS-1:0] btb_idx        = pc[BTB_IDX_BITS+1:2];
    wire [BTB_TAG_BITS-1:0] btb_tag        = pc[31:BTB_IDX_BITS+2];
    wire [BTB_IDX_BITS-1:0] update_btb_idx = update_pc[BTB_IDX_BITS+1:2];
    wire [BTB_TAG_BITS-1:0] update_btb_tag = update_pc[31:BTB_IDX_BITS+2];

    // -------------------------------------------------------------------------
    // Prediction State Tables
    // -------------------------------------------------------------------------
    // Local History Table: 2-bit counters indexed by local PC history
    reg [CTR_BITS-1:0]     lht [0:LHT_PHT_ENTRIES-1];

    // Pattern History Table: 2-bit counters capturing global correlation patterns
    reg [CTR_BITS-1:0]     pht [0:LHT_PHT_ENTRIES-1];

    // Choice Hybrid Selector: 2-bit counter where MSB selects: 0=Local, 1=Global
    reg [CTR_BITS-1:0]     chs [0:LHT_PHT_ENTRIES-1];

    // Branch Target Buffer (BTB) Storage Arrays
    reg [BTB_TAG_BITS-1:0] btb_tag_arr [0:BTB_ENTRIES-1];
    reg [31:0]             btb_target  [0:BTB_ENTRIES-1];
    reg                    btb_valid   [0:BTB_ENTRIES-1];

    // -------------------------------------------------------------------------
    // Combinational Prediction Formulation
    // -------------------------------------------------------------------------
    wire [CTR_BITS-1:0] lht_ctr = lht[lht_idx];
    wire [CTR_BITS-1:0] pht_ctr = pht[pht_idx];
    wire [CTR_BITS-1:0] chs_ctr = chs[chs_idx];

    // Direction prediction extraction: MSB determines taken (1) vs not-taken (0)
    // 2'b11: Strongly Taken, 2'b10: Weakly Taken, 2'b01: Weakly Not-Taken, 2'b00: Strongly Not-Taken
    wire local_pred  = lht_ctr[CTR_BITS-1];
    wire global_pred = pht_ctr[CTR_BITS-1];

    // Hybrid tournament multiplexer: choose predictor favored by the choice table
    wire hybrid_pred = chs_ctr[CTR_BITS-1] ? global_pred : local_pred;

    // Connect final prediction outputs
    assign pred_taken  = hybrid_pred;
    assign pred_target = btb_target[btb_idx];
    assign pred_valid  = btb_valid[btb_idx] && (btb_tag_arr[btb_idx] == btb_tag);

    // -------------------------------------------------------------------------
    // Sequential State Update & Training Logic
    // -------------------------------------------------------------------------
    integer i;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            // Reset state: initialize counters to weakly not-taken (2'b01)
            for (i = 0; i < LHT_PHT_ENTRIES; i = i + 1) begin
                lht[i] <= 2'b01;
                pht[i] <= 2'b01;
                chs[i] <= 2'b01; // Neutral preference
            end
            for (i = 0; i < BTB_ENTRIES; i = i + 1) begin
                btb_valid[i] <= 1'b0;
            end
            ghr <= {GHR_BITS{1'b0}};
        end else if (update_en && update_is_branch) begin
            // -----------------------------------------------------------------
            // Update Local History Table (2-bit saturating counter arithmetic)
            // -----------------------------------------------------------------
            if (update_taken) begin
                lht[lht_idx] <= (lht[lht_idx] == 2'b11) ? 2'b11 : lht[lht_idx] + 2'b01;
            end else begin
                lht[lht_idx] <= (lht[lht_idx] == 2'b00) ? 2'b00 : lht[lht_idx] - 2'b01;
            end

            // -----------------------------------------------------------------
            // Update Pattern History Table (Global Correlation Counters)
            // -----------------------------------------------------------------
            if (update_taken) begin
                pht[pht_idx] <= (pht[pht_idx] == 2'b11) ? 2'b11 : pht[pht_idx] + 2'b01;
            end else begin
                pht[pht_idx] <= (pht[pht_idx] == 2'b00) ? 2'b00 : pht[pht_idx] - 2'b01;
            end

            // -----------------------------------------------------------------
            // Update Choice Tournament Selector Table
            // -----------------------------------------------------------------
            // Reward the predictor that correctly predicted the outcome
            if ((local_pred != update_taken) && (global_pred == update_taken)) begin
                // Global correct, local incorrect -> reinforce global bias
                chs[chs_idx] <= (chs[chs_idx] == 2'b11) ? 2'b11 : chs[chs_idx] + 2'b01;
            end else if ((local_pred == update_taken) && (global_pred != update_taken)) begin
                // Local correct, global incorrect -> reinforce local bias
                chs[chs_idx] <= (chs[chs_idx] == 2'b00) ? 2'b00 : chs[chs_idx] - 2'b01;
            end
            // If both were correct or both were incorrect, maintain current state

            // -----------------------------------------------------------------
            // Update Global History Register (Shift in actual resolved outcome)
            // -----------------------------------------------------------------
            ghr <= {ghr[GHR_BITS-2:0], update_taken};

            // -----------------------------------------------------------------
            // Update Branch Target Buffer (Cache target address on taken branches)
            // -----------------------------------------------------------------
            if (update_taken) begin
                btb_valid[update_btb_idx]   <= 1'b1;
                btb_tag_arr[update_btb_idx] <= update_btb_tag;
                btb_target[update_btb_idx]  <= update_target;
            end
        end
    end

endmodule
