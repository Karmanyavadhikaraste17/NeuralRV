# NeuralRV V1 vs V2: Complete Differences, Humari Galtiyan (Audit), aur Major Upgrades

> **v3 changes (20 Dec 2026):** See [docs/QUARTUS_RESULTS.md](QUARTUS_RESULTS.md) and [PROJECT_STATUS.md](../PROJECT_STATUS.md) for the wave-3 additions (NPU v2.1 bit-plane partial-sum reuse, CWRU dataset, PMU/WFI/sensors, LiteX platform, Tiny Tapeout v2.1, papers P1–P3).

> **Purpose:** Yeh document record karta hai ki **purane V1 (`riscv_soc`, tag `v1-pre-v2-backup` / commit `8eff12d`)** aur **naye integrated V2** mein kya-kya farak hai, hum ab tak **kahan-kahan galat the** (hardware bugs, fake/unverified claims, software/linker flaws), aur V2 ne unhe **end-to-end kaise fix aur 1000x elevate** kiya.

---

## 1. Jahan Hum Ab Tak Poore Galat The (V1 Mistakes & Broken Assumptions)

### A. Paper / Claims vs Real Silicon Reality (Sabse Badi Galti)
| Topic | V1 Claim (Purana) | Real Truth (V2 Audit) | Impact |
|---|---|---|---|
| **NPU Array Size** | `README.md` & `IEEE_Case_Study_Edge_AI_Quantized_GEMM.md` ne **16×16** output-stationary array (256 MAC/cycle) claim kiya | Real RTL (`axi4_npu_slave.v`, `npu_systolic_array.v`) hamesha **4×4** weight-stationary array (**4 MAC/cycle**) tha | Earlier `25.6 GOPS`, `94.2% MAC util`, `657.9x / 95.1x` speed-up, `<420 mW` claims **withdrawn** in `IEEE_Case_Study_DRAFT_Edge_AI_Quantized_GEMM.md` |
| **NPU Speed-up vs CPU** | Claim tha ki NPU CPU se 95×–657× fast hai | Cycle-accurate RTL simulation me 16×16 INT8 GEMV: **NPU = 4,368 cycles vs CPU = 3,174 cycles (`0.73×`, CPU se SLOW!)** | Sirf **112/4,368 cycles (2.6%)** math ho rahi thi; **97.4% time CPU↔NPU MMIO data copy** me waste ho raha tha! |
| **Quartus Fit Summary (`84,620 LEs`)** | Maana ja raha tha ki current `fpga_top_pipeline` compile ho chuka hai | Purana `.fit.summary` actually archived **`fpga_top_de2_115` + `axi4lite_*`** ka tha; `fpga_top_pipeline` (ALTPLL 25 MHz) abhi Quartus me compile hi nahi hua tha | Old `.sof`/`.summary` ko `archive/synth_v1_de2115/` me move kiya gaya; ab fresh Quartus compile `docs/BOARD_STEPS_QUARTUS.md` se hoga |
| **Zero-Skipping Sparsity** | Docs bolte the ki NPU me zero-skipping power saving active hai | `axi4_npu_slave.v` me `cmd_enable_sparsity` **undeclared implicit 1-bit wire** tha (never implemented in V1!) | V2 me `rtl/npu_v2/` me asli **operand isolation + lane `w_be` gating + tile-skip + counters** implement hue |

### B. Real Hardware RTL Bugs (Jo Silicon par Design Tod Dete)
`docs/RTL_FIXES.md` ne **24 real bugs** pakde jo V1 me chhupe the:
1. **32-bit vs 8-bit NPU instantiation bug (`soc_top_pipeline.v`):** NPU slave default `DATA_WIDTH=32` ke saath instantiate ho raha tha (16× 32×32 multipliers!) jo na `soc.h` se match karta tha na `npu.c` se. V2 ne `DATA_WIDTH(8)` pass kiya aur duplicate non-computing array hata diya (**NPU generic cells 64,524 → 12,734**).
2. **`mac_step_dup` 1-cycle off bug (`npu_systolic_array.v`):** Fan-out copy registered thi isliye 1 cycle late chalti thi — matrix multiply **col 0 ko do baar aur col 3 ko kabhi nahi** multiply karta tha (`2*W0*x0 + W1*x1 + W2*x2`). Uniform test data (all 1s) ne is bug ko chhupa rakha tha!
3. **NPU Command Queue & `BUF_SEL` Bug (`axi4_npu_slave.v`):** Command bits ulta decode ho rahe the (bias/ReLU flags scrambled), `BUF_SEL` bit ignore ho raha tha, aur rows `0..3` load hoke ulte order (`3-r`) me compute ho rahe the. Plus AXI4 INCR bursts broken the, toh DMA NPU buffers ko write hi nahi kar pa raha tha.
4. **DMA (`0x8000_6000`) Unreachable (`soc_top_pipeline.v`):** DMA ka slave port tied-off tha, toh `DMA_*` registers access karne par **DECERR** aata tha! V2 ne interconnect me **S13 (`0x8000_6000`)** add kiya, plus custom-0 instruction latch bugs fix kiye.
5. **L1 I-Cache Refill Corruption (`l1_icache.v`):** Cache miss ke dauraan branch flush hone par refill *live PC* ke index par write hota tha — firmware `jal main` ke baad hang ho jaata tha.
6. **L1 Caches & DMA FIFO in Flip-Flops (Massive Area Explosion):** V1 me L1 I$/D$ aur 256×32 DMA FIFO `for`-loop reset ke wajah se **flip-flops** ban rahe the (24,827 FFs!). V2 me synchronous-read BRAM-inferable memories banayi gayin → **SoC Flip-Flops 24,827 → 5,393 (-78%)**, generic cells **138,579 → 57,433 (-58%)**.
7. **Dual-Core Conflict (`csr.v`):** `mhartid` CSR tha hi nahi, toh CPU0 aur CPU1 dono `main()` ek saath execute karke race karte the! Ab `mhartid` (`0` vs `1`) add hua aur `crt0.S` hart 1 ko safely park karta hai.
8. **Imprecise Interrupts & Missing NPU/DMA IRQs:** Interrupt bubble ya stalled instruction par aane se galat `mepc` save hota tha (`irq_window` se fix), aur NPU/DMA IRQs CPU tak pahunchte hi nahi the (ab `0x8000_2100` par PLIC-lite block hai).
9. **AXI4 Interconnect & DMEM Read/Write Hazards:** `M_AWREADY`/`M_ARREADY` gating bug, broken DECERR responder (`BVALID`/`RVALID` stuck high), aur single-port DMEM read/write collision fixed.
10. **Fabric Clock Divider (`fpga_top_pipeline.v`):** Clock ko `clk_div[1]` fabric net par chalaya ja raha tha (no PLL). V2 me `NEURALRV_USE_ALTPLL` + `CLK_HZ=25_000_000` + lock-gated reset add hua.

### C. Software, Linker & Compiler Flaws
1. **DMEM Uninitialized on FPGA + Broken `sw/link.ld`:** `.rodata` aur `.data` load images IMEM (`0x0000_xxxx`) me linked the, par data loads DMEM (S0) par jaate hain! FPGA par DMEM initialized hi nahi tha (testbench haath se preload karta tha). Aur `sw/link.ld` ne 64 KB DMEM declare kiya tha jabki real DMEM **32 KB** hai aur aliased mirror (`0x0000..0x3FFF`) par overwrite kar raha tha! V2 ne `DMEM_INIT_HEX` + safe split (`IMEM 0x0000..0x3FFF`, `DMEM 0x2000_4000..0x2000_7FFF`) + `dinit` code generator (`nrv_image.py`) banaya.
2. **Naive `neuralrv_compiler.py`:** V1 compiler sirf `Gemm`/`MatMul`/`Relu` handle karta tha, hidden layers ko `(int8_t)hidden[i]` cast karke truncate kar deta tha (no TFLite `SRDHM`/`RDBPOT` fixed-point requantization!), aur Conv2D/Depthwise/Pooling/Softmax/BatchNorm folding absent the.
3. **Byte-format `objcopy -O verilog` mismatch:** Verilog `$readmemh` ke liye 32-bit word-per-line hex chahiye tha (`nrv_image.py` ab clean `.imem.hex` / `.imem.mif` banata hai).

---

## 2. V1 vs V2 Architecture & Capabilities Comparison

| Subsystem | V1 (`riscv_soc` Purana) | V2 (Integrated Main NeuralRV) |
|---|---|---|
| **Verification & Testing** | Directed TBs (kayin buggy/hanging, e.g. `tb_axi4_npu_double_buffer` me blocking AXI race aur `±2` tolerance!) | **`./run_all_tests.sh`** — 7+ suites: RTL 15/15, SDK 12/12, NPU v2 25/25 (~167k checks × 2 sims), Compiler 200k qmath + 5 models, LiteX CFU 20k ops, Arduino 3/3, Sync checks |
| **NPU Hardware** | Legacy 4×4 MMIO NPU (multiple FSM bugs, no requant, no real zero-skip) | **Legacy NPU fixed** + **NPU v2 (`rtl/npu_v2/`)**: W4A8/W8A8 bit-split adaptive core, 3-stage bit-exact `nrv_requant`, `nrv_confidence` + energy budget auto-escalation, operand isolation, activity counters |
| **Bus & Peripherals** | 13 slaves (DMA tied off, missing WSTRB, broken DECERR) | **14 slaves** (`S13` DMA at `0x8000_6000`), bit-field interconnect decode (`17 → 8` logic levels), PLIC-lite IRQ block (`0x8000_2100`), full `WSTRB` byte/halfword support |
| **Caches & Area** | Flip-flop caches (~24.8k FFs, ~138.6k cells) | **BRAM-inferable caches** (~5.4k FFs, ~57.4k cells, 33 RAM macros) |
| **Firmware & SDK** | Basic `sw/` HAL (`uart`, `npu`, `dht`), hand-written `soc.h` | **Full Arduino/ESP32-grade SDK (`sdk/`)**: `printf`, 11 examples, CMSIS-SVD + auto-generated `neuralrv_regs.h`, `flash-jtag` MIF updater, CMake + Make + **Arduino IDE Core (`arduino/`)** |
| **ML Compiler & Kernels** | Basic `neuralrv_compiler.py` (no requant, FC only) | **`nrvc` (`compiler/`) + `sw/nrv_nn/`**: TFLite-exact PTQ (INT8 & W4A8), Conv1D/2D, Depthwise, Pooling, BatchNorm fold, Early-Exit scheduling, static SRAM arena planner, bit-exact golden model |
| **Real ML Models** | Hardcoded DHT11 threshold (`Temp > 40C`) | **3 trained models (`models/`)**: `dht_anomaly` MLP, `vibration` 1D-CNN with early exit (5.62M vs 15.32M cycles), `kws_dscnn` |
| **Coupling Study** | No baseline comparison | **`litex/` (VexRiscv + LiteX)**: `nrv_dot4_core` tested as SW vs MMIO vs Tight CFU (**7.11× speedup**, 76/76 bit-exact) |
| **ASIC Silicon Flow** | None (FPGA only) | **`asic/` (SkyWater SKY130 via LibreLane/OpenROAD)**: Tiny Tapeout 8×2 hardened slice, **0 Magic DRC, 0 Netgen LVS**, ~60 MHz typ, **8.96 pJ/MAC (W4A8)** vs **16.85 pJ/MAC (W8A8)** |
| **Research Strategy** | Generic unverified paper claims | **`docs/research/`**: Verified 2026 literature survey (POLARON, SLICE-CiM, MaskPE, DATE'26) + exact Gap 1/3/4/5/8 roadmap |

---

## 3. Abhi Kya Open Hai (Honest Remaining Next Steps)
1. **Quartus DE2-115 Compile & Board Power:** `fpga_top_pipeline` (ALTPLL 25 MHz) abhi Quartus 24.1 me compile hona baaki hai (`docs/BOARD_STEPS_QUARTUS.md`) taaki real LEs, M9Ks, Fmax aur board power record ho sake.
2. **Real Datasets:** `models/vibration` synthetic data par trained hai — CWRU aur Google Speech Commands par re-train karna hai.
3. **NPU v2 Nibble-Plane Partial-Sum Reuse:** Abhi W4A8→W8A8 escalation poora W8A8 pass re-run karta hai (`p* ≈ 0.43`). Nibble-plane reuse add karne se escalated input sirf low-nibble add karega (Springer 2026 negative result ko beat karne ke liye flagship novelty).
4. **Writable IMEM / Unified Fetch:** `flash_uart.py` UART ke through DMEM/SDRAM me load kar sakta hai, par `imem` abhi fetch-only ROM hai (board par run karne ke liye `flash-jtag` use hota hai).

---

## 4. Local Integration & Verification Log (19 Dec 2026, Windows Workspace)
- **Git Safety Tag:** Purana V1 state `v1-pre-v2-backup` tag (`8eff12d`) par safely preserved hai.
- **Quartus Stale Output Cleanup:** Old `fpga_top_de2_115` build files ko `archive/synth_v1_de2115/` me move kiya gaya taaki `flash-jtag` galti se purane `.sof` par update na kare.
- **Header & Register Sync:** `python sdk/soc/gen_regs.py --check` (`up to date`) aur `rtl/npu_v2/nrv_vmm_regs.h == sdk/include/nrv_vmm_regs.h` (`True`).
- **Questa FSE (`vlog.exe`) Compilation Fix & Pass:**
  - Base RTL (39 modules, top `fpga_top_pipeline`): **0 Errors, 0 Warnings**.
  - `NRV_NPU_V2` RTL (`+define+NRV_NPU_V2`): `rtl/npu_v2/nrv_vmm_axil.v` me `core_wbe` instantiation ke baad declare ho raha tha (Questa Error `vlog-2388`) — declaration ko `u_core` ke upar move karke fix kiya gaya; ab **0 Errors, 0 Warnings**.
- **Quartus Prime 24.1 DE2-115 (`EP4CE115F29C7`) Full Compilation & Measurements:**
  - First run ne pakda ki `data_mem.v` (single `[31:0]` byte-slice RAM) aur `npu_local_ram.v` (gated `else` TDP read) Cyclone IV me M9K infer nahi kar rahe the (`527,079` LEs / `286,003` regs!).
  - `data_mem.v` me `NEURALRV_QUARTUS_BRAM` (4 byte-lane `reg [7:0]` banks) aur `npu_local_ram.v` me unconditional read + external hold mux add karne ke baad **115/432 M9Ks** infer hue (`830,464` memory bits) aur LEs **15,186 (13%)** par aa gaye! (`sdk/tools/flash_jtag.py` ko bhi 8-bit `data_mem` MIFs ke liye update kiya gaya.)
  - **Legacy NPU @ 25 MHz:** `15,186` LEs (13%), `7,563` regs, `115` M9Ks, `24` mults, Setup Slack `+12.722 ns` (Slow 85C), **Fmax `52.37 MHz`**, PowerPlay `253.52 mW`.
  - **Legacy NPU @ 50 MHz:** `15,243` LEs (13%), `7,526` regs, `115` M9Ks, `24` mults, Setup Slack **`+1.721 ns`** (Slow 85C — passes full 50 MHz!), **Fmax `54.71 MHz`**, PowerPlay `327.58 mW`.
  - **NPU v2 (`NRV_NPU_V2=1`) @ 25 MHz:** `20,032` LEs (17%), `8,965` regs, `121` M9Ks, `40` mults, Setup Slack `+11.974 ns` (Slow 85C), **Fmax `42.64 MHz`**, PowerPlay `265.61 mW`.
  - **Legacy NPU + `CACHE_SETS=256` (8 KB L1 I$/D$) @ 25 MHz:** `23,537` LEs (21%), `11,227` regs, `139` M9Ks (32%), `24` mults, Setup Slack `+12.386 ns` (Slow 85C), **Fmax `47.11 MHz`**, PowerPlay `276.11 mW`.
- **Windows SDK & Compiler Test Suite (Verified 20 Dec 2026):**
  - **SDK (`make -C sdk examples`):** Fixed Windows drive-colon/space path issue in `sdk/Makefile`, `dht_anomaly/app.mk`, and `vibration_ee/app.mk`; all **11/11 SDK C examples** build cleanly with `riscv-none-elf-gcc 15.2.0`.
  - **`nrvc` Compiler (`python compiler/tests/run_all.py`):** Installed `onnx`, `onnxruntime`, `torch`, `pyserial`, fixed Windows binary `stdin`/`stdout` (`_O_BINARY`) in `test_qmath.py` and `harness.py` — **ALL TESTS PASSED** (`200,000/200,000` `mbqm`/`srdhm`, plus `mlp`, `mlp_w4`, `cnn1d`, `cnn2d`, `ee1d` 200/200 ref & NPU-emul bit-exact).
- **Pending Local Tools:** Full `run_all_tests.sh` RTL simulation on Windows requires WSL + `iverilog` / `verilator` / `yosys` (or a Questa `vsim` license); board flashing/power awaits physical DE2-115 access.

