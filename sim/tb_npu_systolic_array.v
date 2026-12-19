`timescale 1ns/1ps
// Unit test for npu_systolic_array (added Dec 2026). 500 random tiles against
// a golden model, including bias and all activation types, for
// PIPELINE_INTERVAL = 0 and 2 (fan-out duplication path).
// The original RTL fails the very first directed vector (column 0 counted
// twice, column 3 dropped).
module tb_npu_systolic_array;
    reg clk = 0, rst_n = 0;
    always #5 clk = ~clk;
    integer errors = 0;

    reg         en, ld, bias_en;
    reg  [1:0]  act;
    reg  [31:0] w_in, a_in;
    reg  [127:0] b_in;
    wire [127:0] o0, o2;
    wire v0, v2;

    npu_systolic_array #(.PIPELINE_INTERVAL(0)) dut0 (.clk(clk), .rst_n(rst_n), .enable(en), .load_weights(ld),
        .weight_in(w_in), .activation_in(a_in), .bias_in(b_in), .enable_bias(bias_en), .activation_type(act),
        .enable_sparsity(1'b0), .accum_out(o0), .out_valid(v0));
    npu_systolic_array #(.PIPELINE_INTERVAL(2)) dut2 (.clk(clk), .rst_n(rst_n), .enable(en), .load_weights(ld),
        .weight_in(w_in), .activation_in(a_in), .bias_in(b_in), .enable_bias(bias_en), .activation_type(act),
        .enable_sparsity(1'b0), .accum_out(o2), .out_valid(v2));

    reg signed [7:0]  W [0:3][0:3];
    reg signed [7:0]  X [0:3];
    reg signed [31:0] B [0:3];
    integer k, r, c, lat;
    reg signed [31:0] acc;

    initial begin
        en = 0; ld = 0; bias_en = 0; act = 0; w_in = 0; a_in = 0; b_in = 0;
        repeat (3) @(negedge clk); rst_n = 1;
        for (k = 0; k < 500; k = k + 1) begin
            for (r = 0; r < 4; r = r + 1) begin
                for (c = 0; c < 4; c = c + 1) W[r][c] = (k == 0) ? (c + 1) : $random;
                X[r] = (k == 0) ? ((r == 0) ? 1 : (r == 3) ? 10 : 0) : $random;
                B[r] = $random;
            end
            bias_en = (k == 0) ? 0 : $random; act = (k == 0) ? 0 : $random;
            for (r = 0; r < 4; r = r + 1) b_in[r*32 +: 32] = B[r];
            // load rows 3..0
            @(negedge clk); ld = 1;
            for (r = 3; r >= 0; r = r - 1) begin
                w_in = {W[r][3], W[r][2], W[r][1], W[r][0]};
                @(negedge clk);
            end
            ld = 0;
            a_in = {X[3], X[2], X[1], X[0]};
            en = 1; lat = 0;
            @(negedge clk);
            while (!v0) begin @(negedge clk); lat = lat + 1; end
            if (v2 !== 1'b1) begin errors = errors + 1; $display("valid mismatch between PI=0 and PI=2"); end
            for (r = 0; r < 4; r = r + 1) begin
                acc = 0;
                for (c = 0; c < 4; c = c + 1) acc = acc + W[r][c] * X[c];
                if (bias_en) acc = acc + B[r];
                case (act) 2'b01: if (acc < 0) acc = 0; 2'b10: if (acc < 0) acc = acc >>> 3; 2'b11: acc = acc >>> 2; default: ; endcase
                if ($signed(o0[r*32 +: 32]) !== acc || $signed(o2[r*32 +: 32]) !== acc) begin
                    errors = errors + 1;
                    if (errors < 10) $display("k=%0d row %0d: got %0d / %0d expected %0d", k, r, $signed(o0[r*32 +: 32]), $signed(o2[r*32 +: 32]), acc);
                end
            end
            en = 0;
            repeat (6) @(negedge clk);
        end
        $display("latency enable->out_valid = %0d cycles after first enable cycle", lat + 1);
        if (errors == 0) $display("TEST PASSED"); else $display("TEST FAILED: %0d errors", errors);
        $finish;
    end
endmodule
