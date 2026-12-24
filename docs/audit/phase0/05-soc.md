# Phase 0 map 05: SoC integration (tree `audit/full-review`, v0.5.0 + a090c93 + b94bd60)

Marks: **FACT** = read in code or seen in a simulation I ran; **CLAIM** = only a document says it; **INFERENCE** = reasoned.
Directed tests (Icarus, unmodified RTL, full `soc_top_pipeline`) are in `/tmp/p0/05/soc` and `/tmp/p0/05/drv`. Nothing here was measured on a board.

## 1. What exists

### 1.1 Own SoC (`rtl/soc_top_pipeline.v`, board wrapper `rtl/fpga_top_pipeline.v`) - FACT
```
CLOCK_50 -> ALTPLL (or direct) -> clk_sys;  KEY0 & pll_locked -> rst_sync (3 FF) -> rst_n
 u_cpu0 I$ -> u_imem0 (32 KB)            u_cpu1 I$ -> u_imem1 (32 KB, same image)
 u_cpu0 D$ (M0) --+                      npu.start sideband (both harts, OR) --> u_dma
 u_cpu1 D$ (M1) --+-> u_cpu_arbiter -> M0 -+
 u_dma ------------------------------> M1 -+-> u_main_arbiter -> u_interconnect (1 -> 15) -> S0..S14
 u_usb (descriptor fetch only) ------> M3 -+     (M2 tied off in both arbiters)
```
Both arbiters are **fixed priority M3 > M2 > M1 > M0** (`axi4_arbiter.v:204,294`): hart 1 beats hart 0, the DMA beats both harts.
One outstanding write plus one outstanding read, independent of each other (`axi4_interconnect.v:168-210`).

### 1.2 Address map read from `axi4_interconnect.v:141-160`, all 2^20 4 KB pages evaluated by script - FACT: 0 overlaps
| Range | Slave | Decoded inside the slave -> alias period |
|---|---|---|
| 0000_0000-3FFF_FFFF | S0 DMEM | `addr[14:2]` -> 32 KB real, repeats every 32 KB (`data_mem.v:110`) |
| 4000_0000-5FFF_FFFF | S7 SDRAM bridge | `addr[26:2]` = 128 MB, repeats 4 times (`axi4_sdram_bridge.v:84`); no pins |
| 6000_0000-6000_0FFF | S6 USB stub | `addr[7:0]` -> 256 B |
| 8000_0000 / 8000_1000 | S1 GPIO / S2 UART | `addr[3:0]` -> 16 B each |
| 8000_2000 | S3 timer + interrupt block | `addr[3:2]` plus `addr[8]` -> 16 B images; bit 8 selects the interrupt block |
| 8000_3000 | S4 NPU (legacy, or v2 with `NRV_NPU_V2`) | `addr[11:2]` |
| 8000_4000 / 8000_5000 / 8000_6000 | S5 7-seg / S14 PMU / S13 DMA | 32 B / 256 B / 256 B |
| 9000_0000-9FFF_FFFF, A000_0xxx, B000_0xxx, C000_0xxx, D000_0xxx | S8..S12 stubs | same module text apart from name, reads `DEADBEEF` |
| everything else (6000_1000-7FFF_FFFF, 8000_7000-8FFF_FFFF, ...) | DECERR | the CPU ignores RRESP/BRESP; load returns 0 |

Cacheable = address bit 31 is 0 (`l1_dcache.v:125`). So DMEM and SDRAM **and the USB registers** are cached.

### 1.3 Map compared with the other definitions
| Definition | Result (FACT) |
|---|---|
| `docs/MEMORY_MAP.md` §1 | all 15 base/end pairs equal the decoder. Wrong text: "STUB: completes handshakes" (false for writes, lead 2); S6 "registers only" (3 of 4 words unreadable by the CPU, lead 6); §3 end: says `sw/link.ld` declares 64 KB, but that file is now an `INCLUDE` of `sdk/ld/neuralrv.ld` |
| `sdk/soc/neuralrv.json`, `neuralrv_regs.h`, `.svd` | bases equal; `L2STUB` size 0x1000 vs 256 MB decoded. Header line 6 "All peripherals ignore AXI byte strobes" contradicts GPIO/UART/timer/7-seg RTL and the JSON's own comment |
| `sw/hal/soc.h` (legacy) | says "13-slave"; DMEM 64 KB (real 32 KB); SDRAM 256 MB (decoded 512 MB, unusable); no PMU, no interrupt block (+0x100/+0x104), no DMA SRC_STRIDE/DST_STRIDE/ROW_COUNT, `NPU_CTRL` ACT is 2 bits but only EN_RELU given, `UART_STATUS` "read only" (it is W1C), `DMA_STRIDE` described as working (unused). Has no `CLK_HZ`, although `fpga_top_pipeline.v:21` and `BOARD_STEPS_QUARTUS.md` §4 say so |
| `docs/ARCHITECTURE_REFERENCE.md:99-137` | 13 slaves, S13/S14 missing, UART irq "to cpu0 only" (it goes through the aggregator to both harts), "256MB SDRAM", "USB 2.0 host" |
| `docs/FEATURE_STATUS.md:29`, `RTL_FIXES.md` §D | "14 slaves"; "NPU irq is not connected to the CPUs" (it is, since E3) |
| `soc_top_pipeline.v` comments | :561 "fair round-robin" (fixed priority), :770 "16550-compatible" (it is not), :185 DMA "tied off" (it is connected) |

Three files each call themselves the single source of truth: `scripts/gen_axi4_interconnect.py` + `MEMORY_MAP.md`, and `sdk/soc/neuralrv.json`. No test compares the JSON with the decoder.

### 1.4 Clocks and crossings - FACT
| Clock | Where | Notes |
|---|---|---|
| `clk_50mhz` | PLL input only | with the PLL no fabric register uses it |
| `clk_sys` (`CLK_HZ`, .qsf 25 MHz) | all SoC registers | `reg_file.v:59` writes on **negedge**: half-cycle paths |
| `clk_npu`, `clk_dma`, `clk_seg7`, core `gclk` | FPGA: equal to `clk`. `NRV_ASIC`: latch+AND gate (`nrv_clk_gate.v`, `cpu_core_pipeline.v:865`) | same source, enable depends combinationally on AXI VALID (`axi4_pmu_slave.v:190`) |

Asynchronous inputs: `uart_rxd` 2 FF (`uart.v:242`), `sensor_in` and I2C pads 2 FF (`gpio.v:85`), KEY0 AND `pll_locked` -> `rst_sync` 3 FF. **No other crossing exists** (single clock domain). No synchroniser attributes on these flops, and `.sdc:33` cuts every path into `sync_chain[*]`, including flop to flop.

### 1.5 Reset and boot - FACT
* Asynchronous assert, synchronous release after 3 `clk_sys` edges; one release for everything, no order. PLL `areset` tied 0. No debounce in the RTL.
* Not reset: IMEM, DMEM, cache tag/data arrays (valid bits are), UART FIFO bytes, DMA FIFO. DMEM is loaded only at FPGA configuration, so KEY0 does not restore it.
* Reset -> PC 0 -> SDK `crt0.S`: hart != 0 parks in `wfi` with `mie = 0` -> gp/sp/tp/mtvec -> `__nrv_dinit` (generated code writes `.rodata/.data` into DMEM) -> clear `.bss` -> constructors -> `main` -> `exit`. The smoke firmware instead relies on DMEM being preloaded with the same image (`DMEM_INIT_HEX`; on Quartus `program.hex.lane0..3`).
* `sw/bootloader`: by its own header, a loaded image cannot run (fetch reaches only private IMEM). There is no way to load new code without JTAG or a recompile.

### 1.6 Interrupts - FACT
| Source | Path | Kind | Cleared by |
|---|---|---|---|
| mtime >= mtimecmp | MTIP of **both** harts, **one** shared `mtimecmp` | level | write mtimecmp |
| UART RX not empty | IRQ_PENDING.b0 -> MEIP (enabled at reset) | level | read RXDATA |
| NPU done | IRQ_PENDING.b1; set wins over clear (`axi4_timer_slave.v:230`) | legacy: pulse latched. v2: level latched, so clear DONE in the VMM first | W1C at +0x100 |
| DMA done | IRQ_PENDING.b2, and `npu_irq` of both harts for `npu.wait` | level, sticky DONE | W1C in DMA STATUS |
| USB, SD, ETH, SPI, MIPI, L2 | declared in the top, connected to nothing | - | - |

No claim register, no priorities, no per-hart enables. MEIP beats MTIP (`csr.v:139`). Wake from WFI = `mip & mie`.

### 1.7 DE2-115 pins
67 locations in `synth/NeuralRV_DE2_115.qsf`, no duplicates. I compared all 67, plus the two commented I2C pins AB22/AC15, with the DE2-115 user manual tables (cl.cam.ac.uk copy, automatic text extraction): **0 mismatches**. The "VERIFY" notes in the .qsf and `TESTING.md:141` can be closed after one human look at the PDF. No pin has been tested on a board.
**No active `IO_STANDARD` line exists**, so Quartus uses its default. `NeuralRV_ArtyA7.xdc` calls itself an untested template.

### 1.8 LiteX `nrv_soc` (`litex/nrv_soc.py`) - FACT
VexRiscv full+cfu, ROM 0x0 (128 KB), SRAM 0x1000_0000 (8 KB), SDRAM 0x4000_0000 (64 MB), VMM 0x8400_0000 (16 KB), CSR 0xF000_0000 (`sdk/targets/litex/boards/de2_115/generated/mem.h`). IRQ: uart 0, timer0 1, vmm 2, gpio 3. Clocks: `sys` 50 MHz and `sys_ps` (+90 degrees, SDRAM pin). The register map shares nothing with the own SoC; the SDK hides this. I2C is GPIO 16/17 on the own SoC and pads 0/1 on LiteX.

### 1.9 Connected but unused
S8..S12 stubs, USB master and slave, SDRAM bridge + controller (outputs open; **no SDRAM clock output exists**), M2 of both arbiters, `npu_swap_pulse`, `energy_level_o`, `mark_o`, GPIO out 4..31 (16/17 only with `NRV_BOARD_I2C`), DMA STRIDE, DMA error flags, 6 stub irqs.

## 2. Interfaces and contracts
| Contract | Owner | Duplicated in |
|---|---|---|
| Address map | `gen_axi4_interconnect.py` SLAVES (output identical to the committed `.v`, checked) | MEMORY_MAP.md, neuralrv.json, soc.h, 2 comment blocks, ARCHITECTURE_REFERENCE, Arduino SDK copy |
| Register bits | RTL | neuralrv.json (generates .h/.svd/REGISTERS.md), soc.h, `nrv_irq.h` (hard-coded 0x80002100/104) |
| CLK_HZ | .qsf `set_parameter` | `sdk/Makefile`, `nrv_config.h`, `sw/hal/timer.h`; no run-time check (no clock ID register) |
| `npu.start` cfg, `npu.wait` = dma_irq | cpu_core / axi4_dma | `nrv_dma.h` |
| Peripheral slaves accept single-beat accesses only (LEN ignored) | not written down | assumed by D$ and DMA |

## 3. Build and test commands
| Command | Checks | Tools | run_all_tests | CI |
|---|---|---|---|---|
| `scripts/run_regression.sh` | elaboration x3, lint, yosys check, 5 unit TBs, smoke firmware on SoC and board top (50 MHz, PLL stub, BRAM lanes) | iverilog, verilator, yosys, riscv gcc | yes | yes |
| `sdk/sim/run_all.sh` | SDK programs on the SoC, incl. `pmu_wfi_selftest` with `NRV_ASIC=1`, `hw_selftest` (irqs) | riscv gcc, verilator or iverilog | yes | yes |
| `sdk/sim/run_example.sh <hex> <cycles>` | one program | same | indirectly | indirectly |
| `python3 sdk/soc/gen_regs.py --check` | header/SVD in sync with JSON (not with RTL) | python3 | yes (sync) | yes |
| `python3 scripts/gen_axi4_interconnect.py /tmp/x.v` + `cmp` | interconnect in sync with its table | python3 | **no** | **no** |
| `litex/run_tests.sh` | LiteX builds, sim, board project generation | litex, verilator | yes, if installed | skipped (LiteX not installed there) |
| Quartus flow (`docs/BOARD_STEPS_QUARTUS.md`) | fit and timing | Quartus 24.1 | no | no |

## 4. What does not exist
Bus monitor in any test (`sim/axi4_protocol_checker.sv` is instantiated nowhere); interconnect or arbiter unit test; test with both harts active; test of DMA traffic mixed with peripheral reads as a goal; write to any stub in a test; bus timeout, watchdog, bus-error trap; MSIP/inter-processor interrupt; per-hart mtimecmp; PLIC; GPIO interrupt; hardware SPI/I2C in the own SoC; SDRAM pins and clock; software reset or reset-cause register; per-domain reset; CDC/RDC check; I/O delay constraints; SDC for `NRV_BOARD_I2C` pads; SDC for the SoC as ASIC; boot ROM; chip/version/clock ID register (the PMU ID is only for the PMU).

## 5. Leads for Phase 1 (1 to 7 reproduced in simulation by directed tests, cause read in code; 8 to 12 as marked)
1. **CPU hangs for ever when it reads UART, timer or PMU while the DMA runs.** `axi4_arbiter.v:204-209,294-299` lets the grant change while VALID is high and READY is low (breaks AXI4 A3.2.1 stability); `axi4_timer_slave.v:185`, `axi4_uart_slave.v:171`, `axi4_pmu_slave.v:232` latch the address one cycle before READY, so the slave waits for a master that was pre-empted. Seen: hart 0 polling `mtime`, UART STATUS or PMU.CLK_EN during its own DMA hangs (`t6.S`, `t6u.S`, `t6p.S`); polling GPIO or DMA STATUS does not (`t6g.S`, `t6d.S`). The SDK's own `sdk/drivers/dma.c` polls `mtime`: `nrv_dma_copy2d` hung for **2 of 42** shapes tried (2x16, 3x3). Two harts writing PMU and timer hang too (`t7.S`).
2. **A store to any stub (S8..S12) hangs the hart and blocks the write channel for every master.** `l2_cache_mesi.v:119` needs AWVALID and WVALID together, but the interconnect opens W only after AW (`axi4_interconnect.v:241-243`). Seen for 0x9000_0000, 0xA000_0000, 0xC000_0000 (`t1.S`); an unmapped address does not hang. Test T8 only reads stubs.
3. **DMA burst to a peripheral breaks the bus.** Slaves ignore AWLEN. LENGTH=4 FIXED into UART TX: whole bus hung. LENGTH=2: DMA reports DONE, but the next CPU byte is replaced by the stale second beat and stays one behind (`t3.S`). `CONFIG.b8` (write FIXED) exists for exactly this use.
4. **`npu.wait` does not wait on the second transfer.** DONE is sticky and clears two cycles after `npu.start` (`axi4_dma.v:208`), `npu.wait` tests the old level (`cpu_core_pipeline.v:364`). Seen: STATUS = BUSY right after `npu.wait` (`t4.S`).
5. **Read returns another register's value if a write hits the same slave in the same cycle.** Shared address mux: `axi4_uart_slave.v:199`, `axi4_timer_slave.v:216`, `axi4_gpio_slave.v:106`, `axi4_seg7_slave.v:101` (7-seg not run). Two harts: GPIO.DIR 93 and MTIMECMP_HI 94 wrong of 1,500 reads, UART STATUS 83 of 1,000 (`t2.S`, `t2u.S`). Needs two masters. A read of RXDATA would lose the pop (not run).
6. **USB registers are cached**, and the slave answers a 4-beat refill with one beat: words 1..3 of each line return uninitialised cache data (`t1.S`, mail[0], mail[1] = X). Same cause means polling USBSTS can never see a change (inference).
7. **DMA soft reset is ignored while BUSY** (`axi4_dma.v:239`), so only KEY0 recovers from 3. Seen: SOFT_RESET during a 200-word copy leaves STATUS = BUSY and LENGTH unchanged (`t10.S`).
8. **Enabling the I2C pins may not fit.** The manual puts GPIO[0..1] and HEX4..HEX7 on JP6-selected VCCIO4. The .qsf comments set 3.3 V for I2C only, HEX4..7 keep the default (2.5 V, from memory); `litex/boards/de2_115_nrv.py:56-69` mixes 2.5 V and 3.3 V explicitly, and `litex/README.md:80` lists the error as troubleshooting. This is on the path of every board energy number (`ENERGY_METHOD.md:79`). Prove: one Quartus fitter run.
9. **`npu.start` while the DMA is busy is dropped silently**, and with both harts starting in the same cycle hart 1's request is lost (`soc_top_pipeline.v:291-294`, `axi4_dma.v:402`). Read, not run.
10. **Shared `mtimecmp` and MEIP for two harts, no MSIP**: dual-hart software cannot have its own tick or wake the other hart (Privileged spec, machine timer: one mtimecmp per hart). Read, design gap.
11. **Half-cycle clock-enable path in the ASIC build**: AXI VALID -> `blk_clk_en` -> latch, with no SoC-level ASIC constraints anywhere. Inference; prove with STA on `soc_top_pipeline` + `NRV_ASIC`.
12. **Map drift is not tested** (1.3): JSON against decoder and `gen_axi4_interconnect.py` against the committed file are unchecked in CI. Today both agree except the L2STUB size.
