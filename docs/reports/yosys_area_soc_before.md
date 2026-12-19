| module (one instance, children counted separately) | generic cells | of which flip-flops | RAM macros ($mem) |
|---|---:|---:|---:|
| $paramod$14f9bb41e8171421e3638b025d3107e9d33317ad\axi4_dmem_slave | 447 | 86 | 0 |
| $paramod$17448db5e31941c2a3cb6caf790b96786e385acf\l1_icache | 15811 | 4947 | 0 |
| $paramod$33ec7709328fcc3ab04df45ffa60ef316334bf6d\axi4_imem_slave | 247 | 48 | 0 |
| $paramod$85eff5391d70f6ba3439464012037d1773180f3c\axi4_gpio_slave | 98 | 80 | 0 |
| $paramod$85f7256607b722891a5dea23c420df8fa44e2b22\cpu_core_pipeline | 2716 | 668 | 0 |
| $paramod$9ef6bab42a3f98c279e96c2dd9e3dc9a15e78d1b\uart | 903 | 128 | 2 |
| $paramod$a92bf75f4ff6862fca8d97e2503013e0b0d59f83\axi4_uart_slave | 118 | 93 | 0 |
| $paramod$ac554c10df1a6b380a84f346523b6b3dc0816fce\imem | 1 | 0 | 1 |
| $paramod$e400f5ffaace7646dc31372c8e472106643989a3\l1_dcache | 26792 | 5055 | 0 |
| $paramod$fbc40c6d710578b50a042cf7ae210cc54e985993\npu_systolic_array | 29831 | 652 | 0 |
| $paramod\axi4_arbiter\ID_WIDTH=s32'00000000000000000000000000000100 | 510 | 7 | 0 |
| $paramod\axi4_dma\ID_WIDTH=s32'00000000000000000000000000000100 | 46410 | 8781 | 0 |
| $paramod\axi4_interconnect\ID_WIDTH=s32'00000000000000000000000000000100 | 1774 | 41 | 0 |
| $paramod\axi4_npu_slave\ID_WIDTH=s32'00000000000000000000000000000100 | 4863 | 1411 | 0 |
| $paramod\axi4_sdram_bridge\ID_WIDTH=s32'00000000000000000000000000000100 | 159 | 42 | 0 |
| $paramod\axi4_seg7_slave\ID_WIDTH=s32'00000000000000000000000000000100 | 100 | 81 | 0 |
| $paramod\axi4_timer_slave\ID_WIDTH=s32'00000000000000000000000000000100 | 118 | 93 | 0 |
| $paramod\data_mem\DEPTH_WORDS=s32'00000000000000000010000000000000 | 5 | 0 | 1 |
| $paramod\eth_mac_controller\ID_WIDTH=s32'00000000000000000000000000000100 | 21 | 13 | 0 |
| $paramod\gpio\WIDTH=s32'00000000000000000000000000100000 | 331 | 128 | 0 |
| $paramod\l2_cache_mesi\ID_WIDTH=s32'00000000000000000000000000000100 | 21 | 13 | 0 |
| $paramod\mipi_csi2_rx\ID_WIDTH=s32'00000000000000000000000000000100 | 21 | 13 | 0 |
| $paramod\sd_mmc_controller\ID_WIDTH=s32'00000000000000000000000000000100 | 21 | 13 | 0 |
| $paramod\spi_qspi_controller\ID_WIDTH=s32'00000000000000000000000000000100 | 21 | 13 | 0 |
| $paramod\usb_controller\ID_WIDTH=s32'00000000000000000000000000000100 | 768 | 297 | 0 |
| alu | 1550 | 0 | 0 |
| branch_predictor | 29894 | 6728 | 0 |
| control_unit | 136 | 0 | 0 |
| csr | 875 | 176 | 0 |
| imm_gen | 243 | 0 | 0 |
| mul_div_unit | 8784 | 140 | 0 |
| npu_local_ram | 5 | 0 | 1 |
| reg_file | 78 | 0 | 1 |
| sdram_controller | 884 | 224 | 0 |
| seg7_driver | 558 | 137 | 8 |
| soc_top_pipeline | 119 | 0 | 0 |
| timer | 1054 | 128 | 0 |

Design hierarchy totals (Yosys):
```
soc_top_pipeline                  1
     $paramod$14f9bb41e8171421e3638b025d3107e9d33317ad\axi4_dmem_slave      1
       $paramod\data_mem\DEPTH_WORDS=s32'00000000000000000010000000000000      1
     $paramod$33ec7709328fcc3ab04df45ffa60ef316334bf6d\axi4_imem_slave      2
       $paramod$ac554c10df1a6b380a84f346523b6b3dc0816fce\imem      1
     $paramod$85eff5391d70f6ba3439464012037d1773180f3c\axi4_gpio_slave      1
       $paramod\gpio\WIDTH=s32'00000000000000000000000000100000      1
     $paramod$85f7256607b722891a5dea23c420df8fa44e2b22\cpu_core_pipeline      2
       $paramod$17448db5e31941c2a3cb6caf790b96786e385acf\l1_icache      1
       $paramod$e400f5ffaace7646dc31372c8e472106643989a3\l1_dcache      1
       alu                           1
       control_unit                  1
       csr                           1
       imm_gen                       1
       mul_div_unit                  1
       reg_file                      1
     $paramod$a92bf75f4ff6862fca8d97e2503013e0b0d59f83\axi4_uart_slave      1
       $paramod$9ef6bab42a3f98c279e96c2dd9e3dc9a15e78d1b\uart      1
     $paramod\axi4_arbiter\ID_WIDTH=s32'00000000000000000000000000000100      2
     $paramod\axi4_dma\ID_WIDTH=s32'00000000000000000000000000000100      1
     $paramod\axi4_interconnect\ID_WIDTH=s32'00000000000000000000000000000100      1
     $paramod\axi4_npu_slave\ID_WIDTH=s32'00000000000000000000000000000100      1
       $paramod$fbc40c6d710578b50a042cf7ae210cc54e985993\npu_systolic_array      2
       npu_local_ram                 1
     $paramod\axi4_sdram_bridge\ID_WIDTH=s32'00000000000000000000000000000100      1
     $paramod\axi4_seg7_slave\ID_WIDTH=s32'00000000000000000000000000000100      1
       seg7_driver                   1
     $paramod\axi4_timer_slave\ID_WIDTH=s32'00000000000000000000000000000100      1
       timer                         1
     $paramod\eth_mac_controller\ID_WIDTH=s32'00000000000000000000000000000100      1
     $paramod\l2_cache_mesi\ID_WIDTH=s32'00000000000000000000000000000100      1
     $paramod\mipi_csi2_rx\ID_WIDTH=s32'00000000000000000000000000000100      1
     $paramod\sd_mmc_controller\ID_WIDTH=s32'00000000000000000000000000000100      1
     $paramod\spi_qspi_controller\ID_WIDTH=s32'00000000000000000000000000000100      1
     $paramod\usb_controller\ID_WIDTH=s32'00000000000000000000000000000100      1
     sdram_controller                1

   Number of wires:             199442
   Number of wire bits:         255532
   Number of public wires:        4634
   Number of public wire bits:   58042
   Number of memories:               0
   Number of memory bits:            0
   Number of processes:              0
   Number of cells:             233919
     $_ANDNOT_                   77729
     $_AND_                       8407
     $_DFFE_PN0N_                  471
     $_DFFE_PN0P_                24845
     $_DFFE_PN1P_                   78
     $_DFFE_PP_                   9277
     $_DFF_PN0_                    464
     $_DFF_PN1_                     17
     $_MUX_                      11454
     $_NAND_                      4404
     $_NOR_                       6855
     $_NOT_                       2242
     $_ORNOT_                     2886
     $_OR_                       60104
     $_SDFFCE_PN0P_                 46
     $_SDFFCE_PN1P_                  3
     $_XNOR_                      7025
     $_XOR_                      17577
     $mem_v2                        16
     $print                         19

49. Executing FLATTEN pass (flatten design).
Deleting now unused module $paramod$14f9bb41e8171421e3638b025d3107e9d33317ad\axi4_dmem_slave.
Deleting now unused module $paramod$17448db5e31941c2a3cb6caf790b96786e385acf\l1_icache.
Deleting now unused module $paramod$33ec7709328fcc3ab04df45ffa60ef316334bf6d\axi4_imem_slave.
Deleting now unused module $paramod$85eff5391d70f6ba3439464012037d1773180f3c\axi4_gpio_slave.
Deleting now unused module $paramod$85f7256607b722891a5dea23c420df8fa44e2b22\cpu_core_pipeline.
Deleting now unused module $paramod$9ef6bab42a3f98c279e96c2dd9e3dc9a15e78d1b\uart.
Deleting now unused module $paramod$a92bf75f4ff6862fca8d97e2503013e0b0d59f83\axi4_uart_slave.
Deleting now unused module $paramod$ac554c10df1a6b380a84f346523b6b3dc0816fce\imem.
Deleting now unused module $paramod$e400f5ffaace7646dc31372c8e472106643989a3\l1_dcache.
Deleting now unused module $paramod$fbc40c6d710578b50a042cf7ae210cc54e985993\npu_systolic_array.
Deleting now unused module $paramod\axi4_arbiter\ID_WIDTH=s32'00000000000000000000000000000100.
Deleting now unused module $paramod\axi4_dma\ID_WIDTH=s32'00000000000000000000000000000100.
Deleting now unused module $paramod\axi4_interconnect\ID_WIDTH=s32'00000000000000000000000000000100.
Deleting now unused module $paramod\axi4_npu_slave\ID_WIDTH=s32'00000000000000000000000000000100.
Deleting now unused module $paramod\axi4_sdram_bridge\ID_WIDTH=s32'00000000000000000000000000000100.
Deleting now unused module $paramod\axi4_seg7_slave\ID_WIDTH=s32'00000000000000000000000000000100.
Deleting now unused module $paramod\axi4_timer_slave\ID_WIDTH=s32'00000000000000000000000000000100.
Deleting now unused module $paramod\data_mem\DEPTH_WORDS=s32'00000000000000000010000000000000.
Deleting now unused module $paramod\eth_mac_controller\ID_WIDTH=s32'00000000000000000000000000000100.
Deleting now unused module $paramod\gpio\WIDTH=s32'00000000000000000000000000100000.
Deleting now unused module $paramod\l2_cache_mesi\ID_WIDTH=s32'00000000000000000000000000000100.
Deleting now unused module $paramod\mipi_csi2_rx\ID_WIDTH=s32'00000000000000000000000000000100.
Deleting now unused module $paramod\sd_mmc_controller\ID_WIDTH=s32'00000000000000000000000000000100.
Deleting now unused module $paramod\spi_qspi_controller\ID_WIDTH=s32'00000000000000000000000000000100.
Deleting now unused module $paramod\usb_controller\ID_WIDTH=s32'00000000000000000000000000000100.
Deleting now unused module alu.
Deleting now unused module branch_predi
```

Flattened design after cross-boundary dead-logic removal (`flatten; opt -full; opt_clean -purge`):
generic cells 229670, flip-flops 34387, RAM macros 16

```
52. Printing statistics.

=== soc_top_pipeline ===

   Number of wires:             193771
   Number of wire bits:         231321
   Number of public wires:        1894
   Number of public wire bits:   37121
   Number of memories:               0
   Number of memory bits:            0
   Number of processes:              0
   Number of cells:             229670
     $_ANDNOT_                   76996
     $_AND_                       8253
     $_DFFE_PN0N_                  354
     $_DFFE_PN0P_                24241
     $_DFFE_PN1P_                   80
     $_DFFE_PP_                   9213
     $_DFF_PN0_                    457
     $_DFF_PN1_                     10
     $_MUX_                      10372
     $_NAND_                      4247
     $_NOR_                       6838
     $_NOT_                       2102
     $_ORNOT_                     2847
     $_OR_                       59195
     $_SDFFCE_PN0P_                 32
     $_XNOR_                      6993
     $_XOR_                      17389
     $mem_v2                        16
     $mux                           16
     $print                         19

Warnings: 122 unique messages, 143 total
End of script. Logfile hash: 3986c38d5d, CPU: user 226.73s system 0.56s, MEM: 927.07 MB peak
Yosys 0.33 (git sha1 2584903a060)
Time spent: 35% 71x opt_expr (80 sec), 20% 43x opt_clean (45 sec), ...
Warning: Replacing memory \fifo with list of registers. See <baseline rtl>/axi4_dma.v:401
Warning: Replacing memory \bias_buf_A with list of registers. See <baseline rtl>/axi4_npu_slave.v:460
Warning: Replacing memory \bias_buf_B with list of registers. See <baseline rtl>/axi4_npu_slave.v:459
Warning: Replacing memory \act_buf_A with list of registers. See <baseline rtl>/axi4_npu_slave.v:441
Warning: Replacing memory \act_buf_B with list of registers. See <baseline rtl>/axi4_npu_slave.v:440
Warning: Replacing memory \weight_buf_A with list of registers. See <baseline rtl>/axi4_npu_slave.v:408
Warning: Replacing memory \weight_buf_B with list of registers. See <baseline rtl>/axi4_npu_slave.v:407
Warning: Replacing memory \cmd_queue with list of registers. See <baseline rtl>/axi4_npu_slave.v:190
<baseline rtl>/axi4_npu_slave.v:328: Warning: Identifier `\cmd_enable_sparsity' is implicitly declared.
Warning: Replacing memory \btb_target with list of registers. See <baseline rtl>/branch_predictor.v:175
Warning: Replacing memory \btb_tag_arr with list of registers. See <baseline rtl>/branch_predictor.v:174
Warning: Replacing memory \btb_valid with list of registers. See <baseline rtl>/branch_predictor.v:129
Warning: Replacing memory \chs with list of registers. See <baseline rtl>/branch_predictor.v:126
Warning: Replacing memory \pht with list of registers. See <baseline rtl>/branch_predictor.v:125
Warning: Replacing memory \lht with list of registers. See <baseline rtl>/branch_predictor.v:124
Warning: Encountered `translate_off' comment! Such legacy hot comments are supported by Yosys, but are not part of any formal language specification. Using a portable and standards-compliant construct such as `ifdef is recommended!
Warning: Replacing memory \data with list of registers. See <baseline rtl>/l1_dcache.v:213
Warning: Replacing memory \tags with list of registers. See <baseline rtl>/l1_dcache.v:211
Warning: Replacing memory \valid with list of registers. See <baseline rtl>/l1
```
