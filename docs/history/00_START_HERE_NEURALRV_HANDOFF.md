# NeuralRV (`riscv_soc`) - Start-Here Handoff

## 0. Current state - 19 Dec 2026 (read this first; everything below section 0 is the original dossier, kept for history)

**One command to check everything:** `./run_all_tests.sh` -> results in
[`TESTING.md`](TESTING.md). **Folder guide + Windows/Quartus steps:** top of
[`README.md`](README.md) ("Start here").

What the project is now:
* **Hardware (`rtl/`)** - dual-hart 5-stage RV32IM_Zicsr SoC on AXI4 with precise
  interrupts, illegal-instruction trap, block-RAM L1 caches, byte-strobe-aware
  peripherals, a small external-interrupt block (UART/NPU/DMA -> MEIP), DMA,
  legacy 4x4 INT8 NPU, and - behind `` `define NRV_NPU_V2 `` - the
  **confidence/energy-adaptive VMM** (`rtl/npu_v2/`): W4A8 cheap pass, hardware
  top-1/top-2 margin, automatic W8A8 escalation limited by an energy budget,
  zero-skip with operand isolation, activity counters.
* **Software** - `sdk/` (Arduino/ESP32-style C SDK: startup, linker script,
  drivers, printf, interrupts, 11 examples, `make APP=... sim|flash-jtag`),
  `arduino/` board package, `compiler/` (`nrvc`: ONNX -> bit-exact INT8 C +
  numpy golden model), `models/` (trained DHT anomaly MLP, bearing-fault CNN
  with early exit, KWS), `sw/nrv_nn` kernels.
* **Platforms** - own core (this RTL, DE2-115 via Quartus), VexRiscv + LiteX
  with the same INT8 datapath as a CFU (`litex/`), ASIC flow (`asic/`).
* **Proven in simulation (full SoC, C firmware):** all SDK examples, Arduino
  sketches, the DHT model bit-exact on CPU and legacy NPU, the vibration CNN
  bit-exact with early exit, the NPU v2 exit layer with escalation.
* **Not yet measured:** anything needing Quartus or a board (LEs, M9K mapping
  of the new caches, Fmax, power). `docs/BOARD_STEPS_QUARTUS.md` lists the steps.

Key honest numbers (details in `TESTING.md`, `docs/TIMING_REPORT.md`):
* 16x16 INT8 GEMV: software 3,212 cycles, legacy NPU 4,425 cycles (0.73x) - the
  legacy NPU is MMIO-bound.
* DHT MLP: 10.4 k cycles/inference on the CPU, 30.9 k through the legacy NPU.
* Vibration CNN (487 k MAC): 15.3 M cycles full, 5.6 M when the early exit fires
  (CPU); a 8 KB D-cache (`CACHE_SETS=256`) cuts the full run by 25 %.
* NPU v2 exit layer (4 classes, K=16): ~32 accelerator cycles per W4A8 pass,
  ~71 with W8A8 escalation, vs ~996 CPU cycles for the W8A8 layer in C.
* Yosys: SoC 57 k generic cells / 5.4 k flip-flops after the cache rewrite
  (was 139 k / 24.8 k).

Open items, in priority order: Quartus compile + M9K/Fmax check; route more
DE2-115 I/O (switches, LEDR, a GPIO header pin for the DHT11); a fetch path from
DMEM/SDRAM so the UART bootloader can run programs; faster `nrv_nn` kernels
(about 23 instructions per MAC today) and DMA-fed NPU tiles; misaligned/bus-error
traps; riscv-arch-test compliance run.

Stale files from the original bundle were moved to `legacy/` (interconnect
generator, hex helper, slide-deck builder).

---

# Original dossier (as received, Dec 2026 - historical)


> **Purpose of this bundle:** This ZIP contains the complete, clean, active source tree of the **NeuralRV** project (RTL Verilog, Bare-Metal C/Assembly firmware, HAL drivers, ONNX/PyTorch INT8 AOT compiler, ModelSim/Questa testbenches, FPGA synthesis summaries/constraints, architecture docs, and IEEE case study), paired with this master guide so another LLM can immediately understand **what NeuralRV is, everything it currently has, its exact technical state/limitations, and help draft the future roadmap of this idea**.

> **Update - Dec 2026 Phase-1 audit (read this first).** Several statements
> below describe the bundle *as received*. Current truth lives in `README.md`
> ("Status as of Dec 2026"), `docs/MEMORY_MAP.md`, `docs/RTL_FIXES.md`,
> `docs/TIMING_REPORT.md`, `docs/AREA_REPORT.md` and
> `docs/BOARD_STEPS_QUARTUS.md`. In short: NPU is 4x4 INT8 (4 MAC/cycle), the
> SoC instantiated it with 32-bit data (fixed), the NPU control had several
> functional bugs (rewritten, now bit-exact), the I-cache had a refill bug, the
> DMA register port was unreachable (now S13 @ 0x8000_6000), DMEM was not
> initialised on the FPGA (fixed), the clock is now an ALTPLL with an .sdc,
> the .qsf lists the real files, and the old fit/STA summaries in `synth/`
> belong to an older top level. Regression: `scripts/run_regression.sh`.
> Measured: 16x16 INT8 GEMV is 0.73x of plain RV32IM through the NPU today.

---

## 1. High-Level Identity: What is NeuralRV?

**NeuralRV** is a full-stack, from-scratch heterogeneous **Edge AI System-on-Chip (SoC)** written in Verilog RTL and bare-metal C/Python. It pairs a **dual-core 5-stage pipelined RISC-V (`RV32IM_Zicsr`) processor** with a **tightly coupled INT8 Systolic Array Neural Processing Unit (NPU)**, a **2D stride-capable AXI4 Burst DMA**, a **13-slave AXI4 crossbar interconnect**, a **UART BootROM**, and a **PyTorch/ONNX-to-C INT8 Ahead-of-Time (AOT) Compiler**.

The overarching research & engineering thesis (explored in `IEEE_Case_Study_Edge_AI_Quantized_GEMM.md`) is overcoming the **Von Neumann Memory Wall** for quantized Edge AI inference: moving from scalar software GEMM loops to spatially reused systolic acceleration fed by decoupled burst DMA and ping-pong SRAM buffers.

---

## 2. Repository Map (What Is Inside This ZIP)

Heavy/regenerable artifacts (`gcc.zip` ~454 MB, `work/`, `synth/db/`, `synth/incremental_db/`, `.sof` bitstreams, `.vcd`/`.wlf` waveform dumps, `.elf`/`.bin` binaries, `temp_vexriscv/`, `.agents/`, and obsolete `archive/`) have been excluded so the bundle stays clean and LLM-upload friendly.

```text
NeuralRV_LLM_Context_Bundle.zip
├── 00_START_HERE_NEURALRV_HANDOFF.md   <-- This master dossier
├── README.md                           <-- Project overview & quickstart
├── NEURALRV_ULTIMATE_GUIDE_AND_HISTORY.md <-- 4-phase engineering & bug history
├── ORIGINAL_REQUEST.md                 <-- Recent cleanup/docs/branching spec
├── TEST_READY.md                       <-- 4-tier automated verification spec
├── IEEE_Case_Study_Edge_AI_Quantized_GEMM.md <-- Full technical research paper
├── neuralrv_compiler.py                <-- ONNX -> INT8 -> static SDRAM -> C compiler
├── generate_interconnect.py            <-- (moved to legacy/ 19 Dec 2026)
├── generate_hex.py                     <-- (moved to legacy/)
├── build_deck.py                       <-- (moved to legacy/)
├── docs/
│   ├── ARCHITECTURE_DIAGRAM.md         <-- Block & datapath diagrams
│   └── ARCHITECTURE_REFERENCE.md       <-- Wire-by-wire layer-by-layer reference
├── rtl/                                <-- All 39 active Verilog RTL modules
├── sw/                                 <-- Bare-metal C/ASM firmware, HAL, PyTorch plugin
│   ├── bootloader/                     <-- boot.s + boot_main.c (UART 0xDEADBEEF loader)
│   ├── hal/                            <-- soc.h, uart, npu, dht, gpio, timer, seg7
│   ├── main.c, compiled_model.c        <-- Edge AI DHT11 anomaly detection demo
│   ├── npu_driver.c, npu_driver.h      <-- Tiled NPU + custom opcode + DMA driver
│   ├── neuralrv_pytorch.py             <-- `model.to('neuralrv')` PyTorch interceptor
│   ├── anomaly_model.py, gen_onnx.py, pytorch_example.py
│   ├── crt0.s, link.ld, Makefile
├── sim/                                <-- SystemVerilog AXI4 checker, Verilog TBs, .do scripts
├── synth/                              <-- DE2-115 Quartus QPF/QSF/summaries & ArtyA7 XDC
└── tools/
    ├── flash_uart.py                   <-- Host UART firmware uploader
    └── verify_requirements.py          <-- 4-tier automated verification runner
```

---

## 3. Hardware Architecture Deep Dive (`rtl/`)

### A. Top-Level & FPGA Wrappers
- `fpga_top_pipeline.v`: Physical FPGA wrapper. Takes `clk_50mhz`, divides by 4 via a 2-bit counter to `12.5 MHz` (`clk_sys`) for clean timing closure, uses two 3-stage `rst_sync` reset synchronizers, and maps `led[3:0]`, `sensor_in`, `uart_txd/rxd`, and `HEX0..HEX7`.
- `soc_top_pipeline.v`: Master SoC motherboard integrating 2 CPU cores, private IMEMs, 2-level AXI4 arbiters, 13-slave crossbar, DMA, NPU, and peripherals.

### B. Dual-Core Pipelined RISC-V CPU (`cpu_core_pipeline.v` + submodules)
- **ISA**: `RV32IM_Zicsr` (5 stages: IF, ID, EX, MEM, WB).
- **Modules**: `alu.v`, `control_unit.v`, `reg_file.v`, `imm_gen.v`, `branch_predictor.v`, `mul_div_unit.v`, `csr.v`, `l1_icache.v`, `l1_dcache.v`.
- **Dual-Core Setup**: `u_cpu0` and `u_cpu1` each have private read-only instruction buses (`u_imem0`, `u_imem1`) to avoid instruction-fetch contention, and share data/MMIO access through `u_cpu_arbiter` (Priority: `CPU1 > CPU0`).
- **Pipeline Features**: Data forwarding, load-use hazard stalls, `ENABLE_BRANCH_PREDICTOR` parameter (BTB/BHT implemented, defaulted to `1'b0` deterministic not-taken for FPGA timing margin), 64-bit `cycle_count` & `instr_count` counters, machine-mode interrupts (`ext_irq`, `tmr_irq`, `npu_irq`).
- **Caches**: 2-way set-associative L1 I-Cache & D-Cache (`CACHE_SETS=16`, `CACHE_WAYS=2` default; `CACHE_SETS=2` used on Cyclone IV DE2-115).
- **Custom Coprocessor Instructions**: Custom opcode (`0x0000000B`) + sideband wires (`npu_start_pulse`, `custom_dma_src/dst/cfg`) and pipeline-safe `npu_wait_stall` / bubble injection.

### C. NPU Systolic Array & 2D DMA (`npu_systolic_array.v`, `axi4_npu_slave.v`, `npu_local_ram.v`, `axi4_dma.v`)
- **Systolic Array (`npu_systolic_array.v`)**:
  - Weight-stationary INT8 MAC array with INT32 accumulators, optional 32-bit bias add, hardware activation unit (`00=Pass`, `01=ReLU`, `10=Leaky ReLU`, `11=Sigmoid` approx), and dynamic zero-skipping sparsity (`enable_sparsity`).
  - Supports `PIPELINE_INTERVAL` fanout-duplication parameter for physical synthesis.
- **NPU Slave (`axi4_npu_slave.v`)**:
  - Asymmetric ping-pong double buffering over 2 KB dual-port SRAM (`npu_local_ram.v`: Buffer A & Buffer B, 1 KB each) so DMA/CPU can load the next tile while the array computes the current tile.
  - 4-entry command queue, performance counters, and IRQ output.
- **2D Burst DMA (`axi4_dma.v`)**:
  - AXI4 Master + Slave configuration interface, 256-word internal FIFO, 2D stride stepping for tensor sub-windows, interrupt generation, and direct hardware start override from CPU0 EX stage.

### D. Bus Infrastructure & 13-Slave AXI4 Memory Map
- **Arbitration**: Level-1 `u_cpu_arbiter` (CPU0 vs CPU1) → Level-2 `u_main_arbiter` (Priority: `USB(M3) > DMA(M1) > CPU(M0)`).
- **Crossbar (`axi4_interconnect.v`)** physical address decoding:
  - **S0** (`0x0000_0000 - 0x3FFF_FFFF`): On-chip DMEM (`axi4_dmem_slave.v` / `data_mem.v`)
  - **S7** (`0x4000_0000 - 0x5FFF_FFFF`): External SDRAM (`axi4_sdram_bridge.v`, `sdram_controller.v`)
  - **S6** (`0x6000_0000 - 0x6000_0FFF`): USB 2.0 Host (`usb_controller.v`)
  - **S1** (`0x8000_0000 - 0x8000_0FFF`): GPIO (`axi4_gpio_slave.v`, `gpio.v`)
  - **S2** (`0x8000_1000 - 0x8000_1FFF`): UART 115200 baud (`axi4_uart_slave.v`, `uart.v`)
  - **S3** (`0x8000_2000 - 0x8000_2FFF`): RISC-V MTIME/MTIMECMP Timer (`axi4_timer_slave.v`, `timer.v`)
  - **S4** (`0x8000_3000 - 0x8000_3FFF`): NPU Accelerator (`axi4_npu_slave.v`)
  - **S5** (`0x8000_4000 - 0x8000_4FFF`): 8-digit 7-Segment Display (`axi4_seg7_slave.v`, `seg7_driver.v`)
  - **S8** (`0x9000_0000 - 0x9FFF_FFFF`): L2 Cache MESI (`l2_cache_mesi.v`) — *currently protocol-compliant stub*
  - **S9** (`0xA000_0000 - 0xA000_0FFF`): SD/MMC (`sd_mmc_controller.v`) — *currently protocol-compliant stub*
  - **S10** (`0xB000_0000 - 0xB000_0FFF`): Ethernet MAC (`eth_mac_controller.v`) — *currently protocol-compliant stub*
  - **S11** (`0xC000_0000 - 0xC000_0FFF`): SPI/QSPI (`spi_qspi_controller.v`) — *currently protocol-compliant stub*
  - **S12** (`0xD000_0000 - 0xD000_0FFF`): MIPI CSI-2 RX (`mipi_csi2_rx.v`) — *currently protocol-compliant stub*

---

## 4. Software, Bootloader & ML Compiler Stack (`sw/`, `neuralrv_compiler.py`)

1. **Toolchain**: Bare-metal `riscv-none-elf-gcc` (GCC 15.2.0, `-march=rv32im_zicsr -mabi=ilp32 -mcmodel=medany -O2 -ffreestanding -nostdlib`).
2. **Bootloader (`sw/bootloader/`)**: `boot.s` + `boot_main.c` listens on UART for magic word `0xDEADBEEF` (paired with `tools/flash_uart.py`), downloads payload into memory, and jumps to execution.
3. **HAL & Drivers (`sw/hal/`, `sw/npu_driver.c`)**:
   - `soc.h`: Full MMIO register map & `pack_int8x4()` helper.
   - `uart.c`, `dht.c` (1-wire GPIO bit-banging for DHT11), `npu.c`, `npu_driver.c` (arbitrary `M x N` dense layer tiling + custom `.word 0x0000000B` trigger + WFI interrupt sync).
4. **Edge AI Demo (`sw/main.c`, `sw/compiled_model.c`)**: Samples DHT11 temperature/humidity every ~2s, packs a 16-element INT8 feature vector, runs a 2-layer NN (`16 -> 16 ReLU -> 2`) on the NPU, and prints anomaly/fire warnings over UART.
5. **PyTorch / ONNX AOT Compiler (`neuralrv_compiler.py` + `sw/neuralrv_pytorch.py`)**:
   - Monkey-patches `nn.Module.to('neuralrv')` to trace/export ONNX.
   - Performs symmetric INT8 quantization (`scale = 127.0 / max(|W|)`), 64-byte-aligned static SDRAM allocation (`0x4000_0000+`), and emits bare-metal C (`sw/compiled_model.c`) + constant weight headers.

---

## 5. Verification & FPGA Synthesis Status

- **Verification (`tools/verify_requirements.py` & `sim/`)**:
  - `verify_requirements.py` implements a 4-tier gate checking `archive/` layout, exact 39-module `rtl/` inventory, ModelSim/Questa `vlog` compilation of all 39 RTL modules, `sw/` payload build (`bootloader.hex`, `payload.bin`, `payload.hex`), git branch sync, and doc standards.
  - `sim/` contains `axi4_protocol_checker.sv` and directed testbenches (`tb_soc_top_pipeline.v`, `tb_axi4_npu_double_buffer.v`, `tb_axi4_dma_regs.v`, `tb_npu_debug.v`, `tb_ram_test.v`).
- **FPGA Synthesis (`synth/`)**:
  - **Altera Cyclone IV (`EP4CE115F29C7`, DE2-115)** via Quartus Prime 24.1 (`NeuralRV_DE2_115.fit.summary`):
    - Logic Elements: **84,620 / 114,480 (74%)**
    - Registers: **48,241**
    - Memory bits: **524,288 / 3,981,312 (13%)**
    - 9-bit Embedded Multipliers: **112 / 532 (21%)**
    - Timing (`NeuralRV_DE2_115.sta.summary`): Setup slack on raw `50 MHz` `CLOCK_50` is **-19.512 ns** (Slow 85C), which is why `fpga_top_pipeline.v` divides the clock down to `12.5 MHz` (`clk_sys`) for board closure.
  - **Xilinx Arty A7**: Constraint template included at `synth/NeuralRV_ArtyA7.xdc`.

---

## 6. Important Technical Notes, Discrepancies & Open Gaps (Read Before Designing Future Work!)

1. **4×4 vs 16×16 Systolic Array Scaling**:
   - The RTL (`npu_systolic_array.v`, `axi4_npu_slave.v`) and `sw/hal/soc.h` (`NPU_ARRAY_SIZE = 4`) currently implement a **4×4** systolic array, whereas `README.md`, `npu_driver.h`, and `IEEE_Case_Study_Edge_AI_Quantized_GEMM.md` describe/target **16×16**. Scaling `ARRAY_SIZE` to 16 on Cyclone IV requires careful DSP/LE budgeting and pipelined weight/activation broadcast (`PIPELINE_INTERVAL > 0`).
2. **MMIO Address Map Alignment Between RTL, Headers & Docs**:
   - Always treat `rtl/axi4_interconnect.v` + `sw/hal/soc.h` as ground truth (`0x0000_0000` DMEM, `0x4000_0000` SDRAM, `0x6000_0000` USB, `0x8000_0000..0x8000_4FFF` GPIO/UART/Timer/NPU/Seg7, `0x9000_0000..0xD000_0000` S8–S12). Note that `soc_top_pipeline.v` header comments list an older address map (`0x1000_0000` GPIO, etc.) and `sw/hal/soc.h` lists DMA at `0x8000_6000` — verify `soc_top_pipeline.v` wiring for DMA slave address decoding before extending peripherals.
3. **Stubbed Peripherals (S8–S12)**:
   - `l2_cache_mesi.v`, `sd_mmc_controller.v`, `eth_mac_controller.v`, `spi_qspi_controller.v`, and `mipi_csi2_rx.v` are currently **AXI4 handshake stubs** returning `0xDEADBEEF`. Turning them into real IP (especially **MIPI CSI-2 camera + real MESI L2 cache**) unlocks vision Edge AI.
4. **DE2-115 `qsf` vs Cleaned `rtl/`**:
   - `synth/NeuralRV_DE2_115.qsf` still references `fpga_top_de2_115.v` and `axi4lite_*` files that were moved to `archive/rtl/` during repo cleanup; future synthesis runs should point to `fpga_top_pipeline.v` and the 39 active RTL modules.
5. **Dual-Core Utilization & Coherency**:
   - Currently `u_cpu0` and `u_cpu1` share `axi4_dmem_slave` through `u_cpu_arbiter`, while `l1_dcache` has no hardware snooping/MESI coherency yet (since `l2_cache_mesi.v` is a stub). Firmware (`main.c`) runs single-core on CPU0.
6. **Compiler & Requantization Support**:
   - `neuralrv_compiler.py` currently parses `Gemm`/`MatMul`/`Relu` and casts hidden INT32 outputs `(int8_t)hidden[i]` in `compiled_model.c` rather than emitting full fixed-point `M0 * 2^-n` requantization shifts, and lacks `Conv2D` (`im2col`) lowering, pooling, and multi-tile NPU scheduling.

---

## 7. Promising Directions to Draft the Future of NeuralRV (Prompt Starters for Your Next LLM)

1. **NeuralRV v2 Microarchitecture**:
   - Upgrade from `4×4` to `8×8` or `16×16` systolic array with true **INT8/INT4 mixed-precision**, hardware **fixed-point requantization + SIMD pooling**, and **Conv2D `im2col` / depthwise-separable** support for TinyML CNNs (MobileNet/MCUNet) or Transformer attention tiles.
2. **Real Coherent Dual-Core + L2 MESI**:
   - Replace `l2_cache_mesi.v` stub with an actual shared L2 cache + directory/snoop coherency so CPU0 handles I/O/OS/RT-tasks while CPU1 orchestrates NPU/DMA pipelines.
3. **Timing Closure & Multi-Target Silicon**:
   - Break critical paths holding `CLOCK_50` at `-19.5 ns` slack (register AXI4 crossbar slices, enable `PIPELINE_INTERVAL` in NPU, target Artix-7 / Lattice ECP5 / open-source **SkyWater 130nm / IHP SG13G2 OpenLane ASIC tapeout**).
4. **End-to-End Edge Vision / TinyML Stack**:
   - Implement real `mipi_csi2_rx.v` + `spi_qspi_controller.v` + `eth_mac_controller.v`, upgrade `neuralrv_compiler.py` into a full **TVM / MLIR / IREE or custom ONNX-to-RISC-V+NPU compiler** with double-buffered DMA prefetch scheduling and memory-planning.
5. **Product / Research Positioning**:
   - Turn NeuralRV into an **open-source Edge AI SoC platform**, **RISC-V + NPU benchmark suite**, **FPGA smart-camera node**, or **ASIC tapeout / IEEE / DAC / FCCM paper**.
