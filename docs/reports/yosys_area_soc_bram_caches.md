| module (one instance, children counted separately) | generic cells | of which flip-flops | RAM macros ($mem) |
|---|---:|---:|---:|
| $paramod$03dfeeb62448be12074e8e2dd326cf8285177924\axi4_dmem_slave | 448 | 86 | 0 |
| $paramod$155aeb1c56e43d5b3c5e496e7eef268469834f30\cpu_core_pipeline | 2873 | 669 | 0 |
| $paramod$17448db5e31941c2a3cb6caf790b96786e385acf\l1_icache | 790 | 85 | 4 |
| $paramod$33ec7709328fcc3ab04df45ffa60ef316334bf6d\axi4_imem_slave | 246 | 48 | 0 |
| $paramod$46cebf362342bd1f86752091674eafd735e963e5\data_mem | 5 | 0 | 1 |
| $paramod$4a63c3674f5d7e02dd2349596a4543cf404cd270\uart | 916 | 128 | 2 |
| $paramod$4b053be7c9fbd428f01a22a2d68e48f60da833c6\axi4_npu_slave | 3516 | 646 | 0 |
| $paramod$669fdaf15f6826e766d1e59e7287eb0c4b5e89dc\cpu_core_pipeline | 2878 | 669 | 0 |
| $paramod$85eff5391d70f6ba3439464012037d1773180f3c\axi4_gpio_slave | 102 | 84 | 0 |
| $paramod$ac554c10df1a6b380a84f346523b6b3dc0816fce\imem | 1 | 0 | 1 |
| $paramod$d250e8a96078db42a9a43e9ef836ac168f9ff8d3\axi4_uart_slave | 122 | 97 | 0 |
| $paramod$dcb712eef0ab637fbe3752cd126f9b1021154da2\npu_systolic_array | 9225 | 265 | 0 |
| $paramod$e400f5ffaace7646dc31372c8e472106643989a3\l1_dcache | 1225 | 194 | 4 |
| $paramod\axi4_arbiter\ID_WIDTH=s32'00000000000000000000000000000100 | 510 | 7 | 0 |
| $paramod\axi4_dma\ID_WIDTH=s32'00000000000000000000000000000100 | 3212 | 542 | 1 |
| $paramod\axi4_interconnect\ID_WIDTH=s32'00000000000000000000000000000100 | 2039 | 51 | 0 |
| $paramod\axi4_sdram_bridge\ID_WIDTH=s32'00000000000000000000000000000100 | 158 | 42 | 0 |
| $paramod\axi4_seg7_slave\ID_WIDTH=s32'00000000000000000000000000000100 | 104 | 85 | 0 |
| $paramod\axi4_timer_slave\ID_WIDTH=s32'00000000000000000000000000000100 | 155 | 103 | 0 |
| $paramod\csr\HART_ID=32'00000000000000000000000000000000 | 1162 | 176 | 0 |
| $paramod\csr\HART_ID=32'00000000000000000000000000000001 | 1169 | 176 | 0 |
| $paramod\eth_mac_controller\ID_WIDTH=s32'00000000000000000000000000000100 | 21 | 13 | 0 |
| $paramod\gpio\WIDTH=s32'00000000000000000000000000100000 | 336 | 128 | 0 |
| $paramod\l2_cache_mesi\ID_WIDTH=s32'00000000000000000000000000000100 | 21 | 13 | 0 |
| $paramod\mipi_csi2_rx\ID_WIDTH=s32'00000000000000000000000000000100 | 21 | 13 | 0 |
| $paramod\sd_mmc_controller\ID_WIDTH=s32'00000000000000000000000000000100 | 21 | 13 | 0 |
| $paramod\sdram_controller\CLK_FREQ=s32'00000101111101011110000100000000 | 876 | 224 | 0 |
| $paramod\spi_qspi_controller\ID_WIDTH=s32'00000000000000000000000000000100 | 21 | 13 | 0 |
| $paramod\usb_controller\ID_WIDTH=s32'00000000000000000000000000000100 | 768 | 297 | 0 |
| alu | 1550 | 0 | 0 |
| branch_predictor | 29854 | 6728 | 0 |
| control_unit | 142 | 0 | 0 |
| imm_gen | 243 | 0 | 0 |
| mul_div_unit | 9259 | 140 | 0 |
| npu_local_ram | 5 | 0 | 1 |
| reg_file | 78 | 0 | 1 |
| seg7_driver | 570 | 137 | 8 |
| soc_top_pipeline | 119 | 0 | 0 |
| timer | 1041 | 128 | 0 |

Design hierarchy totals (Yosys):
```
soc_top_pipeline                  1
     $paramod$03dfeeb62448be12074e8e2dd326cf8285177924\axi4_dmem_slave      1
       $paramod$46cebf362342bd1f86752091674eafd735e963e5\data_mem      1
     $paramod$155aeb1c56e43d5b3c5e496e7eef268469834f30\cpu_core_pipeline      1
       $paramod$17448db5e31941c2a3cb6caf790b96786e385acf\l1_icache      1
       $paramod$e400f5ffaace7646dc31372c8e472106643989a3\l1_dcache      1
       $paramod\csr\HART_ID=32'00000000000000000000000000000000      1
       alu                           1
       control_unit                  1
       imm_gen                       1
       mul_div_unit                  1
       reg_file                      1
     $paramod$33ec7709328fcc3ab04df45ffa60ef316334bf6d\axi4_imem_slave      2
       $paramod$ac554c10df1a6b380a84f346523b6b3dc0816fce\imem      1
     $paramod$4b053be7c9fbd428f01a22a2d68e48f60da833c6\axi4_npu_slave      1
       $paramod$dcb712eef0ab637fbe3752cd126f9b1021154da2\npu_systolic_array      1
       npu_local_ram                 1
     $paramod$669fdaf15f6826e766d1e59e7287eb0c4b5e89dc\cpu_core_pipeline      1
       $paramod$17448db5e31941c2a3cb6caf790b96786e385acf\l1_icache      1
       $paramod$e400f5ffaace7646dc31372c8e472106643989a3\l1_dcache      1
       $paramod\csr\HART_ID=32'00000000000000000000000000000001      1
       alu                           1
       control_unit                  1
       imm_gen                       1
       mul_div_unit                  1
       reg_file                      1
     $paramod$85eff5391d70f6ba3439464012037d1773180f3c\axi4_gpio_slave      1
       $paramod\gpio\WIDTH=s32'00000000000000000000000000100000      1
     $paramod$d250e8a96078db42a9a43e9ef836ac168f9ff8d3\axi4_uart_slave      1
       $paramod$4a63c3674f5d7e02dd2349596a4543cf404cd270\uart      1
     $paramod\axi4_arbiter\ID_WIDTH=s32'00000000000000000000000000000100      2
     $paramod\axi4_dma\ID_WIDTH=s32'00000000000000000000000000000100      1
     $paramod\axi4_interconnect\ID_WIDTH=s32'00000000000000000000000000000100      1
     $paramod\axi4_sdram_bridge\ID_WIDTH=s32'00000000000000000000000000000100      1
     $paramod\axi4_seg7_slave\ID_WIDTH=s32'00000000000000000000000000000100      1
       seg7_driver                   1
     $paramod\axi4_timer_slave\ID_WIDTH=s32'00000000000000000000000000000100      1
       timer                         1
     $paramod\eth_mac_controller\ID_WIDTH=s32'00000000000000000000000000000100      1
     $paramod\l2_cache_mesi\ID_WIDTH=s32'00000000000000000000000000000100      1
     $paramod\mipi_csi2_rx\ID_WIDTH=s32'00000000000000000000000000000100      1
     $paramod\sd_mmc_controller\ID_WIDTH=s32'00000000000000000000000000000100      1
     $paramod\sdram_controller\CLK_FREQ=s32'00000101111101011110000100000000      1
     $paramod\spi_qspi_controller\ID_WIDTH=s32'00000000000000000000000000000100      1
     $paramod\usb_controller\ID_WIDTH=s32'00000000000000000000000000000100      1

   Number of wires:              54031
   Number of wire bits:          81895
   Number of public wires:        3627
   Number of public wire bits:   28619
   Number of memories:               0
   Number of memory bits:            0
   Number of processes:              0
   Number of cells:              59945
     $_ANDNOT_                   16169
     $_AND_                       4172
     $_DFFE_PN0N_                  151
     $_DFFE_PN0P_                 4675
     $_DFFE_PN1P_                   81
     $_DFFE_PP_                    215
     $_DFF_PN0_                    531
     $_DFF_PN1_                     15
     $_MUX_                       7345
     $_NAND_                      2037
     $_NOR_                       2630
     $_NOT_                       1839
     $_ORNOT_                     1790
     $_OR_                        8354
     $_SDFFCE_PN0P_                 46
     $_SDFFCE_PN1P_                  3
     $_SDFFCE_PP0P_                 29
     $_XNOR_                      2926
     $_XOR_                       6904
     $mem_v2                        33

49. Executing FLATTEN pass (flatten design).
Deleting now unused module $paramod$03dfeeb62448be12074e8e2dd326cf8285177924\axi4_dmem_slave.
Deleting now unused module $paramod$155aeb1c56e43d5b3c5e496e7eef268469834f30\cpu_core_pipeline.
Deleting now unused module $paramod$17448db5e31941c2a3cb6caf790b96786e385acf\l1_icache.
Deleting now unused module $paramod$33ec7709328fcc3ab04df45ffa60ef316334bf6d\axi4_imem_slave.
Deleting now unused module $paramod$46cebf362342bd1f86752091674eafd735e963e5\data_mem.
Deleting now unused module $paramod$4a63c3674f5d7e02dd2349596a4543cf404cd270\uart.
Deleting now unused module $paramod$4b053be7c9fbd428f01a22a2d68e48f60da833c6\axi4_npu_slave.
Deleting now unused module $paramod$669fdaf15f6826e766d1e59e7287eb0c4b5e89dc\cpu_core_pipeline.
Deleting now unused module $paramod$85eff5391d70f6ba3439464012037d1773180f3c\axi4_gpio_slave.
Deleting now unused module $paramod$ac554c10df1a6b380a84f346523b6b3dc0816fce\imem.
Deleting now unused module $paramod$d250e8a96078db42a9a43e9ef836ac168f9ff8d3\axi4_uart_slave.
Deleting now unused module $paramod$dcb712eef0ab637fbe3752cd126f9b1021154da2\npu_systolic_array.
Deleting now unused module $paramod$e400f5ffaace7646dc31372c8e472106643989a3\l1_dcache.
Deleting now unused module $paramod\axi4_arbiter\ID_WIDTH=s32'00000000000000000000000000000100.
Deleting now unused module $paramod\axi4_dma\ID_WIDTH=s32'00000000000000000000000000000100.
Deleting now unused module $paramod\axi4_interconnect\ID_WIDTH=s32'00000000000000000000000000000100.
Deleting now unused module $paramod\axi4_sdram_bridge\ID_WIDTH=s32'00000000000000000000000000000100.
Deleting now unused module $paramod\axi4_seg7_slave\ID_WIDTH=s32'00000000000000000000000000000100.
Deleting now unused module $paramod\axi4_timer_slave\ID_WIDTH=s32'00000000000000000000000000000100.
Deleting now unused module $paramod\csr\HART_ID=32'00000000000000000000000000000000.
Deleting now unused module 
```

Flattened design after cross-boundary dead-logic removal (`flatten; opt -full; opt_clean -purge`):
generic cells 57433, flip-flops 5393, RAM macros 33

```
52. Printing statistics.

=== soc_top_pipeline ===

   Number of wires:              49455
   Number of wire bits:          59953
   Number of public wires:         838
   Number of public wire bits:    8598
   Number of memories:               0
   Number of memory bits:            0
   Number of processes:              0
   Number of cells:              57433
     $_ANDNOT_                   16064
     $_AND_                       3747
     $_DFFE_PN0N_                   51
     $_DFFE_PN0P_                 4516
     $_DFFE_PN1P_                   81
     $_DFFE_PP_                    183
     $_DFF_PN0_                    489
     $_DFF_PN1_                     12
     $_MUX_                       6391
     $_NAND_                      1990
     $_NOR_                       2616
     $_NOT_                       1767
     $_ORNOT_                     1663
     $_OR_                        7920
     $_SDFFCE_PN0P_                 32
     $_SDFFCE_PP0P_                 29
     $_XNOR_                      2894
     $_XOR_                       6846
     $mem_v2                        33
     $mux                          109

Warnings: 14 unique messages, 20 total
End of script. Logfile hash: e58b5a6234, CPU: user 87.66s system 0.23s, MEM: 412.61 MB peak
Yosys 0.33 (git sha1 2584903a060)
Time spent: 31% 76x opt_expr (28 sec), 20% 39x opt_clean (18 sec), ...
Warning: Replacing memory \cmd_queue with list of registers. See rtl/axi4_npu_slave.v:168
Warning: Replacing memory \btb_target with list of registers. See rtl/branch_predictor.v:178
Warning: Replacing memory \btb_tag_arr with list of registers. See rtl/branch_predictor.v:177
Warning: Replacing memory \btb_valid with list of registers. See rtl/branch_predictor.v:132
Warning: Replacing memory \chs with list of registers. See rtl/branch_predictor.v:129
Warning: Replacing memory \pht with list of registers. See rtl/branch_predictor.v:128
Warning: Replacing memory \lht with list of registers. See rtl/branch_predictor.v:127
Warning: Encountered `translate_off' comment! Such legacy hot comments are supported by Yosys, but are not part of any formal language specification. Using a portable and standards-compliant construct such as `ifdef is recommended!
Warning: Replacing memory \weights with list of registers. See rtl/npu_systolic_array.v:85
Warning: Replacing memory \accum with list of registers. See rtl/npu_systolic_array.v:83
Warning: Replacing memory \mac_step_dup with list of registers. See rtl/npu_systolic_array.v:81
Warning: Yosys has only limited support for tri-state logic at the moment. (rtl/sdram_controller.v:134)
Warning: Replacing memory \open_row with list of registers. See rtl/sdram_controller.v:254
Warning: Replacing memory \row_open with list of registers. See rtl/sdram_controller.v:164
```
