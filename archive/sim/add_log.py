with open('tb_soc_top_pipeline.v', 'r') as f:
    text = f.read()

log_code = '''
    always @(posedge clk) begin
        if (cycle_count != 0 && cycle_count % 1000 == 0 && rst_n) begin
            \("[%t] CPU0 PC: %h, CPU1 PC: %h", \, dut.u_cpu0.pc, dut.u_cpu1.pc);
        end
    end
'''
text = text.replace('endmodule', log_code + '\nendmodule')
with open('tb_soc_top_pipeline.v', 'w') as f:
    f.write(text)
