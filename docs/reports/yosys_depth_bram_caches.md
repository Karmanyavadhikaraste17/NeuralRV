| module | levels (LUT4 + boxes) | LUT4 | FF | MUL boxes | carry boxes | mem macros | longest path (start -> end) |
|---|---:|---:|---:|---:|---:|---:|---|
| alu | 9 | 573 | 0 | 0 | 4 | 0 | `\b [31]` -> `\zero` |
| control_unit | 4 | 51 | 0 | 0 | 0 | 0 | `\opcode [6]` -> `\illegal` |
| imm_gen | 4 | 70 | 0 | 0 | 0 | 0 | `\instr [6]` -> `\imm [30]` |
| reg_file | 2 | 106 | 0 | 0 | 0 | 1 | `\wa [4]` -> `$0$memwr$\regs$rtl/reg_file.v:61$2647_DATA[31:0]$2656 [31]` |
| csr | 6 | 521 | 176 | 0 | 0 | 0 | `\tmr_irq` -> `$0\mepc[31:0] [31]` |
| mul_div_unit | 5 | 396 | 140 | 1 | 7 | 0 | `\div_r [31]` -> `$procmux$3356.Y [0]` |
| l1_icache | 9 | 466 | 83 | 0 | 3 | 4 | `\cpu_addr [7]` -> `$procmux$3669.Y [8]` |
| l1_dcache | 10 | 591 | 189 | 0 | 2 | 4 | `\cpu_addr [7]` -> `$procmux$3849.Y [15]` |
| cpu_core_pipeline | 20 | 3344 | 1261 | 1 | 20 | 9 | `\memwb_valid` -> `$0\pc[31:0] [31]` |
| axi4_arbiter | 5 | 469 | 7 | 0 | 0 | 0 | `\wr_owner [1]` -> `\S_WVALID` |
| axi4_interconnect | 8 | 704 | 29 | 0 | 1 | 0 | `\wr_sel [3]` -> `$0\err_bvalid[0:0]` |
| axi4_dmem_slave | 3 | 190 | 87 | 0 | 3 | 1 | `\w_state [1]` -> `$procmux$3384.Y [31]` |
| axi4_imem_slave | 3 | 104 | 48 | 0 | 2 | 1 | `\r_state [1]` -> `$procmux$3291.Y [7]` |
| axi4_dma | 4 | 1010 | 541 | 0 | 11 | 1 | `\w_state [1]` -> `$0\reg_control[31:0] [0]` |
| axi4_npu_slave | 12 | 3137 | 909 | 12 | 29 | 1 | `\u_array.mac_step_dup[0] [2]` -> `$flatten\u_array.$procmux$3738.A [31]` |
| npu_systolic_array | 10 | 1176 | 265 | 8 | 13 | 0 | `\mac_step [2]` -> `$procmux$3328.A [1]` |
| uart | 5 | 258 | 130 | 0 | 12 | 2 | `\tx_div_cnt [15]` -> `$procmux$3403.Y [2]` |
| axi4_uart_slave | 5 | 282 | 193 | 0 | 12 | 2 | `\u_uart.tx_div_cnt [15]` -> `$flatten\u_uart.$procmux$3592.Y [15]` |
| sdram_controller | 9 | 383 | 216 | 0 | 7 | 0 | `\refresh_cnt [15]` -> `\refresh_cnt [15]` |
| soc_top_pipeline | 22 | 13276 | 5434 | 14 | 113 | 33 | `\u_cpu1.memwb_valid` -> `\u_cpu1.ex_alu_result [0]` |
