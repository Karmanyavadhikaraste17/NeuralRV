# RTL / testbench fixes - Phase 1 audit (Dec 2026)

Every fix below was made because a self-checking test (or lint) showed a real
problem. Behaviour visible to software was kept unless it was itself the bug;
where the software contract changed, it is called out. "orig" line numbers
refer to the baseline commit (`aa2ea9b`).

Regression: `scripts/run_regression.sh` (13 checks, all PASS on 19 Dec 2026).

## A. Functional bugs (would give wrong results on the board)

| # | Where | Bug | Fix | Found by |
|---|---|---|---|---|
| 1 | `npu_systolic_array.v` orig:102,133-136 | Fan-out copy `mac_step_dup` was a *registered copy* of `mac_step`, one cycle late. The MAC used column 0 twice and never column 3: `y = 2*W0*x0 + W1*x1 + W2*x2`. Uniform test data (all weights equal) hid it. | Duplicates now get the same next-state value as `mac_step` | `sim/tb_npu_systolic_array.v` (orig RTL returns 2 instead of 41 on the first vector) |
| 2 | `axi4_npu_slave.v` orig:190 vs 176-180 | Command queue packed `{stream, act[1:0], bias, buf}` but decoded `bias=bit0, act=bits2:1, stream=bit3` -> bias/ReLU flags scrambled | Engine rewritten, one field layout | `tb_axi4_npu_double_buffer` T2 |
| 3 | `axi4_npu_slave.v` orig:190 | CTRL bit 1 `BUF_SEL` (used by `soc.h`/`npu.c`) ignored; the engine alternated buffers itself, so two launches on buffer A computed on stale buffer B | `BUF_SEL` is honoured per command | T2/T3, SoC T4 |
| 4 | `axi4_npu_slave.v` orig:157, 494 | Load FSM filled the array instance of the *opposite* buffer while the compute FSM computed (and asynchronously cleared) the current one | Single in-order engine: load -> compute -> write-back per command, one array instance (half the multipliers) | T1 |
| 5 | `axi4_npu_slave.v` orig:116 (array) + load order | Rows shifted down while loaded 0..3, so output r used RAM row 3-r | Rows loaded 3..0 | T1 |
| 6 | `axi4_npu_slave.v` orig:328,335 | `cmd_enable_sparsity` undeclared -> implicit 1-bit undriven net | Removed (input tied 0; "sparsity" was never implemented) | Verilator `IMPLICIT` |
| 7 | `axi4_npu_slave.v` | AXI bursts unsupported (one B per beat, AWLEN ignored) - the DMA could not write the NPU buffers | INCR bursts on both channels | T5, SoC T9 |
| 8 | `soc_top_pipeline.v` orig:744 | NPU instantiated with the slave's default `DATA_WIDTH = 32`: 32x32-bit multipliers and a 4-words-per-row layout that matched neither `soc.h` nor `npu.c` | `DATA_WIDTH(8)` | SoC T2-T4 |
| 9 | `soc_top_pipeline.v` orig:283 | DMA configuration slave tied off -> `DMA_*` registers at `0x8000_6000` (soc.h) were unreachable (DECERR region) | New interconnect slave S13 at `0x8000_6000` | SoC T5/T8 |
| 10 | `l1_icache.v` orig:188-193 | Refill indexed with the *live* PC: a branch flush/trap during a miss wrote the line into the wrong set with the wrong tag. Observed: after a taken branch `jal main` executed as the previous word, firmware never reached `main` | Latch set/tag/way at miss time | SoC firmware (hung at `park`) |
| 11 | `axi4_interconnect.v` orig:350,425 | `M_AWREADY`/`M_ARREADY` not gated by `wr_active`/`rd_active`: a second address could be "accepted" while the slave's VALID was gated off, and silently dropped | Ready gated; route state reworked | review + regression |
| 12 | `axi4_interconnect.v` orig:131-134 | Error route returned `BVALID=1`/`RVALID=1` permanently and `BRESP=OKAY` | Real DECERR responder (B after WLAST, ARLEN+1 R beats, resp 2'b11) | SoC T8 |
| 13 | `axi4_dma.v` orig:328-331 | AxLEN/AxBURST driven from `active_config`, which falls back to `reg_config` one cycle after a custom-instruction start pulse -> ARLEN = 0xFF | Use the configuration latched at start | `tb_axi4_dma_regs` T4 |
| 14 | `axi4_dma.v` orig:142 | IRQ enable for custom-instruction transfers derived from the 1-cycle start pulse -> `dma_irq` never rose -> `npu.wait` deadlocked unless `DMA_CTRL.IRQ_EN` was set by MMIO | IRQ enable latched at start | `tb_axi4_dma_regs` T4 |
| 15 | `axi4_dma.v` | `$display` on every beat flooded all logs | Behind `+define+NEURALRV_DMA_DEBUG` | - |
| 16 | `axi4_dmem_slave.v` orig:91,210 | Single-port BRAM: a write beat in the cycle the read FSM re-issued its address returned the word at the *write* address | `WREADY` held low in `R_ISSUE`; address mux keyed on the actual write beat | review (DMA read+write overlap) |
| 17 | `soc_top_pipeline.v` / `data_mem.v` | DMEM was never initialised on the FPGA, but `.rodata` and `.data` initialisers are read through DMEM (see MEMORY_MAP §3). The old testbench preloaded DMEM by hand, hiding it | `DMEM_INIT_HEX` parameter (defaults to `FIRMWARE_HEX`), synthesizable `$readmemh` | review |
| 18 | `soc_top_pipeline.v` orig:724 | UART `CLK_FREQ` hard-coded to 12.5 MHz | Follows `CLK_FREQ` / `BAUD_RATE` parameters | `tb_fpga_top_25MHz_pll` |
| 19 | `soc_top_pipeline.v` | `MAIN_AW/AR{LOCK,CACHE,PROT,QOS}` undriven (`z`) into the interconnect; CPU `M_D_BID` input unconnected | Tied to constants / connected | Verilator `UNDRIVEN`, `PINMISSING` |
| 20 | `usb_controller.v` | `M_AWADDR`, `M_WDATA`, `M_WLAST` undriven | Driven to constants (module documented as stub) | Verilator `UNDRIVEN` |
| 21 | `fpga_top_pipeline.v` orig:65-70 | System clock = bit 1 of a counter (fabric-routed derived clock, not on a global network, no PLL) | ALTPLL under `NEURALRV_USE_ALTPLL`, `CLK_HZ` parameter, lock-gated reset; direct CLOCK_50 in simulation | `tb_fpga_top_*` |
| 22 | `cpu_core_pipeline.v` / `csr.v` | No `mhartid` (both harts ran `main`), no readable `mcycle`/`minstret` | CSRs added; `HART_ID` parameter (0/1) | SoC T7 |
| 23 | `cpu_core_pipeline.v` orig:117-122 | `M_I_ARID/ARCACHE/ARPROT/ARQOS` were driven twice: by `assign` constants *and* by `u_icache` output ports (multiple drivers). Yosys refuses to elaborate; vendor tools may silently resolve it | Only the I-cache drives them | `yosys check` / synthesis error |
| 24 | `axi4_dma.v` orig:330,419,435,452 | 256x32 FIFO written inside the async-reset FSM and read combinationally -> 8,192 flip-flops instead of one block RAM (Yosys: 14.3k LUT4 + 8.8k FF for the DMA alone) | Synchronous-write / registered-read RAM; `M_WDATA` = RAM output register, read issued in the same cycles as before (no bus-timing change). Now 1.0k LUT4 + 0.5k FF + 1 RAM | `scripts/yosys_report.py`, regression unchanged |

## B. Testbench bugs

| TB | Problem | Fix |
|---|---|---|
| `tb_axi4_npu_double_buffer.v` | Blocking-assignment AXI driver raced the DUT and waited for a `BVALID` that had already come and gone -> hung at the 1 ms timeout. Output offsets read at 0x1C (that is `bias[2]`), not 0x24. Uniform data. Tolerance `±2` on exact integer results | Rewritten: shared race-free tasks (`sim/axi_master_tasks.vh`), golden model, 200 random tiles, queue/overflow/burst/IRQ checks, prints `TEST PASSED/FAILED` |
| `tb_npu_debug.v` | Same driver; only printed values | Self-checking traced single op |
| `tb_ram_test.v` | Inputs never initialised (`x`), both ports driven to the same address, no checks | Rewritten: both ports, latency, hold, ping-pong independence |
| `tb_axi4_dma_regs.v` | Only register read-back, master side tied off | Adds an AXI memory model: 1-D, 2-D and custom-instruction transfers, IRQ |
| `tb_soc_top_pipeline.v` | Needed an external `program.hex`; PASS only meant "GPIO==0xF"; preloaded DMEM by hierarchical `$readmemh` | Runs `sim/fw/soc_smoke.c` (60 self-checks + measurements), checks mailbox + UART text |
| `debug.do`, `run_npu_double_buffer.do` | Referenced non-existent hierarchy (`u_soc/u_cpu`) and removed signals | Updated |

New: `tb_npu_systolic_array.v`, `tb_fpga_top_pipeline.v`, `altpll_sim_stub.v`, `sim/fw/*`.

## C. Lint waivers (`scripts/verilator_lint.vlt`)

Verilator 5.020 `--lint-only -Wall` is clean for every module with these waivers:

| Rule | Scope | Why it is cosmetic |
|---|---|---|
| `UNUSEDSIGNAL` | all | AXI slaves receive the full AXI4 sideband (LOCK/CACHE/PROT/QOS/SIZE, upper address bits) and simple peripherals ignore most of it by design |
| `PINCONNECTEMPTY` | all | Optional outputs (tied-off ports' READY/VALID, stub IRQs, `npu_swap_pulse`) are intentionally unconnected |
| `UNUSEDPARAM` | all | Interface/compatibility parameters (e.g. SDRAM timing values the simplified controller does not use) |
| `WIDTHTRUNC` | `rtl/uart.v` only | 8-bit FIFO head/tail pointers index an 8-entry array; the pointers are explicitly wrapped at `FIFO_DEPTH-1`, so the high bits are always 0 |

Fixed instead of waived: `IMPLICIT`, `UNDRIVEN`, `PINMISSING`, `CASEINCOMPLETE`
(defaults added in `axi4_dma.v`, `sdram_controller.v`, `csr.v`), `WIDTHEXPAND/TRUNC`
in caches, branch predictor hash, CPU load-byte shift, DMA length, SDRAM refresh
compare, `EOFNEWLINE`.

Not linted stand-alone: `branch_predictor` (Verilator reports `BLKLOOPINIT`
"unsupported" for its reset loop over a 512-entry table; it is linted as part
of `cpu_core_pipeline`). That reset loop also forces the tables into flip-flops
instead of block RAM - see `docs/AREA_REPORT.md`.

## D. Known open issues (not fixed in Phase 1)

* The NPU computes 4 MAC/cycle and needs ~270 CPU cycles of MMIO traffic per
  16-MAC tile; end-to-end it is slower than software (see TIMING_REPORT §4).
* `npu.swap` is decoded but not connected; NPU `irq` is not connected to the CPUs.
* SDRAM pins not brought out; S8-S12 are stubs; USB is stub-level.
* L1 caches and the branch-predictor tables reset their data arrays in a loop,
  so they synthesise to flip-flops rather than M9K block RAM.
* No cache coherence between the two harts; no bus-error trap.
* DMA: `LENGTH` 1..255 and must equal `CONFIG[7:0]`; `STRIDE` (0x14) unused;
  error flags never set.
* Writes to NPU SRAM must be full words (no byte strobes).

## E. Integration round (19 Dec 2026) - every change kept all regressions green

| # | File(s) | Change | Proof |
|---|---|---|---|
| E1 | `csr.v`, `cpu_core_pipeline.v` | **Precise interrupts.** New `irq_window` input: an interrupt is taken only when EX holds a valid, non-stalled instruction (`idex_valid & ~stall_idex_exmem`). Before, an interrupt during a bubble saved a stale `idex_pc` (instruction replayed) or during a stalled load/store/mul-div (instruction completed *and* replayed after `mret`). Was `sdk/sim/rtl_patches/03`; the SDK simulation now uses the repo RTL unmodified. | `sdk/examples/timer_interrupt` (`30 ticks, 0 check errors`), `uart_echo -DUSE_RX_IRQ=1` |
| E2 | `control_unit.v`, `cpu_core_pipeline.v` | **Illegal-instruction trap** (mcause 2, mepc = faulting PC) for unknown major opcodes and 16-bit encodings; FENCE/FENCE.I are explicit no-ops. Sub-encodings (funct3/funct7) are not validated. | `sdk/examples/hw_selftest` |
| E3 | `axi4_timer_slave.v`, `soc_top_pipeline.v` | **NPU and DMA interrupts reach the CPU**: "PLIC-lite" at TIMER+0x100: `IRQ_PENDING` (bit0 UART RX level, bit1 NPU done sticky/W1C, bit2 DMA done level) and `IRQ_ENABLE` (reset 0x1 = UART only, i.e. old behaviour). `ext_irq = |(pending & enable)` drives MEIP of both harts. | `hw_selftest` (NPU and DMA done raise MEIP) |
| E4 | `gpio.v`, `uart.v`, `timer.v`, `seg7_driver.v` + their `axi4_*_slave.v` | **AXI WSTRB honoured** - `sb`/`sh` to GPIO, UART BAUDDIV, mtime/mtimecmp and 7-segment registers modify only the addressed bytes. NPU (legacy) and DMA still need 32-bit writes. | `hw_selftest` (GPIO sb/sh, SEG7 sb, TIMER sb) |
| E5 | `uart.v` | **UART error flags clearable**: write 1 to STATUS bit 7 (OVERRUN) / bit 6 (FRAME_ERR). | `hw_selftest` (forces an overrun, clears it) |
| E6 | `l1_icache.v`, `l1_dcache.v`, `cpu_core_pipeline.v` | **Caches are block-RAM inferable.** Tag and data arrays: one memory per way, synchronous read, no reset (byte-enable writes in the D-cache). `valid`/`lru` stay in flip-flops. Single-cycle hits are kept by reading the arrays with the *next* address (`pc_next` for the I-cache, the next EX/MEM address for the D-cache). A refill ends with one re-read cycle (`RF_WAIT`/`RD_WAIT`); hits are only reported in IDLE. Yosys: SoC flip-flops 24,827 -> 5,393, generic cells 138,579 -> 57,433; I$ depth 12 -> 9, D$ 17 -> 10 levels. Cost: +2 cycles per D-miss, +1 per I-miss (16x16 GEMV 3174 -> 3212 cycles). | `docs/reports/yosys_*_bram_caches.md`, all regressions |
| E7 | `cpu_core_pipeline.v` | D-cache now uses `CACHE_SETS` (was hard-coded to 16). With block RAM a larger cache is nearly free in logic: `CACHE_SETS=256` (8 KB per cache) made the vibration CNN 25 % faster (15.7 M -> 11.8 M cycles). Default left at 16 until Quartus confirms M9K mapping. | experiment in `TESTING.md` |
| E8 | `soc_top_pipeline.v`, `synth/*.qsf` | **NPU v2 build option**: `` `define NRV_NPU_V2 `` instantiates `rtl/npu_v2/nrv_vmm_axi4` in slot 4 instead of `axi4_npu_slave`. Files are listed in the .qsf; the macro line is commented. | `scripts/run_regression.sh` (elaboration + lint with the macro), `sdk/examples/vmm_adaptive_demo` in full-SoC simulation |

Closed from section D: NPU irq connection (E3), cache flip-flops (E6), byte
strobes on the simple peripherals (E4). Still open: branch-predictor tables in
flip-flops (predictor is disabled by default), no bus-error/misaligned trap,
legacy NPU and DMA need full-word writes, no coherence.

## F. Wave 3 (19-20 Dec 2026): low power, sensors, first Quartus compile

| # | File(s) | Change | Proof |
|---|---|---|---|
| F1 | `cpu_core_pipeline.v`, `csr.v`, `l1_icache.v`, `l1_dcache.v` | **WFI implemented** (was decoded as a NOP). WFI in EX with no enabled interrupt pending holds IF/ID and injects bubbles; `sleep_q` (free clock) is set when it retires and cleared by `wake_pending = |(mip & mie)` (new CSR output, ignores `mstatus.MIE` as the spec requires). When MEM/WB, both caches (new `idle` outputs), mul/div and EX are empty the core clock enable drops: FPGA = the stall itself (no gated clock), `` `NRV_ASIC `` = latch-based ICG on `gclk`. Precise wake: the held instruction (WFI+4) enters EX and the interrupt is taken there (mepc = WFI+4); an interrupt already pending with MIE=1 is taken on WFI itself (mepc = WFI, standard). `mcycle`/`minstret` moved to the free-running clock. New ports `halt_req`, `sleeping`, `clk_gated`. | `sdk/examples/pmu_wfi_selftest` T2-T5, T9 (FPGA and `NRV_ASIC` builds: identical cycle counts, ICG suppressed 44,790 edges) |
| F2 | `axi4_pmu_slave.v` (new), `nrv_clk_gate.v` (new), `soc_top_pipeline.v`, `axi4_interconnect.v` (regenerated, 15 slaves), `scripts/gen_axi4_interconnect.py` | **Power-management unit** at 0x8000_5000 (S14, was DECERR): clock enables for NPU / DMA / SEG7 (`nrv_clk_gate`: ICG under `NRV_ASIC`, pass-through on FPGA) and CPU1 (`halt_req`), duty-cycle counters (sleep/active 64-bit, wake-ups, gated cycles, per-block clock-on cycles), ENERGY_LEVEL / POLICY / MARK. Auto-wake: any AXI activity towards a gated block re-enables it for 16 cycles (no bus hang). | `pmu_wfi_selftest` T1, T6-T8 |
| F3 | `fpga_top_pipeline.v` | Optional `` `NRV_BOARD_I2C `` ports `i2c_scl`/`i2c_sda` (open-drain from GPIO16/17, read back on GPIO.IN) for the ADXL345 / INA226 bus; pins in the .qsf (commented, verify against the DE2-115 manual). | Icarus + Verilator lint with the macro |
| F4 | `sdk/startup/crt0.S` (SDK) | Parked harts execute `wfi` in a loop (mie = 0: sleeps forever, clock-gated). | PMU.STATUS shows CPU1 sleeping + gated |
| F5 | `sim/models/*.v` (new), `sdk/sim/tb_sdk.v` | Behavioural I2C slave engine + INA226 (current from CPU0 sleep state, datasheet conversions) + ADXL345 (streams a waveform file) models on GPIO16/17; MISO loopback for soft SPI; `+pmu_report` low-power summary; `NRV_ASIC=1` simulator build. | `sensors_selftest`, `always_on_vibration` |
| F6 | `data_mem.v`, `synth/NeuralRV_DE2_115.qsf` | **Block-RAM inference on Quartus** (found by the first real compile: 262 kbit DMEM became flip-flops, 286,003 FFs / 527,079 LEs, no fit). Under `` `define NEURALRV_QUARTUS_BRAM `` (set in the .qsf) DMEM is four 8-bit lanes `mem_lane0..3`, each a plain write-enable + synchronous-read RAM, initialised from `<INIT_HEX>.lane0..3`. Simulation path unchanged. | `tb_soc_top_quartus_bram` (regression, same smoke test and cycle counts); measured fit 15,186 LEs / 115 M9K |
| F7 | `npu_local_ram.v` | The read was `if (ena) if (we) write else dout <= ram[addr]` (read enable folded into the output register), which Quartus did not map to M9K. Now: unconditional synchronous read + external `rd_*`/`hold_*` registers that keep the last read value: cycle-identical outputs (16x16 GEMV still 4,425 cycles, verified against the old module). | `tb_ram_test`, `tb_axi4_npu_double_buffer`, `tb_soc_top_pipeline` |
| F8 | `scripts/elf2hex.py`, `scripts/build_sim_fw.sh`, `sdk/tools/flash_jtag.py` | `--lanes` writes the DMEM lane files; `flash_jtag.py` writes them next to FIRMWARE_HEX and updates the 8-bit-wide `data_mem` `.hdl.mif` files per byte lane (lane from the RAM name or by matching the old contents; IMEM MIFs stay 32-bit). | `scripts/test_tools.py` |

## G. Review of v0.5.0 (25 Dec 2026): faults that all suites had missed

| # | File(s) | Bug | Fix | Proof |
|---|---|---|---|---|
| G1 | `cpu_core_pipeline.v` (ID/EX register) | The bubble condition listed `trap_take` but not `mret_take`. When MRET was in EX, the instruction behind it, already in ID, moved into EX and **executed**. In every SDK program that word was the first instruction of `__nrv_dinit` (`lui t0, 0x20000`), so **each interrupt destroyed `t0`** in the interrupted code. Most C code survives because GCC rarely keeps `t0` live; code built with `-msave-restore` (libnrv) returned to a wrong address or gave wrong results. | `mret_take` added to the condition. `sdk/startup/crt0.S` also puts two NOPs behind MRET, so programs run correctly on bitstreams built before this fix. | `sdk/tests/irq_stress` without the NOPs (`-DNRV_NO_MRET_PAD`): old RTL 3 of 3 results wrong at every rate, then a restart; new RTL all right with 29 to 2,990 interrupts |
| G2 | `cpu_core_pipeline.v` (MEM stage) | While DIV/REM or MUL held EX, the older instruction in EX/MEM was treated as new in every cycle: stores and loads were repeated on the bus (UART 5, GPIO 7, timer and NPU START 9 times), `npu.start` ran 4 times, `minstret` grew by 34 per DIV. | `exmem_retired`: the instruction stays for forwarding only. | `sim/soc_directed` access_div, minstret; `sim/cpu_random` |
| G3 | `csr.v`, `cpu_core_pipeline.v` | Interrupt taken on MRET (needs MIE = 1 there) went to `mepc` and was lost; EBREAK gave cause 11; MRET did not count in `minstret`. | Trap target has priority; cause 3; MRET retires. | `sim/soc_directed` irq_on_mret, trap_causes |
| G4 | `cpu_core_pipeline.v`, `axi4_dma.v` | `npu.wait` stalled in ID: no interrupt was taken, and without a DMA it never ended. A second `npu.start; npu.wait` saw the DONE of the first. | It repeats itself in EX while the DMA is busy (new signal `dma_busy`), with or without IRQ_EN: libnrv starts transfers without it. | `sim/soc_directed` npu_wait |
| G5 | `axi4_arbiter.v` | The grant followed the priorities in every cycle, so an address could be withdrawn before READY (AXI4 A3.2.1). Timer, UART and PMU had latched it and never answered: **the hart hung for ever** when it met the start of a DMA row. | The owner is kept until READY. | `sim/soc_directed` access_during_dma (10 accesses at 41 distances each); `sdk/tests/irq_stress` |
| G6 | five placeholder slaves | BVALID needed AWVALID and WVALID together, which never happens: a store hung the core. | Address and data are collected, then answered. | `sim/soc_directed` stub_store |
| G7 | `axi4_dma.v`, `axi4_interconnect.v` | LENGTH different from CONFIG[7:0], bursts to register slaves, or SOFT_RESET blocked the bus. | Burst length = LENGTH; DECERR for such bursts; error flags; reset inside the normal state machine. | `sim/soc_directed` dma_config |

Not affected: the LiteX/VexRiscv builds and the ASIC slice (no CPU). **Affected: every Quartus bitstream compiled before this
round.** No published result was wrong because of these faults: no published program contains the patterns. Cycle counts moved by a
few percent, and every instruction count taken from `minstret` before is too high.

Not edited (engineer A's area), reported: `rtl/npu_v2/nrv_sram_bw.v` uses the same
"wide array + byte-slice writes in a loop" style as the old `data_mem.v`, but as a simple
dual-port RAM, which Quartus supports with byte enables; run 3 shows +6 M9K, so WMEM/XMEM
most likely inferred - confirm in the fitter RAM summary. `nrv_vmm_axil` per-channel tables
keep a reset and become flip-flops; `MAXOUT = 2N` is recommended for FPGA builds.
