// -----------------------------------------------------------------------
// npu_systolic_array.v — AI Matrix Multiplication Core
//
// A high-performance systolic array for accelerating Matrix Multiplication.
// This is the computational heart of the AI NPU.
// Targets high-end FPGAs (uses DSP48E2/DSP58 slices optimally).
// -----------------------------------------------------------------------
module npu_systolic_array #(
    parameter ARRAY_SIZE = 4, // 4x4 array of MAC units
    parameter DATA_WIDTH = 8, // INT8 quantization for AI inference
    parameter ACCUM_WIDTH = 32
) (
    input  wire clk,
    input  wire rst_n,
    input  wire enable,
    
    // Weight inputs (loading weights into the stationary registers)
    input  wire load_weights,
    input  wire [(ARRAY_SIZE*DATA_WIDTH)-1:0] weight_in,
    
    // Activation inputs (streaming from memory)
    input  wire [(ARRAY_SIZE*DATA_WIDTH)-1:0] activation_in,
    
    // Phase 1 Additions
    input  wire [(ARRAY_SIZE*ACCUM_WIDTH)-1:0] bias_in,
    input  wire enable_bias,
    input  wire enable_relu,
    
    // Output accumulations
    output wire [(ARRAY_SIZE*ACCUM_WIDTH)-1:0] accum_out,
    output wire out_valid
);

    // 2D Array of MAC (Multiply-Accumulate) Processing Elements (PE)
    // In a real ASIC/UltraScale+, these infer highly efficient DSP blocks.
    
    reg signed [DATA_WIDTH-1:0] weights [0:ARRAY_SIZE-1][0:ARRAY_SIZE-1];
    // A row of stationary weights owns one output accumulator.  A complete
    // activation vector is supplied by the AXI slave and is consumed over
    // ARRAY_SIZE cycles, one activation element per cycle.
    reg signed [ACCUM_WIDTH-1:0] accum [0:ARRAY_SIZE-1];
    reg [$clog2(ARRAY_SIZE+1)-1:0] mac_step;
    reg compute_active;
    
    integer r, c;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            mac_step       <= 0;
            compute_active <= 1'b0;
            for (r = 0; r < ARRAY_SIZE; r = r + 1) begin
                accum[r] <= 0;
                for (c = 0; c < ARRAY_SIZE; c = c + 1)
                    weights[r][c] <= 0;
            end
        end else if (load_weights) begin
            // Shift weights down the array (Weight Stationary flow)
            for (r = ARRAY_SIZE-1; r > 0; r = r - 1) begin
                for (c = 0; c < ARRAY_SIZE; c = c + 1) begin
                    weights[r][c] <= weights[r-1][c];
                end
            end
            for (c = 0; c < ARRAY_SIZE; c = c + 1) begin
                weights[0][c] <= weight_in[(c*DATA_WIDTH) +: DATA_WIDTH];
            end
        end else if (!enable) begin
            // A new enable request starts a fresh 4-cycle matrix-vector MAC.
            mac_step       <= 0;
            compute_active <= 1'b0;
        end else if (!compute_active) begin
            // First activation element; clear stale results from a prior run.
            for (r = 0; r < ARRAY_SIZE; r = r + 1)
                accum[r] <= weights[r][0] * $signed(activation_in[0 +: DATA_WIDTH]);
            mac_step       <= 1;
            compute_active <= 1'b1;
        end else if (mac_step < ARRAY_SIZE) begin
            // Each row performs one weight-stationary MAC per cycle.
            for (r = 0; r < ARRAY_SIZE; r = r + 1)
                accum[r] <= accum[r] +
                            (weights[r][mac_step] *
                             $signed(activation_in[(mac_step*DATA_WIDTH) +: DATA_WIDTH]));
            mac_step <= mac_step + 1'b1;
        end else if (mac_step == ARRAY_SIZE) begin
            // Phase 1: Apply Bias and ReLU in the final cycle
            for (r = 0; r < ARRAY_SIZE; r = r + 1) begin : bias_relu_blk
                reg signed [ACCUM_WIDTH-1:0] temp_accum;
                temp_accum = accum[r];
                if (enable_bias) begin
                    temp_accum = temp_accum + $signed(bias_in[(r*ACCUM_WIDTH) +: ACCUM_WIDTH]);
                end
                if (enable_relu && temp_accum < 0) begin
                    temp_accum = 0;
                end
                accum[r] <= temp_accum;
            end
            mac_step <= mac_step + 1'b1;
        end
    end

    // Map the four dot-product rows to the four result registers.
    genvar i;
    generate
        for (i = 0; i < ARRAY_SIZE; i = i + 1) begin : gen_out
            assign accum_out[(i*ACCUM_WIDTH) +: ACCUM_WIDTH] = accum[i];
        end
    endgenerate

    // Delay valid signal to match array latency + 1 cycle for Bias/ReLU
    reg [ARRAY_SIZE:0] valid_pipe;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) valid_pipe <= 0;
        else valid_pipe <= {valid_pipe[ARRAY_SIZE-1:0], enable};
    end
    assign out_valid = valid_pipe[ARRAY_SIZE];

endmodule
