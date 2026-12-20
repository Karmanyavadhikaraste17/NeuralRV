# nrv_soc resource ESTIMATES (yosys generic synthesis, not Quartus/Vivado results)

Produced by `litex/synth/yosys_nrv_soc.sh` (Yosys 0.33) from the Verilog LiteX generates for
`boards/de2_115_nrv.py` and `boards/arty_nrv.py`. Vendor PLL/DDIO cells are black boxes.

## Cyclone IV E (`synth_intel -family cycloneive`)

| design | LUT4 (lcell_comb) | FFs | M9K (altsyncram) | mult cells |
|---|---:|---:|---:|---:|
| VexRiscv full+cfu (CPU only) | 6994 | 1712 | 12 | 0 |
| npu_v2 loose port: nrv_vmm_axil (N=4, 1 KB WMEM default) | 14835 | 3917 | 8 | 0 |
| npu_v2 tight port: Cfu (nrv_vmm_cfu, 1 KB WBUF) | 19543 | 9484 | 0 | 0 |
| **whole nrv_soc on DE2-115** (both ports, 4 KB WMEM, SDRAM ctrl, BIOS ROM) | 55378 | 28964 | 44 | 0 |

## Artix-7 (`synth_xilinx -family xc7`)

| design | LUT6 | FFs | BRAM (36k eq.) | DSP48E1 | LUTRAM cells | CARRY4 |
|---|---:|---:|---:|---:|---:|---:|
| VexRiscv full+cfu (CPU only) | 2676 | 1548 | 5 | 4 | 0 | 129 |
| npu_v2 loose port: nrv_vmm_axil | 5188 | 3273 | 1 | 36 | 8 | 425 |
| npu_v2 tight port: Cfu | 2425 | 1292 | 0 | 12 | 88 | 260 |
| **whole nrv_soc on Arty A7** (both ports, DDR3 LiteDRAM, BIOS ROM) | 14180 | 9181 | 24.5 | 52 | 182 | 1028 |
