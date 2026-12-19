| module (one instance, children counted separately) | generic cells | of which flip-flops | RAM macros ($mem) |
|---|---:|---:|---:|
| $paramod$03dfeeb62448be12074e8e2dd326cf8285177924\axi4_dmem_slave | 448 | 86 | 0 |
| $paramod$155aeb1c56e43d5b3c5e496e7eef268469834f30\cpu_core_pipeline | 2711 | 668 | 0 |
| $paramod$17448db5e31941c2a3cb6caf790b96786e385acf\l1_icache | 15848 | 4948 | 0 |
| $paramod$33ec7709328fcc3ab04df45ffa60ef316334bf6d\axi4_imem_slave | 247 | 48 | 0 |
| $paramod$46cebf362342bd1f86752091674eafd735e963e5\data_mem | 5 | 0 | 1 |
| $paramod$4a63c3674f5d7e02dd2349596a4543cf404cd270\uart | 903 | 128 | 2 |
| $paramod$4b053be7c9fbd428f01a22a2d68e48f60da833c6\axi4_npu_slave | 3516 | 646 | 0 |
| $paramod$669fdaf15f6826e766d1e59e7287eb0c4b5e89dc\cpu_core_pipeline | 2710 | 668 | 0 |
| $paramod$85eff5391d70f6ba3439464012037d1773180f3c\axi4_gpio_slave | 98 | 80 | 0 |
| $paramod$ac554c10df1a6b380a84f346523b6b3dc0816fce\imem | 1 | 0 | 1 |
| $paramod$d250e8a96078db42a9a43e9ef836ac168f9ff8d3\axi4_uart_slave | 118 | 93 | 0 |
| $paramod$dcb712eef0ab637fbe3752cd126f9b1021154da2\npu_systolic_array | 9229 | 265 | 0 |
| $paramod$e400f5ffaace7646dc31372c8e472106643989a3\l1_dcache | 26797 | 5055 | 0 |
| $paramod\axi4_arbiter\ID_WIDTH=s32'00000000000000000000000000000100 | 510 | 7 | 0 |
| $paramod\axi4_dma\ID_WIDTH=s32'00000000000000000000000000000100 | 3212 | 542 | 1 |
| $paramod\axi4_interconnect\ID_WIDTH=s32'00000000000000000000000000000100 | 2039 | 51 | 0 |
| $paramod\axi4_sdram_bridge\ID_WIDTH=s32'00000000000000000000000000000100 | 158 | 42 | 0 |
| $paramod\axi4_seg7_slave\ID_WIDTH=s32'00000000000000000000000000000100 | 100 | 81 | 0 |
| $paramod\axi4_timer_slave\ID_WIDTH=s32'00000000000000000000000000000100 | 118 | 93 | 0 |
| $paramod\csr\HART_ID=32'00000000000000000000000000000000 | 1163 | 176 | 0 |
| $paramod\csr\HART_ID=32'00000000000000000000000000000001 | 1168 | 176 | 0 |
| $paramod\eth_mac_controller\ID_WIDTH=s32'00000000000000000000000000000100 | 21 | 13 | 0 |
| $paramod\gpio\WIDTH=s32'00000000000000000000000000100000 | 331 | 128 | 0 |
| $paramod\l2_cache_mesi\ID_WIDTH=s32'00000000000000000000000000000100 | 21 | 13 | 0 |
| $paramod\mipi_csi2_rx\ID_WIDTH=s32'00000000000000000000000000000100 | 21 | 13 | 0 |
| $paramod\sd_mmc_controller\ID_WIDTH=s32'00000000000000000000000000000100 | 21 | 13 | 0 |
| $paramod\sdram_controller\CLK_FREQ=s32'00000101111101011110000100000000 | 871 | 224 | 0 |
| $paramod\spi_qspi_controller\ID_WIDTH=s32'00000000000000000000000000000100 | 21 | 13 | 0 |
| $paramod\usb_controller\ID_WIDTH=s32'00000000000000000000000000000100 | 768 | 297 | 0 |
| alu | 1550 | 0 | 0 |
| branch_predictor | 30237 | 6728 | 0 |
| control_unit | 136 | 0 | 0 |
| imm_gen | 243 | 0 | 0 |
| mul_div_unit | 9398 | 140 | 0 |
| npu_local_ram | 5 | 0 | 1 |
| reg_file | 78 | 0 | 1 |
| seg7_driver | 558 | 137 | 8 |
| soc_top_pipeline | 119 | 0 | 0 |
| timer | 1054 | 128 | 0 |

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

   Number of wires:             116824
   Number of wire bits:         162047
   Number of public wires:        4380
   Number of public wire bits:   47281
   Number of memories:               0
   Number of memory bits:            0
   Number of processes:              0
   Number of cells:             141076
     $_ANDNOT_                   47939
     $_AND_                       4408
     $_DFFE_PN0N_                  183
     $_DFFE_PN0P_                24165
     $_DFFE_PN1P_                   80
     $_DFFE_PP_                    244
     $_DFF_PN0_                    434
     $_DFF_PN1_                     15
     $_MUX_                       7467
     $_NAND_                      2310
     $_NOR_                       2428
     $_NOT_                       2023
     $_ORNOT_                     2229
     $_OR_                       37158
     $_SDFFCE_PN0P_                 46
     $_SDFFCE_PN1P_                  3
     $_XNOR_                      2885
     $_XOR_                       7042
     $mem_v2                        17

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
Deleting now unused module $paramod\csr\HART_ID=32'000000000000000
```

Flattened design after cross-boundary dead-logic removal (`flatten; opt -full; opt_clean -purge`):
generic cells 138579, flip-flops 24827, RAM macros 17

```
52. Printing statistics.

=== soc_top_pipeline ===

   Number of wires:             112169
   Number of wire bits:         140221
   Number of public wires:        1611
   Number of public wire bits:   27417
   Number of memories:               0
   Number of memory bits:            0
   Number of processes:              0
   Number of cells:             138579
     $_ANDNOT_                   47831
     $_AND_                       3984
     $_DFFE_PN0N_                   68
     $_DFFE_PN0P_                23933
     $_DFFE_PN1P_                   80
     $_DFFE_PP_                    212
     $_DFF_PN0_                    490
     $_DFF_PN1_                     12
     $_MUX_                       6771
     $_NAND_                      2266
     $_NOR_                       2421
     $_NOT_                       1950
     $_ORNOT_                     2105
     $_OR_                       36461
     $_SDFFCE_PN0P_                 32
     $_XNOR_                      2853
     $_XOR_                       6984
     $mem_v2                        17
     $mux                          109

Warnings: 22 unique messages, 36 total
End of script. Logfile hash: 64425da867, CPU: user 157.37s system 0.47s, MEM: 676.38 MB peak
Yosys 0.33 (git sha1 2584903a060)
Time spent: 32% 71x opt_expr (51 sec), 21% 39x opt_clean (34 sec), ...
Warning: Replacing memory \cmd_queue with list of registers. See <repo>/rtl/axi4_npu_slave.v:168
Warning: Replacing memory \btb_target with list of registers. See <repo>/rtl/branch_predictor.v:178
Warning: Replacing memory \btb_tag_arr with list of registers. See <repo>/rtl/branch_predictor.v:177
Warning: Replacing memory \btb_valid with list of registers. See <repo>/rtl/branch_predictor.v:132
Warning: Replacing memory \chs with list of registers. See <repo>/rtl/branch_predictor.v:129
Warning: Replacing memory \pht with list of registers. See <repo>/rtl/branch_predictor.v:128
Warning: Replacing memory \lht with list of registers. See <repo>/rtl/branch_predictor.v:127
Warning: Encountered `translate_off' comment! Such legacy hot comments are supported by Yosys, but are not part of any formal language specification. Using a portable and standards-compliant construct such as `ifdef is recommended!
Warning: Replacing memory \data with list of registers. See <repo>/rtl/l1_dcache.v:213
Warning: Replacing memory \tags with list of registers. See <repo>/rtl/l1_dcache.v:211
Warning: Replacing memory \valid with list of registers. See <repo>/rtl/l1_dcache.v:210
Warning: Replacing memory \lru with list of registers. See <repo>/rtl/l1_dcache.v:208
Warning: Replacing memory \data with list of registers. See <repo>/rtl/l1_icache.v:153
Warning: Replacing memory \tags with list of registers. See <repo>/rtl/l1_icache.v:151
Warning: Replacing memory \valid with list of registers. See <repo>/rtl/l1_icache.v:150
Warning: Replacing memory \lru with list of registers. See <repo>/rtl/l1_icache.v:148
Warning: Replacing memory \weights with list of registers. See <repo>/rtl/npu_systolic_array.v:85
Warning: Replacing memory \accum with list of registers. See <repo>/rtl/npu_systolic_array.v:83
Warning: Replacing memory \mac_step_dup with list of registers. See <repo>/rtl/npu_systolic_array.v:81
Warning: Yosys has only limited support for tri-state logic at the moment. (<repo>/rtl/sdram_controller.v:134)
Warning: Replacing memory \open_row with list of registers. See <repo>/rtl/sdram_controller.v:254
Warning: Replacing memory \row_open with list of registers. See <repo>/rtl/sdram_controller.v:164
```
