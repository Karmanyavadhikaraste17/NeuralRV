### Table 1 - cycles per layer (whole layer = all calls; bit-exact vs SW: all PASS)

| workload | rows x cols x calls | MACs | SW | TIGHT | TIGHT_BUF | LOOSE_PIO | LOOSE_RES | LOOSE_DMA | HYBRID | winner | hybrid picked |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---|---|
| MV16x64 | 16x64x1 | 1,024 | 13,206 | 2,689 | 16,589 | 6,710 | 6,560 | **2,636** | 3,041 | LOOSE_DMA | TIGHT |
| MV64x64 | 64x64x1 | 4,096 | 44,554 | **8,493** | 8,521 | 25,016 | 24,374 | 8,506 | 8,887 | TIGHT | TIGHT |
| MV256x256 | 256x256x1 | 65,536 | 860,906 | 186,829 | 186,857 | 390,163 | 390,179 | **112,115** | 112,163 | LOOSE_DMA | LOOSE_DMA |
| DHT_L0_fc16x16 | 16x16x1 | 256 | 2,885 | **809** | 4,605 | 3,094 | 2,944 | 1,483 | 1,161 | TIGHT | TIGHT |
| DHT_L1_fc2x16 | 2x16x1 | 32 | 491 | **207** | 713 | 1,027 | 1,000 | 854 | 559 | TIGHT | TIGHT |
| VIB_L0_conv16x15 | 16x15x256 | 61,440 | 688,260 | 1,041,988 | **224,259** | 1,415,179 | 261,855 | 257,722 | 233,469 | TIGHT_BUF | TIGHT_BUF |
| VIB_L2_conv16x80 | 16x80x128 | 163,840 | 1,698,848 | 319,552 | 323,009 | 993,341 | 184,562 | **179,197** | 184,424 | LOOSE_DMA | LOOSE_DMA |
| VIB_L4_conv32x80 | 32x80x64 | 163,840 | 1,689,276 | 320,528 | 322,257 | 999,628 | 164,148 | **152,236** | 154,840 | LOOSE_DMA | LOOSE_DMA |
| VIB_L6_conv32x96 | 32x96x32 | 98,304 | 1,033,716 | 187,924 | 188,789 | 565,760 | 100,562 | **86,228** | 87,519 | LOOSE_DMA | LOOSE_DMA |
| VIB_L8_fc4x32 | 4x32x1 | 128 | 1,437 | **353** | 2,209 | 1,402 | 1,375 | 998 | 703 | TIGHT | TIGHT |
| KWS_L0_conv64x40 | 64x40x125 | 320,000 | 3,381,001 | 776,705 | 780,081 | 2,127,608 | 399,886 | **387,018** | 392,123 | LOOSE_DMA | LOOSE_DMA |
| KWS_L2_conv64x64 | 64x64x125 | 512,000 | 5,481,802 | 1,061,025 | 1,064,401 | 3,105,788 | 494,814 | **476,822** | 481,927 | LOOSE_DMA | LOOSE_DMA |
| KWS_L10_fc12x64 | 12x64x1 | 768 | 7,925 | **1,497** | 12,321 | 5,036 | 4,927 | 2,244 | 1,847 | TIGHT | TIGHT |

### Table 2 - speed-up vs SW and the loose/tight crossover

| workload | weights/call | W re-used | best tight (x SW) | best loose (x SW) | loose/tight cycle ratio | hybrid vs best single |
|---|---:|---|---|---|---:|---:|
| MV16x64 | 1,024 | no | TIGHT 4.91x | LOOSE_DMA 5.01x | 0.98 (loose wins) | 1.154 |
| MV64x64 | 4,096 | no | TIGHT 5.25x | LOOSE_DMA 5.24x | 1.00 (tight wins) | 1.046 |
| MV256x256 | 65,536 | no | TIGHT 4.61x | LOOSE_DMA 7.68x | 0.60 (loose wins) | 1.000 |
| DHT_L0_fc16x16 | 256 | no | TIGHT 3.57x | LOOSE_DMA 1.95x | 1.83 (tight wins) | 1.435 |
| DHT_L1_fc2x16 | 32 | no | TIGHT 2.37x | LOOSE_DMA 0.57x | 4.13 (tight wins) | 2.700 |
| VIB_L0_conv16x15 | 240 | yes (x256) | TIGHT_BUF 3.07x | LOOSE_DMA 2.67x | 1.15 (tight wins) | 1.041 |
| VIB_L2_conv16x80 | 1,280 | yes (x128) | TIGHT 5.32x | LOOSE_DMA 9.48x | 0.56 (loose wins) | 1.029 |
| VIB_L4_conv32x80 | 2,560 | yes (x64) | TIGHT 5.27x | LOOSE_DMA 11.10x | 0.47 (loose wins) | 1.017 |
| VIB_L6_conv32x96 | 3,072 | yes (x32) | TIGHT 5.50x | LOOSE_DMA 11.99x | 0.46 (loose wins) | 1.015 |
| VIB_L8_fc4x32 | 128 | no | TIGHT 4.07x | LOOSE_DMA 1.44x | 2.83 (tight wins) | 1.992 |
| KWS_L0_conv64x40 | 2,560 | yes (x125) | TIGHT 4.35x | LOOSE_DMA 8.74x | 0.50 (loose wins) | 1.013 |
| KWS_L2_conv64x64 | 4,096 | yes (x125) | TIGHT 5.17x | LOOSE_DMA 11.50x | 0.45 (loose wins) | 1.011 |
| KWS_L10_fc12x64 | 768 | no | TIGHT 5.29x | LOOSE_DMA 3.53x | 1.50 (tight wins) | 1.234 |

### Table 3 - per-model totals (sum over the accelerated layers)

| model | SW | all TIGHT (best tight per layer) | all LOOSE (best loose per layer) | HYBRID (measured) | oracle (best per layer) | HYBRID vs all-tight | HYBRID vs all-loose |
|---|---:|---:|---:|---:|---:|---:|---:|
| DHT MLP (16-16-2) | 3,376 | 1,016 (3.32x) | 2,337 (1.44x) | **1,720 (1.96x)** | 1,016 | 0.59x faster | 1.36x faster |
| Vibration 1-D CNN | 5,111,537 | 1,052,616 (4.86x) | 676,381 (7.56x) | **660,955 (7.73x)** | 642,273 | 1.59x faster | 1.02x faster |
| KWS DS-CNN (conv + 4 pointwise + FC) | 25,316,134 | 5,022,302 (5.04x) | 2,296,550 (11.02x) | **2,321,678 (10.90x)** | 2,295,803 | 2.16x faster | 0.99x faster |

### Table 4 - bit-plane hook (CONTRACTS.md 5): cheap pass (hi plane) and escalation (hi+lo)

| workload | SW | TIGHT (CFU MAC4_W4) | LOOSE_PIO | LOOSE_RES (VMM W4A8) | check |
|---|---:|---:|---:|---:|---|
| MV64x64_bp_cheap | 33,911 | 4,852 | 12,716 | 12,404 | PASS |
| MV64x64_bp_full | 70,218 | 12,061 | 27,602 | 26,993 | PASS |
| VIB_L4_bp_cheap | 1,327,104 | 182,886 | 503,776 | 107,488 | PASS |
| VIB_L4_bp_full | 2,747,191 | 457,478 | 1,091,412 | 199,075 | PASS |
| KWS_L2_bp_cheap | 4,076,728 | 565,036 | 1,578,932 | 319,068 | PASS |
| KWS_L2_bp_full | 8,454,122 | 1,428,221 | 3,443,442 | 608,481 | PASS |

### Table 5 - instructions retired (minstret) and code size

| workload | SW instret | TIGHT instret | LOOSE_RES instret | LOOSE_DMA instret | IPC SW / TIGHT / LOOSE_DMA |
|---|---:|---:|---:|---:|---|
| MV16x64 | 7,352 | 1,278 | 4,310 | 735 | 0.56 / 0.48 / 0.28 |
| MV64x64 | 29,288 | 4,926 | 16,298 | 1,942 | 0.66 / 0.58 / 0.23 |
| MV256x256 | 461,096 | 68,670 | 238,316 | 16,988 | 0.54 / 0.37 / 0.15 |
| DHT_L0_fc16x16 | 1,976 | 510 | 1,562 | 570 | 0.68 / 0.63 / 0.38 |
| DHT_L1_fc2x16 | 282 | 118 | 522 | 350 | 0.57 / 0.57 / 0.41 |
| VIB_L0_conv16x15 | 472,594 | 728,849 | 150,750 | 147,848 | 0.69 / 0.70 / 0.57 |
| VIB_L2_conv16x80 | 1,168,146 | 194,193 | 88,542 | 84,141 | 0.69 / 0.61 / 0.47 |
| VIB_L4_conv32x80 | 1,166,738 | 191,313 | 76,906 | 68,058 | 0.69 / 0.60 / 0.45 |
| VIB_L6_conv32x96 | 698,066 | 112,049 | 47,658 | 37,103 | 0.68 / 0.60 / 0.43 |
| VIB_L8_fc4x32 | 972 | 238 | 823 | 418 | 0.68 / 0.67 / 0.42 |
| KWS_L0_conv64x40 | 2,314,768 | 485,642 | 194,660 | 185,483 | 0.68 / 0.63 / 0.48 |
| KWS_L2_conv64x64 | 3,658,768 | 613,642 | 227,594 | 213,286 | 0.67 / 0.58 / 0.45 |
| KWS_L10_fc12x64 | 5,524 | 974 | 3,311 | 695 | 0.70 / 0.65 / 0.31 |

Backend code size (`.text` bytes, -O2, from `nm -S` of the benchmark ELF):

| backend | bytes |
|---|---:|
| SW | 116 |
| TIGHT | 596 |
| TIGHT_BUF | 584 |
| LOOSE | 2084 |
| LOOSE_DMA | 348 |
| HYBRID | 372 |
| BP_SW | 352 |
| BP_TIGHT | 720 |
| BP_LOOSE | 240 |
