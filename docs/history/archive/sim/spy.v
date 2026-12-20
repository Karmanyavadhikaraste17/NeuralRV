module spy;
    always @(posedge tb_soc_top_pipeline.dut.clk) begin
        if (tb_soc_top_pipeline.dut.u_cpu.rst_n) begin
            if ($time > 99999000)
                $display("[%0t] dcache: state=%d is_mmio=%b is_mmio_req=%b addr=%h we=%b", $time, 
                    tb_soc_top_pipeline.dut.u_cpu.u_dcache.state,
                    tb_soc_top_pipeline.dut.u_cpu.u_dcache.is_mmio,
                    tb_soc_top_pipeline.dut.u_cpu.u_dcache.is_mmio_req,
                    tb_soc_top_pipeline.dut.u_cpu.u_dcache.cpu_addr,
                    tb_soc_top_pipeline.dut.u_cpu.u_dcache.cpu_we);
        end
    end
endmodule
