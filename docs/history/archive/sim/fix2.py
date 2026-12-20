
with open("tb_soc_top_pipeline.v", "r") as f:
    text = f.read()

log_code = """
    reg [31:0] last_pc;
    always @(posedge clk) begin
        if (dut.u_cpu0.pc != last_pc) begin
            $display("[%0t] CPU0 PC: %h", $time, dut.u_cpu0.pc);
            last_pc <= dut.u_cpu0.pc;
            if ($time > 500000) $stop;
        end
    end
"""
text = text.replace("endmodule", log_code + "\nendmodule")
with open("tb_soc_top_pipeline.v", "w") as f:
    f.write(text)

