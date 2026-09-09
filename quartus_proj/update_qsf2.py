import re

qsf_path = 'c:/recent project/recent project/Pipeline/riscv_soc/quartus_proj/riscv_fpga.qsf'
with open(qsf_path, 'r') as f:
    content = f.read()

# Remove all existing VERILOG_FILE assignments
content = re.sub(r'set_global_assignment -name VERILOG_FILE .*\n', '', content)

# Generate correct VERILOG_FILE assignments
files = [
    '../rtl/fpga_top_pipeline.v',
    '../rtl/soc_top_pipeline.v',
    '../rtl/cpu_core_pipeline.v',
    '../rtl/branch_predictor.v',
    '../rtl/control_unit.v',
    '../rtl/reg_file.v',
    '../rtl/imm_gen.v',
    '../rtl/alu.v',
    '../rtl/mul_div_unit.v',
    '../rtl/csr.v',
    '../rtl/l1_icache.v',
    '../rtl/l1_dcache.v',
    '../rtl/axi4_interconnect.v',
    '../rtl/axi4lite_master_bridge.v',
    '../rtl/axi4_data_master.v',
    '../rtl/axi4_imem_slave.v',
    '../rtl/imem.v',
    '../rtl/axi4_dmem_slave.v',
    '../rtl/data_mem.v',
    '../rtl/axi4_gpio_slave.v',
    '../rtl/gpio.v',
    '../rtl/axi4_uart_slave.v',
    '../rtl/uart.v',
    '../rtl/axi4_timer_slave.v',
    '../rtl/timer.v',
    '../rtl/axi4_npu_slave.v',
    '../rtl/npu_systolic_array.v',
    '../rtl/seg7_driver.v',
    '../rtl/axi4_seg7_slave.v',
    '../rtl/rst_sync.v'
]

verilog_assignments = '\n'.join([f'set_global_assignment -name VERILOG_FILE {f}' for f in files]) + '\n\n'

# Insert assignments right before PARTITION_NETLIST_TYPE
content = content.replace('set_global_assignment -name PARTITION_NETLIST_TYPE', verilog_assignments + 'set_global_assignment -name PARTITION_NETLIST_TYPE')

with open(qsf_path, 'w') as f:
    f.write(content)
print('Updated QSF with correct Verilog files.')
