# Waves for tb_soc_top_pipeline (updated Dec 2026: hierarchy is dut.u_cpu0 / dut.u_dma)
add wave -position insertpoint sim:/tb_soc_top_pipeline/dut/u_cpu0/pc
add wave -position insertpoint sim:/tb_soc_top_pipeline/dut/u_cpu0/npu_start_pulse
add wave -position insertpoint sim:/tb_soc_top_pipeline/dut/u_dma/ctrl_start_override
add wave -position insertpoint sim:/tb_soc_top_pipeline/dut/u_dma/m_state
add wave -position insertpoint sim:/tb_soc_top_pipeline/dut/u_npu/e_state
add wave -position insertpoint sim:/tb_soc_top_pipeline/gpio_out
run 10ms
quit
