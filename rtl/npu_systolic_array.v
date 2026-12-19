// =============================================================================
// Module Name:   npu_systolic_array
// Subsystem:     Neural Processing Unit (NPU) / AI Matrix Multiplication Core
// Architecture:  NxN INT8 weight-stationary MAC array, row-parallel /
//                column-serial (N MACs per cycle), bias + activation stage.
//
// HONEST DESCRIPTION (Dec 2026): despite the historical module name this is not
// a classic 2-D systolic wavefront. N rows of stationary INT8 weights each own
// one INT32 accumulator; one activation element (column c) is broadcast to all
// rows per cycle, so a GEMV tile y = W*x (+b) takes N MAC cycles + 1 cycle for
// bias/activation, i.e. N MACs/cycle (4 MAC/cycle for N=4, not 16).
//
// Function: y[r] = act( sum_{c=0..N-1} W[r][c] * x[c]  (+ bias[r]) )
//   activation_type: 00 = none, 01 = ReLU, 10 = "leaky" (x<0 ? x>>>3 : x),
//                    11 = x>>>2 (placeholder, NOT a sigmoid).
//   enable_sparsity: reserved, currently unused (no zero-skipping logic exists).
//
// Weight loading: each load_weights pulse shifts the rows down by one
// (weights[r] <= weights[r-1]) and writes weight_in into row 0. To end with
// RAM row r in weights[r], load rows in the order N-1, N-2, ..., 0
// (axi4_npu_slave does this).
//
// Timing: enable must be held high. With enable first seen high in cycle E,
// accum_out is final and out_valid is high from cycle E+N+1 for as long as
// enable stays high. Dropping enable re-arms the array.
//
// FIX (Dec 2026): the fan-out duplicate of the step counter (mac_step_dup) was
// a registered copy of mac_step, i.e. one cycle late. The MAC therefore used
// column 0 twice and never used column N-1 (y = 2*W0*x0 + W1*x1 + W2*x2).
// Uniform test data (all weights equal) hid the bug. The duplicates are now
// loaded with the same next-state value as mac_step.
//
// Parameters:    - ARRAY_SIZE (N):    default 4
//                - DATA_WIDTH:        INT width of weights/activations (8)
//                - ACCUM_WIDTH:       accumulator width (32)
//                - PIPELINE_INTERVAL: rows per duplicated step-counter copy
//                                     (0 = single copy) for fan-out control
// =============================================================================

`timescale 1ns/1ps

module npu_systolic_array #(
    parameter ARRAY_SIZE        = 4,
    parameter DATA_WIDTH        = 8,
    parameter ACCUM_WIDTH       = 32,
    parameter PIPELINE_INTERVAL = 0
) (
    input  wire                                clk,
    input  wire                                rst_n,
    input  wire                                enable,
    input  wire                                load_weights,
    input  wire [(ARRAY_SIZE*DATA_WIDTH)-1:0]  weight_in,
    input  wire [(ARRAY_SIZE*DATA_WIDTH)-1:0]  activation_in,
    input  wire [(ARRAY_SIZE*ACCUM_WIDTH)-1:0] bias_in,
    input  wire                                enable_bias,
    input  wire [1:0]                          activation_type,
    input  wire                                enable_sparsity, // reserved
    output wire [(ARRAY_SIZE*ACCUM_WIDTH)-1:0] accum_out,
    output wire                                out_valid
);

    localparam STEP_W     = $clog2(ARRAY_SIZE + 2);
    localparam COL_W      = (ARRAY_SIZE > 1) ? $clog2(ARRAY_SIZE) : 1;
    localparam GROUP_ROWS = (PIPELINE_INTERVAL > 0) ? PIPELINE_INTERVAL : ARRAY_SIZE;
    localparam NUM_GROUPS = (ARRAY_SIZE + GROUP_ROWS - 1) / GROUP_ROWS;

    reg signed [DATA_WIDTH-1:0]  weights [0:ARRAY_SIZE-1][0:ARRAY_SIZE-1];
    reg signed [ACCUM_WIDTH-1:0] accum   [0:ARRAY_SIZE-1];

    reg [STEP_W-1:0] mac_step;                    // master step counter
    reg [STEP_W-1:0] mac_step_dup [0:NUM_GROUPS-1]; // fan-out copies (same value)
    reg              compute_active;

    integer r, c, g;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            mac_step       <= {STEP_W{1'b0}};
            compute_active <= 1'b0;
            for (g = 0; g < NUM_GROUPS; g = g + 1)
                mac_step_dup[g] <= {STEP_W{1'b0}};
            for (r = 0; r < ARRAY_SIZE; r = r + 1) begin
                accum[r] <= {ACCUM_WIDTH{1'b0}};
                for (c = 0; c < ARRAY_SIZE; c = c + 1)
                    weights[r][c] <= {DATA_WIDTH{1'b0}};
            end
        end else begin
            if (load_weights) begin
                // Shift stationary weight rows down by one, new row enters row 0
                for (r = ARRAY_SIZE-1; r > 0; r = r - 1)
                    for (c = 0; c < ARRAY_SIZE; c = c + 1)
                        weights[r][c] <= weights[r-1][c];
                for (c = 0; c < ARRAY_SIZE; c = c + 1)
                    weights[0][c] <= weight_in[(c*DATA_WIDTH) +: DATA_WIDTH];
            end else if (!enable) begin
                mac_step       <= {STEP_W{1'b0}};
                compute_active <= 1'b0;
                for (g = 0; g < NUM_GROUPS; g = g + 1)
                    mac_step_dup[g] <= {STEP_W{1'b0}};
            end else if (!compute_active) begin
                // Column 0: initialise accumulators
                for (r = 0; r < ARRAY_SIZE; r = r + 1)
                    accum[r] <= weights[r][0] * $signed(activation_in[0 +: DATA_WIDTH]);
                mac_step       <= 1;
                compute_active <= 1'b1;
                for (g = 0; g < NUM_GROUPS; g = g + 1)
                    mac_step_dup[g] <= 1;
            end else if (mac_step < ARRAY_SIZE) begin
                // Columns 1..N-1: one MAC per row per cycle
                for (r = 0; r < ARRAY_SIZE; r = r + 1)
                    accum[r] <= accum[r] +
                        (weights[r][mac_step_dup[r / GROUP_ROWS][COL_W-1:0]] *
                         $signed(activation_in[(mac_step_dup[r / GROUP_ROWS][COL_W-1:0]*DATA_WIDTH) +: DATA_WIDTH]));
                mac_step <= mac_step + 1'b1;
                for (g = 0; g < NUM_GROUPS; g = g + 1)
                    mac_step_dup[g] <= mac_step + 1'b1;
            end else if (mac_step == ARRAY_SIZE) begin
                // Retire: bias + activation
                for (r = 0; r < ARRAY_SIZE; r = r + 1) begin : bias_act_blk
                    reg signed [ACCUM_WIDTH-1:0] t;
                    t = accum[r];
                    if (enable_bias)
                        t = t + $signed(bias_in[(r*ACCUM_WIDTH) +: ACCUM_WIDTH]);
                    case (activation_type)
                        2'b01:   if (t < 0) t = {ACCUM_WIDTH{1'b0}};
                        2'b10:   if (t < 0) t = t >>> 3;
                        2'b11:   t = t >>> 2;
                        default: ;
                    endcase
                    accum[r] <= t;
                end
                mac_step <= mac_step + 1'b1;
                for (g = 0; g < NUM_GROUPS; g = g + 1)
                    mac_step_dup[g] <= mac_step + 1'b1;
            end
        end
    end

    genvar i;
    generate
        for (i = 0; i < ARRAY_SIZE; i = i + 1) begin : gen_out
            assign accum_out[(i*ACCUM_WIDTH) +: ACCUM_WIDTH] = accum[i];
        end
    endgenerate

    // out_valid: enable delayed by ARRAY_SIZE+1 cycles
    reg [ARRAY_SIZE:0] valid_pipe;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) valid_pipe <= {(ARRAY_SIZE+1){1'b0}};
        else        valid_pipe <= {valid_pipe[ARRAY_SIZE-1:0], enable};
    end
    assign out_valid = valid_pipe[ARRAY_SIZE];

    // enable_sparsity and bias of unused bits are intentionally unused
    wire _unused_ok = &{1'b0, enable_sparsity, 1'b0};

endmodule
