// Self-checking testbench for nrv_confidence
`timescale 1ns / 1ps
module tb_conf;
    localparam integer MAXV = 200000;
    reg clk = 1'b0, rst_n = 1'b0;
    always #5 clk = ~clk;

    reg [199:0] vec [0:MAXV-1];
    reg         cfg_we = 0, in_valid = 0, in_last = 0, esc_en = 0;
    reg [1:0]   cfg_addr = 0;
    reg [31:0]  cfg_wdata = 0, in_data = 0;
    wire [31:0] thr, bud, minl, cost, margin, t1v, t2v;
    wire        dec_valid, exit_flag, escalate;
    wire [15:0] t1i;

    nrv_confidence dut (.clk(clk), .rst_n(rst_n), .cfg_we(cfg_we), .cfg_addr(cfg_addr),
        .cfg_wdata(cfg_wdata), .threshold(thr), .budget(bud), .min_level(minl), .esc_cost(cost),
        .in_valid(in_valid), .in_data(in_data), .in_last(in_last), .esc_en(esc_en),
        .dec_valid(dec_valid), .exit_flag(exit_flag), .escalate(escalate), .margin(margin),
        .top1_idx(t1i), .top1_val(t1v), .top2_val(t2v));

    integer nvec, i, ok, bad, ndec, seed;
    reg [199:0] v, pend;
    reg checking;
    initial begin
        $readmemh("conf_vec.hex", vec);
        nvec = 0;
        while (nvec < MAXV && vec[nvec][199:196] !== 4'hF) nvec = nvec + 1;
        ok = 0; bad = 0; ndec = 0; checking = 0; seed = 3;
        repeat (3) @(negedge clk);
        rst_n = 1;
        i = 0;
        while (i < nvec || checking) begin
            @(negedge clk);
            // check the decision of the vector closed in the previous cycle
            if (checking) begin
                ndec = ndec + 1;
                if (!dec_valid || margin !== pend[151:120] || t1i !== pend[119:104] || t1v !== pend[103:72] ||
                    t2v !== pend[71:40] || {escalate, exit_flag} !== pend[33:32] || bud !== pend[31:0]) begin
                    bad = bad + 1;
                    if (bad < 10) $display("FAIL conf dec#%0d got m=%h i=%0d t1=%h t2=%h ex=%b esc=%b bud=%h | exp m=%h i=%0d t1=%h t2=%h fl=%b bud=%h",
                        ndec, margin, t1i, t1v, t2v, exit_flag, escalate, bud,
                        pend[151:120], pend[119:104], pend[103:72], pend[71:40], pend[33:32], pend[31:0]);
                end else ok = ok + 1;
                checking = 0;
            end else if (dec_valid) begin
                bad = bad + 1; $display("FAIL conf spurious dec_valid");
            end
            cfg_we = 0; in_valid = 0; in_last = 0;
            if (i < nvec) begin
                if (($random(seed) & 7) == 0) begin
                    // bubble
                end else begin
                    v = vec[i];
                    if (v[199:196] == 4'd1) begin
                        cfg_we = 1; cfg_addr = v[193:192]; cfg_wdata = v[183:152];
                    end else begin
                        in_valid = 1; in_data = v[183:152]; in_last = v[184]; esc_en = v[185];
                        if (v[184]) begin checking = 1; pend = v; end
                    end
                    i = i + 1;
                end
            end
        end
        $display("RESULT tb_conf: decisions=%0d ok=%0d fails=%0d %s", ndec, ok, bad, (bad == 0 && ok > 0) ? "PASS" : "FAIL");
        $finish;
    end
endmodule
