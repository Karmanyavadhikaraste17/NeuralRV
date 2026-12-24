# 06 RTL design lead: map of all Verilog

Tree b94bd60. FACT = seen in code or in a run of mine, CLAIM = document only, INFERENCE = my conclusion.
My runs: Verilator 5.020 lint, Icarus directed tests, Yosys 0.33 `proc` latch check, all in `/tmp/p0/06` (volatile). Everything is simulation level.

## 1. What exists

Lines (`wc -l`): `rtl/*.v` 41 files, 10,115; `rtl/npu_v2/*.v` 11 files, 2,366; `asic/tt_submission/src` 7 files, 1,675 (plus an equal copy in `asic/src`); `litex/rtl` 3 files, 264.

### Hierarchy (instance, file under rtl/, lines, parameters used; all FACT)
```
fpga_top_pipeline 158 (CLK_HZ=25M, CACHE_SETS=16)      board top (synth/NeuralRV_DE2_115.qsf:10)
|- altpll (only NEURALRV_USE_ALTPLL)   |- rst_sync 55 (STAGES=3)
`- soc_top_pipeline 960 (IMEM/DMEM_WORDS=8192, ID_WIDTH=4, CACHE_SETS, CACHE_WAYS)
   |- cpu_core_pipeline 887 x2 (HART_ID 0/1): l1_icache 238, l1_dcache 393, branch_predictor 183, control_unit 278,
   |                      imm_gen 88, reg_file 64, alu 90, mul_div_unit 196, csr 186
   |- axi4_imem_slave 184 x2 > imem 53     |- axi4_dmem_slave 235 > data_mem 129
   |- axi4_arbiter 362 x2                  |- axi4_interconnect 617 (generated, 15 slaves)
   |- axi4_dma 509                         |- nrv_clk_gate 41 x3 (NPU, DMA, SEG7)
   |- u_npu: axi4_npu_slave 437 > npu_systolic_array 157, npu_local_ram 86     (default)
   |         nrv_vmm_axi4 108 (N=4, 1 KB + 1 KB)                               (NRV_NPU_V2)
   |- axi4_{gpio 185 > gpio 113, uart 230 > uart 350, timer 262 > timer 89, seg7 173 > seg7_driver 174, pmu 251}_slave
   |- axi4_sdram_bridge 201 > sdram_controller 361 (pins open)   |- usb_controller 372 (register file, no PHY)
   `- stubs: l2_cache_mesi 154, sd_mmc 154, eth_mac 153, spi_qspi 153, mipi_csi2_rx 154
npu_v2: nrv_vmm_axi4 > nrv_axi4_to_axil 183, nrv_vmm_axil 775 > nrv_sram_bw 41 x2, nrv_vmm_core 335 > nrv_vmm_row 225 xN,
        nrv_requant 162, nrv_confidence 150, nrv_icg 42 (NRV_ASIC only).   Cfu (nrv_cfu_top 32) > nrv_vmm_cfu 313 > requant, confidence
TT:     tt_um_neuralrv_vmm 572 > nrv_vmm_core(COUNTERS=0), nrv_requant_mc 195 (or nrv_requant), nrv_confidence(DEC_PIPE=1)
litex:  Cfu (cfu.v 73, RSP_REG=1) > nrv_dot4_core 92;  nrv_dot4_wb 99 > nrv_dot4_core (from litex/nrv_litex.py:44)
```
**Never instantiated:** no design module besides the tops. `sim/axi4_protocol_checker.sv` (127 lines) is instantiated nowhere.
**Instantiated without effect:** `branch_predictor` (lead 5); the five stubs, which share one logic body (diff shows comments only); `sdram_controller` (pins open).
Two modules are named `Cfu`; two different ICG bodies are named `nrv_icg`; a third and fourth ICG are hand-written in `nrv_clk_gate.v:29` and `cpu_core_pipeline.v:865`.

### Duplicates (cmp / md5, FACT)
| Files | Result |
|---|---|
| `asic/src/*.v` against `asic/tt_submission/src/*.v` (7) | byte-identical |
| `nrv_vmm_core, _row, _requant, _confidence` against `rtl/npu_v2` | byte-identical (3 copies of each) |
| `nrv_icg.v` ASIC against `rtl/npu_v2` | different on purpose: library cells under `NRV_ICG_SKY130/GF180` |
| `asic/src/SNAPSHOT_SHA1SUMS.txt:4` | **stale**: lists f2f8... for `nrv_confidence.v`, the file is 3d60... No script checks the copies |
| `axi4_interconnect.v` against its generator | identical (I regenerated it); no suite checks this |

### Lint: `--lint-only -Wall`, no project waivers (FACT)
| Top, macros | UNUSEDSIGNAL | UNUSEDPARAM | PINCONNECTEMPTY | WIDTHTRUNC | other |
|---|---:|---:|---:|---:|---|
| soc_top_pipeline; fpga_top_pipeline (each) | 344 | 10 | 72 | 4 | 0 |
| soc_top, NRV_NPU_V2 | 342 | 10 | 72 | 4 | 0 |
| soc_top, V2 + ASIC + QUARTUS_BRAM | 341 | 10 | 72 | 4 | 0 |
| fpga_top, ALTPLL + QUARTUS_BRAM (own PLL black box) / + V2 + I2C | 344 / 342 | 10 | 72 | 4 | 0 |
| soc_top, SIMULATION + FORMAL | 344 | 10 | 72 | 9 | 5 new, `sdram_controller.v:299,327-330` |
| nrv_vmm_axi4; nrv_vmm_axil (FPGA, ASIC); npu_v2 Cfu; TT wrapper (default, ASIC, BASELINE, REQUANT_FULL) | 0 | 0 | 0 | 0 | 0 |
| litex nrv_dot4_wb / Cfu | 0 / 1 | 0 | 1 / 2 | 0 | 4 WIDTHEXPAND each (`nrv_dot4_core.v:58`), 1 DECLFILENAME |

By file, soc_top default: soc_top 113, usb 29, dma 27, imem_slave 21, five stubs 19 each, cpu_core 17, uart/timer/seg7/gpio slaves 17 each, dmem_slave 14, l1_dcache 7, uart 6, l1_icache 6, sdram 5, mul_div 4, the rest 2 or less.
`branch_predictor` alone: 3 BLKLOOPINIT errors ("unsupported"; the regression skips it, `run_regression.sh:58`).

### Waivers
| Where | Rule | Stated reason / my note |
|---|---|---|
| `scripts/verilator_lint.vlt` | UNUSEDSIGNAL, PINCONNECTEMPTY, UNUSEDPARAM for **all** files; WIDTHTRUNC for `uart.v` | "cosmetic" (`RTL_FIXES.md` C). **Not only cosmetic:** it hides `pc_fetch_next` (`cpu_core_pipeline.v:248`), `NUM_WAYS` in both caches, and RRESP/BRESP ignored in the caches and the DMA |
| `cpu_core_pipeline.v:868`, `nrv_clk_gate.v:31`, `nrv_icg.v:30` (asic :24) | LATCH, COMBDLY | intended clock-gate latch |
| `nrv_vmm_axil.v:163,235` | SYNCASYNCNET | net also enables an ICG |
| `nrv_vmm_axil.v:593,769`, `_core.v:110,237,315`, `_row.v:185,192`, `_requant.v:157`, `_confidence.v:145`, `_cfu.v:308`, `_axi4.v:102`, `tt_um.v:397,566`, `requant_mc.v:190` | UNUSEDSIGNAL | explicit sinks for redundant bits or configuration-dependent nets |
| `nrv_cfu_top.v:11` | DECLFILENAME | name fixed by the CFU flow |

### Coding-risk map (FACT unless marked)
- **Latches:** Yosys finds none in 17 `rtl/` modules, npu_v2 and TT without `NRV_ASIC`. TT with `NRV_ASIC` has 7, all in `nrv_icg`.
- **Case:** two cases without default, both cover every value (`axi4_npu_slave.v:268`, `seg7_driver.v:63`). No full_case / parallel_case.
- **Width truncation:** DMA length keeps 8 of 16/32 bits (`axi4_dma.v`, `active_length[7:0]`; documented 1..255); SDRAM burst count wraps to 0 at 256 beats (`axi4_sdram_bridge.v`); PMU `KEEPALIVE[4:0]`.
- **Signed/unsigned:** arithmetic is in alu, mul_div, npu_systolic_array and npu_v2. I found no mixed-sign error by reading. Not proven.
- **Reset:** 123 async active-low blocks, 38 without reset (RAM, datapath), 3 sync active-high (litex). `nrv_vmm_cfu.v` turns the LiteX sync `reset` into an async reset. `sdram_controller`, `axi4_dma` and `branch_predictor` assign some registers in async-reset blocks without a reset value.
- **Clock edge:** `reg_file.v:59` writes on **negedge clk**: WB to ID is a half-cycle path.
- **Simulation constructs in synthesizable files:** `$display` in `axi4_dma.v` (behind macro) and `fpga_top_pipeline.v:105` (translate_off); `initial` memories in `reg_file`, `nrv_sram_bw`, `nrv_vmm_axil`, `nrv_vmm_cfu`, `imem`, `data_mem` (FPGA only, an ASIC ignores them).
- `default_nettype none` is in no `rtl/*.v` file (0 of 41), but in every npu_v2, asic and litex file. 7 `rtl` files have no `timescale`.

### Macros and who builds them
| Macro | Effect | Built by a test? |
|---|---|---|
| NEURALRV_USE_ALTPLL | PLL in board top | yes, `tb_fpga_top_25MHz_pll` (stub PLL) |
| NEURALRV_QUARTUS_BRAM | 4-lane DMEM | yes, `tb_soc_top_quartus_bram` |
| **both together = the real .qsf build** | | **no test** |
| NRV_BOARD_I2C | open-drain pins | **no script**; `RTL_FIXES.md` F3 claims a manual lint |
| NRV_NPU_V2 | NPU v2 in slot 4 | elaboration, lint, SDK suite |
| NRV_ASIC | ICGs | SoC lint, `pmu_wfi_selftest`, npu_v2 suite, TT cocotb; ASIC + V2 on the SoC: none |
| NRV_ICG_SKY130 / GF180 | library ICG | LibreLane flow only |
| NRV_BASELINE, NRV_REQUANT_FULL | TT variants | by hand only (`asic/test/Makefile`) |
| SIMULATION, FORMAL, NEURALRV_DMA_DEBUG | SDRAM model, DMA asserts, prints | **never defined anywhere**; `-DSYNTHESIS` is passed but no RTL reads it |

## 2. Interfaces and contracts
| Contract | Owner by claim | Copies |
|---|---|---|
| Address decode | `scripts/gen_axi4_interconnect.py` | `docs/MEMORY_MAP.md` ("single source of truth"), `sdk/soc/neuralrv.json`, `sw/hal/soc.h` |
| Peripheral registers | `neuralrv.json` > `neuralrv_regs.h` (sync suite) | hand-written RTL decode, MEMORY_MAP, `soc.h`. Nothing compares the JSON with the RTL |
| NPU v2 registers | `rtl/npu_v2/nrv_vmm_regs.h` | `sdk/include` copy (sync suite), Arduino copies |
| Requantisation, bit-plane rules | `docs/CONTRACTS.md` 1-5 | `nrv_requant.v`, `nrv_requant_mc.v`, `golden.py`, `nrv_golden.py` |
| DMEM image | `elf2hex.py --lanes` > `<hex>.lane0..3` | `data_mem.v`, `flash_jtag.py` |

Mismatches (FACT): `sw/hal/soc.h:16` says DMEM 64 KB and 13 slaves, RTL has 32 KB and 15. `neuralrv.json:948` says USB reads return 0xDEADBEEF, `usb_controller.v` has a register file. PMU `energy_level_o` is open (`soc_top_pipeline.v:860`) and the NPU level input is tied to 0 (`nrv_vmm_axi4.v:99`), so firmware must copy the energy level by hand.

## 3. Build and test commands
| Command | Checks | Tools | run_all_tests | CI |
|---|---|---|---|---|
| `scripts/run_regression.sh` | 3 elaborations, lint with waivers, Yosys `check -assert`, 5 unit benches, 4 firmware runs | iverilog, verilator, yosys, gcc | yes | yes |
| `sim/npu_v2/run_all.sh [--quick]` | lint of 33 configurations, unit benches on 2 simulators | iverilog, verilator, python | yes | yes |
| `sdk/sim/run_all.sh` | programs on the SoC RTL | gcc, verilator | yes | yes (`--quick` skips the NPU v2 programs; a separate CI step runs `run_cookbook.sh`) |
| `litex/sim/tb` (dot4) | 20,000 operations | iverilog | yes | yes |
| `make -C asic/tt_submission/test` | TT slice, cocotb | cocotb, iverilog | **no** | yes, separate job |
| `make -C asic/test [NRV_BASELINE=1]`, `tb_requant_mc.v` | TT variants, requantiser | cocotb, iverilog | no | no |

## 4. What does not exist
No assertion runs in any test (the checker is unused, FORMAL is never defined); no formal setup; no coverage; no lint script for the TT wrapper or `litex/rtl`; no CDC/RDC lint; no check that the three RTL copies match; no bus timeout; no RTL release list except the .qsf.

## 5. Leads for Phase 1
Leads 1-6 were **reproduced by me** with small Icarus tests. The fix and the full effect are not studied.

1. **A load or store is repeated when a DIV/REM stands directly behind it.** `cpu_core_pipeline.v:156,649,675-684`: EX/MEM is held while the divider runs, but `mem_txn_started` clears on completion, so the access starts again. On the SoC, one `sw` + `div`: UART TX sent **5** times, GPIO written **7** times, NPU START ran **5** commands and set overflow; one UART RX read popped **9** times. Dependent pairs are not hit (load-use bubble), MUL is too short. In 7 compiled SDK programs I found 12 load/store + div pairs, all in `nrv_hello`, about 4 of them independent, all of which look like RAM accesses (harmless there). Prove: `sw t,0(uart); div`.
2. **`minstret` counts too much.** Same cause (`:798,819`): the instruction ahead retires every stall cycle. Measured: +34 per DIV, +2 per MUL. `TESTING.md:110` ("about 23 instructions per MAC", instret 12.4 M) and the instruction counts of `soc_smoke` are affected. `mcycle` is not.
3. **A write to any stub hangs the hart for good.** `l2_cache_mesi.v:119` and four copies wait for AWVALID and WVALID together; the interconnect never gives both (`axi4_interconnect.v:241,243`). SoC test: hang at 0x9000_0000 and 0xC000_0000; reads work. MEMORY_MAP says "completes handshakes".
4. **DMA SOFT_RESET blocks the DMA port.** `axi4_dma.v:188`: the reset branch skips the write FSM in the cycle of the B handshake, BVALID stays 1. The next DMA register write hangs the CPU (SoC test; control passes). The bit is offered in `neuralrv_regs.h`; no test or driver uses it.
5. **The branch predictor cannot work.** `pc_fetch_next` is unused and `ifid_pred_*` are constant 0 (`cpu_core_pipeline.v:248,273,289`); training uses the fetch PC, not `update_pc` (`branch_predictor.v:140`). 200-iteration loop: 810 cycles with the parameter at 0 and at 1. `FEATURE_STATUS.md:47` and the header say it can be enabled.
6. **MRET with an interrupt in the same cycle jumps to the old mepc, not to mtvec** (`csr.v:109`): mepc and mcause are overwritten and MIE is cleared, the handler never runs. Shown on `csr.v` alone with MIE=1 before MRET (nested interrupts, RTOS). Not run on the core.
7. **SDRAM read path is broken and never tested.** `resp_last` is set at `sdram_controller.v:310` and never cleared: the second burst shows RLAST on beat 1 (reproduced). RREADY is ignored (`axi4_sdram_bridge.v:109`); the SIMULATION model shifts a word address by 2 again (`:299`).
8. **USB registers are cached.** `l1_dcache.v:125` treats only bit 31 as MMIO; USB is at 0x6000_0000 and answers one beat to a 4-beat refill. Read of offset 0x08 after writing 0xAB returned X. Low impact today (stub).
9. **`CACHE_WAYS` does nothing:** `NUM_WAYS` is unused in both caches, so any sweep over ways is invalid. Verified by lint; whether a paper used it is not checked.
10. **Read and write in the same cycle from two masters mix addresses** in the GPIO, UART and timer slaves (`axi4_gpio_slave.v:106`, `axi4_uart_slave.v:199`, `axi4_timer_slave.v:216`). By reading only. Prove with overlapping AR and AW on one slave.
11. **The board configuration is untested as a whole** (ALTPLL + QUARTUS_BRAM, 25 MHz). I only linted it. Prove: `tb_fpga_top_pipeline` with both macros.
12. **Half-cycle register-file path** (`reg_file.v:59`) may limit Fmax. By reading only. Prove with the Quartus worst-path report.
