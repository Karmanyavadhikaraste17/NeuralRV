// Self-checking testbench for nrv_vmm_cfu (random cmd gaps + rsp back-pressure)
`timescale 1ns / 1ps
module tb_cfu;
    localparam integer MAXC = 200000;
    reg clk = 1'b0, reset = 1'b1;
    always #5 clk = ~clk;

    reg         cmd_valid = 0, rsp_ready = 0;
    reg  [9:0]  fid = 0;
    reg  [31:0] in0 = 0, in1 = 0;
    wire        cmd_ready, rsp_valid;
    wire [31:0] out0;

    nrv_vmm_cfu dut (.clk(clk), .reset(reset), .cmd_valid(cmd_valid), .cmd_ready(cmd_ready),
        .cmd_payload_function_id(fid), .cmd_payload_inputs_0(in0), .cmd_payload_inputs_1(in1),
        .rsp_valid(rsp_valid), .rsp_ready(rsp_ready), .rsp_payload_outputs_0(out0));

    reg [139:0] v [0:MAXC-1];
    integer i, ok, bad, seed, k;
    reg [31:0] exp, mask;
    initial begin
        $readmemh("cfu_vec.hex", v);
        ok = 0; bad = 0; seed = 5; i = 0;
        repeat (3) @(negedge clk);
        reset = 0;
        while (v[i][139:128] != 12'hfff) begin
            k = $random(seed) & 3; repeat (k) @(negedge clk);
            fid = v[i][137:128]; in0 = v[i][127:96]; in1 = v[i][95:64];
            exp = v[i][63:32]; mask = v[i][31:0];
            cmd_valid = 1;
            @(posedge clk); while (!cmd_ready) @(posedge clk);
            @(negedge clk); cmd_valid = 0; fid = 10'h3FF; in0 = 32'hDEADBEEF; in1 = 32'hDEADBEEF;
            k = $random(seed) & 3; repeat (k) @(negedge clk);
            rsp_ready = 1;
            @(posedge clk); while (!rsp_valid) @(posedge clk);
            if ((out0 & mask) !== (exp & mask)) begin
                bad = bad + 1;
                if (bad < 20) $display("FAIL cfu cmd#%0d fid=%h in0=%h in1=%h got=%h exp=%h", i, v[i][137:128], v[i][127:96], v[i][95:64], out0, exp);
            end else ok = ok + 1;
            @(negedge clk); rsp_ready = 0;
            i = i + 1;
        end
        $display("RESULT tb_cfu: commands=%0d ok=%0d fails=%0d %s", i, ok, bad, (bad == 0 && ok > 0) ? "PASS" : "FAIL");
        $finish;
    end
endmodule
