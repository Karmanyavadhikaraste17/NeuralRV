// Self-checking testbench for nrv_requant (pipelined, random bubbles)
`timescale 1ns / 1ps
module tb_requant;
    localparam integer MAXV = 100000;
    reg clk = 1'b0, rst_n = 1'b0;
    always #5 clk = ~clk;

    reg [135:0] vec [0:MAXV-1];
    reg         in_valid = 0;
    reg [31:0]  acc = 0, bias = 0, m0 = 0;
    reg [5:0]   shift = 0;
    reg [7:0]   yzp = 0, mn = 0, mx = 0;
    reg [19:0]  tag = 0;
    wire        out_valid;
    wire [7:0]  out_q;
    wire [19:0] out_tag;

    nrv_requant #(.TAGW(20)) dut (.clk(clk), .rst_n(rst_n), .in_valid(in_valid), .in_acc(acc),
        .in_bias(bias), .in_m0(m0), .in_shift(shift), .in_yzp(yzp), .in_min(mn), .in_max(mx),
        .in_tag(tag), .out_valid(out_valid), .out_q(out_q), .out_tag(out_tag));

    integer nvec, i, ok, bad, seed, nout;
    reg [7:0] exp;
    initial begin
        $readmemh("requant_vec.hex", vec);
        nvec = 0;
        while (nvec < MAXV && vec[nvec] !== {136{1'b1}}) nvec = nvec + 1;
        ok = 0; bad = 0; seed = 7; nout = 0;
        repeat (3) @(negedge clk);
        rst_n = 1;
        i = 0;
        while (i < nvec) begin
            @(negedge clk);
            if (($random(seed) & 3) == 0) in_valid = 0;   // ~25% bubbles
            else begin
                in_valid = 1;
                {acc, bias, m0} = vec[i][135:40];
                shift = vec[i][37:32]; yzp = vec[i][31:24]; mn = vec[i][23:16]; mx = vec[i][15:8];
                tag = i[19:0];
                i = i + 1;
            end
        end
        @(negedge clk); in_valid = 0;
        repeat (6) @(negedge clk);
        if (nout != nvec) begin bad = bad + 1; $display("FAIL requant: %0d outputs for %0d inputs", nout, nvec); end
        $display("RESULT tb_requant: vectors=%0d ok=%0d fails=%0d %s", nvec, ok, bad, (bad == 0 && ok == nvec) ? "PASS" : "FAIL");
        $finish;
    end

    always @(posedge clk) begin
        if (out_valid) begin
            exp = vec[out_tag][7:0];
            if (out_tag != nout[19:0]) begin
                bad = bad + 1; $display("FAIL requant order tag=%0d expected %0d", out_tag, nout);
            end else if (out_q !== exp) begin
                bad = bad + 1;
                if (bad < 10) $display("FAIL requant #%0d acc=%h bias=%h m0=%h sh=%0d got=%0d exp=%0d", out_tag,
                    vec[out_tag][135:104], vec[out_tag][103:72], vec[out_tag][71:40], $signed(vec[out_tag][37:32]),
                    $signed(out_q), $signed(exp));
            end else ok = ok + 1;
            nout = nout + 1;
        end
    end
endmodule
