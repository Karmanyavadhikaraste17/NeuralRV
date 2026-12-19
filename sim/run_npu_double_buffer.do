# ModelSim/Questa script for the NPU slave testbench (updated Dec 2026)
# Run from sim/:  vsim -do run_npu_double_buffer.do
# (The open-source equivalent is scripts/run_regression.sh.)
vlib work
vlog -work work ../rtl/npu_systolic_array.v
vlog -work work ../rtl/npu_local_ram.v
vlog -work work ../rtl/axi4_npu_slave.v
vlog -work work +incdir+. tb_axi4_npu_double_buffer.v
vsim -voptargs=+acc work.tb_axi4_npu_double_buffer

add wave -divider "Clock & Reset"
add wave /tb_axi4_npu_double_buffer/clk
add wave /tb_axi4_npu_double_buffer/rst_n
add wave -divider "Command queue"
add wave -unsigned /tb_axi4_npu_double_buffer/dut/cmd_count
add wave -unsigned /tb_axi4_npu_double_buffer/dut/cmd_wr_ptr
add wave -unsigned /tb_axi4_npu_double_buffer/dut/cmd_rd_ptr
add wave /tb_axi4_npu_double_buffer/dut/overflow
add wave -divider "Engine"
add wave -unsigned /tb_axi4_npu_double_buffer/dut/e_state
add wave -hex /tb_axi4_npu_double_buffer/dut/cur_cmd
add wave -unsigned /tb_axi4_npu_double_buffer/dut/item
add wave /tb_axi4_npu_double_buffer/dut/arr_load
add wave /tb_axi4_npu_double_buffer/dut/arr_enable
add wave /tb_axi4_npu_double_buffer/dut/arr_valid
add wave -decimal /tb_axi4_npu_double_buffer/dut/arr_out
add wave /tb_axi4_npu_double_buffer/irq
add wave -divider "AXI"
add wave -hex /tb_axi4_npu_double_buffer/S_AWADDR
add wave /tb_axi4_npu_double_buffer/S_AWVALID
add wave /tb_axi4_npu_double_buffer/S_AWREADY
add wave -hex /tb_axi4_npu_double_buffer/S_WDATA
add wave /tb_axi4_npu_double_buffer/S_WVALID
add wave /tb_axi4_npu_double_buffer/S_WREADY
add wave -hex /tb_axi4_npu_double_buffer/S_ARADDR
add wave -hex /tb_axi4_npu_double_buffer/S_RDATA
add wave /tb_axi4_npu_double_buffer/S_RVALID
run -all
quit -f
