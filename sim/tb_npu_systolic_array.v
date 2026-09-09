`timescale 1ns/1ps

// Focused regression for the NPU datapath.  The full SoC testbench proves
// AXI access; this test proves the weight-stationary MAC result itself.
module tb_npu_systolic_array;
    reg clk = 1'b0;
    reg rst_n = 1'b0;
    reg enable = 1'b0;
    reg load_weights = 1'b0;
    reg [31:0] weight_in = 32'd0;
    reg [31:0] activation_in = 32'd0;
    wire [127:0] accum_out;
    wire out_valid;

    npu_systolic_array dut (
        .clk(clk), .rst_n(rst_n), .enable(enable), .load_weights(load_weights),
        .weight_in(weight_in), .activation_in(activation_in),
        .accum_out(accum_out), .out_valid(out_valid)
    );

    always #5 clk = ~clk;

    task load_row(input [31:0] row);
        begin
            @(negedge clk);
            weight_in = row;
            load_weights = 1'b1;
            @(negedge clk);
            load_weights = 1'b0;
        end
    endtask

    initial begin
        repeat (2) @(negedge clk);
        rst_n = 1'b1;

        // Load W from bottom row to top row.  The packed byte order is
        // {column 3, column 2, column 1, column 0}.
        load_row({8'sd0,  8'sd3,  8'sd-1, 8'sd2});  // row 3: [ 2,-1, 3, 0]
        load_row({8'sd2,  8'sd-1, 8'sd3,  8'sd0});  // row 2: [ 0, 3,-1, 2]
        load_row({8'sd1,  8'sd1,  8'sd1,  8'sd1});  // row 1: [ 1, 1, 1, 1]
        load_row({8'sd3,  8'sd0,  8'sd2,  8'sd-1}); // row 0: [-1, 2, 0, 3]

        activation_in = {8'sd2, 8'sd7, 8'sd3, 8'sd5}; // a = [5,3,7,2]
        @(negedge clk);
        enable = 1'b1;
        wait (out_valid === 1'b1);
        #1;
        if (accum_out[31:0]   !== 32'd7  ||
            accum_out[63:32]  !== 32'd17 ||
            accum_out[95:64]  !== 32'd6  ||
            accum_out[127:96] !== 32'd28) begin
            $display("NPU UNIT FAIL: R0=%0d R1=%0d R2=%0d R3=%0d",
                     accum_out[31:0], accum_out[63:32], accum_out[95:64], accum_out[127:96]);
            $fatal;
        end
        $display("NPU UNIT PASS: R0=7 R1=17 R2=6 R3=28");
        $finish;
    end
endmodule
