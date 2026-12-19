> **Dec 2026 note:** clocking, NPU size (4x4) and the address map were updated in the RTL; where this file disagrees with `docs/MEMORY_MAP.md` or `docs/RTL_FIXES.md`, those win.

# NeuralRV: Complete Wiring & Pseudocode Reference
> Every module. Every wire. Every address. One line each. Push this to GitHub.

---

## LAYER 0: FPGA PHYSICAL PINS → SoC
```
┌─────────────────────────────────────────────────────────────────────────┐
│  fpga_top_pipeline.v  (or fpga_top_de2_115.v for DE2-115 board)       │
│  PURPOSE: Maps raw FPGA pins to the SoC. Board-specific. Everything   │
│           else below this is board-agnostic and portable.             │
├─────────────────────────────────────────────────────────────────────────┤
│                                                                       │
│  PIN: clk_50mhz     → ALTPLL u_pll → clk_sys (CLK_HZ, 25 MHz dflt)  │
│       WHY: PLL output on a global clock net; Fmax: see TIMING_REPORT │
│                                                                       │
│  PIN: btn_rst_n      → rst_sync (3-stage) → rst_n_sync               │
│       WHY: Raw button signal bounces. 3 flip-flops clean it up.       │
│                                                                       │
│  PIN: led[3:0]       ← gpio_out[3:0]                                 │
│       WHY: Bottom 4 GPIO bits directly drive the red LEDs.            │
│                                                                       │
│  PIN: uart_txd       ← soc.uart_tx                                   │
│  PIN: uart_rxd       → soc.uart_rx                                   │
│       WHY: Serial console for printf debugging and AI predictions.    │
│                                                                       │
│  PIN: HEX0-HEX7     ← soc.hex0-hex7  (7 bits each, active-low)      │
│       WHY: 8 seven-segment displays for live data visualization.      │
│                                                                       │
│  PIN: DHT_PIN (inout)  ↔ gpio_out[4] / gpio_in[4] / gpio_oe[4]      │
│       WHY: Bidirectional 1-Wire for DHT11 temperature sensor.         │
│                                                                       │
│  PIN: sensor_in      → gpio_in[8]                                    │
│       WHY: Generic digital input (switch/sensor).                     │
│                                                                       │
│  INSTANTIATES: soc_top_pipeline (the entire SoC below)                │
│    PARAMS OVERRIDDEN FOR DE2-115:                                     │
│      .CLK_FREQ(CLK_HZ)       // from the .qsf (25 MHz default)       │
│      .BAUD_RATE(115200)      // Standard serial speed                 │
│      (DMEM/IMEM keep their 8192-word defaults: 32 KB each)            │
│      .CACHE_SETS(CACHE_SETS) // fpga_top param, default 16 (was 2 in  │
│                              // the archived fpga_top_de2_115)        │
└─────────────────────────────────────────────────────────────────────────┘
```

---

## LAYER 1: SoC TOP — WHO CONNECTS TO WHOM
```
┌─────────────────────────────────────────────────────────────────────────┐
│  soc_top_pipeline.v                                                   │
│  PURPOSE: The "Motherboard". Wires every module together.             │
│  PARAMS:  IMEM_WORDS=8192, DMEM_WORDS=8192, GPIO_WIDTH=32,           │
│           ID_WIDTH=4, CACHE_SETS=16, CACHE_WAYS=2                    │
├─────────────────────────────────────────────────────────────────────────┤
│                                                                       │
│  ┌──────────┐  I0_AR*/R*   ┌──────────┐                              │
│  │  u_cpu0  │─────────────→│ u_imem0  │  Private I-Fetch Bus (RO)    │
│  │ (Core 0) │              │ 32KB ROM │  WHY: Each core has its own  │
│  └────┬─────┘              └──────────┘  instruction memory so they   │
│       │ M0_AW/W/B/AR/R                   don't fight over fetch bus.  │
│       │ (D-Cache Master)                                              │
│       ▼                                                               │
│  ┌──────────┐  I1_AR*/R*   ┌──────────┐                              │
│  │  u_cpu1  │─────────────→│ u_imem1  │  Private I-Fetch Bus (RO)    │
│  │ (Core 1) │              │ 32KB ROM │                               │
│  └────┬─────┘              └──────────┘                               │
│       │ M1_AW/W/B/AR/R                                               │
│       │ (D-Cache Master)                                              │
│       ▼                                                               │
│  ┌────────────────────┐                                               │
│  │  u_cpu_arbiter     │  LEVEL-1 ARBITER                              │
│  │  axi4_arbiter      │  WHO: CPU0 (M0) vs CPU1 (M1)                 │
│  │  Priority: M1 > M0 │  WHY: When both cores want the bus, Core 1   │
│  └────────┬───────────┘       wins. Prevents deadlock.                │
│           │ CPU_ARB_* (merged single master)                          │
│           ▼                                                           │
│  ┌────────────────────┐                                               │
│  │  u_main_arbiter    │  LEVEL-2 ARBITER                              │
│  │  axi4_arbiter      │  WHO: USB(M3) > DMA(M1) > CPU(M0)            │
│  │  Priority:         │  WHY: USB is latency-critical (isochronous).  │
│  │  USB > DMA > CPU   │       DMA does bulk transfers. CPU can wait.  │
│  └────────┬───────────┘                                               │
│           │ MAIN_* (single winner master)                             │
│           ▼                                                           │
│  ┌────────────────────────────────────────────────────────┐            │
│  │  u_interconnect  (axi4_interconnect.v)                 │            │
│  │  PURPOSE: Address decoder + router. Looks at address,  │            │
│  │           routes transaction to the correct slave.     │            │
│  │  13 Slave Ports: S0 through S12                        │            │
│  │  Atomic locking: wr_active/rd_active prevent burst     │            │
│  │                  interleaving on multi-beat transfers.  │            │
│  └────────────────────────────────────────────────────────┘            │
│                                                                       │
│  SIDEBAND COPROCESSOR WIRES (not through AXI bus):                    │
│    cpu0.npu_start_pulse ──→ u_dma.ctrl_start_override                 │
│    cpu0.custom_dma_src  ──→ u_dma.custom_src[31:0]                    │
│    cpu0.custom_dma_dst  ──→ u_dma.custom_dst[31:0]                    │
│    cpu0.custom_dma_cfg  ──→ u_dma.custom_cfg[31:0]                    │
│    WHY: CPU triggers DMA via custom instruction, not slow MMIO write. │
│                                                                       │
│  INTERRUPT WIRES:                                                     │
│    u_timer.irq  ──→ cpu0.tmr_irq, cpu1.tmr_irq                       │
│    u_uart.irq   ──→ cpu0.ext_irq                                     │
│    u_dma.irq    ──→ cpu0.npu_irq, cpu1.npu_irq                       │
│    WHY: Hardware alerts CPU to stop polling and handle the event.     │
└─────────────────────────────────────────────────────────────────────────┘
```

---

## LAYER 2: ADDRESS DECODE TABLE — WHERE EACH SLAVE LIVES
```
┌──────────────────────────────────────────────────────────────────────┐
│  axi4_interconnect.v → function decode_addr(addr)                   │
│  PURPOSE: Takes a 32-bit address, returns a 4-bit slave ID.         │
│  WHY: This is the "postal system". Every address has a home.        │
├──────┬──────────────────────────┬────────────────────────────────────┤
│ Slave│ Address Range            │ Module → What It Does              │
├──────┼──────────────────────────┼────────────────────────────────────┤
│ S0   │ 0x0000_0000-0x3FFF_FFFF │ axi4_dmem_slave   → Shared BRAM   │
│ S1   │ 0x8000_0000-0x8000_0FFF │ axi4_gpio_slave   → GPIO pins     │
│ S2   │ 0x8000_1000-0x8000_1FFF │ axi4_uart_slave   → Serial port   │
│ S3   │ 0x8000_2000-0x8000_2FFF │ axi4_timer_slave  → MTIME counter │
│ S4   │ 0x8000_3000-0x8000_3FFF │ axi4_npu_slave    → AI accelerator│
│ S5   │ 0x8000_4000-0x8000_4FFF │ axi4_seg7_slave   → 7-seg display │
│ S6   │ 0x6000_0000-0x6000_0FFF │ usb_controller    → USB 2.0 host  │
│ S7   │ 0x4000_0000-0x5FFF_FFFF │ axi4_sdram_bridge → 256MB SDRAM   │
│ S8   │ 0x9000_0000-0x9FFF_FFFF │ l2_cache_mesi     → L2 cache stub │
│ S9   │ 0xA000_0000-0xA000_0FFF │ sd_mmc_controller → SD card stub  │
│ S10  │ 0xB000_0000-0xB000_0FFF │ eth_mac_controller→ Ethernet stub │
│ S11  │ 0xC000_0000-0xC000_0FFF │ spi_qspi_ctrl     → SPI flash stub│
│ S12  │ 0xD000_0000-0xD000_0FFF │ mipi_csi2_rx      → Camera stub   │
│ 0xF  │ Everything else          │ DECERR (bus error, returns 2'b11) │
└──────┴──────────────────────────┴────────────────────────────────────┘
```

---

## LAYER 3: CPU PIPELINE — WHAT HAPPENS EACH CLOCK CYCLE
```
┌─────────────────────────────────────────────────────────────────────────┐
│  cpu_core_pipeline.v                                                   │
│  PURPOSE: 5-stage pipelined RV32IM CPU. One instruction per stage per  │
│           clock. Up to 5 instructions "in-flight" simultaneously.      │
│  PARAMS: ENABLE_BRANCH_PREDICTOR=0, CACHE_SETS=16, CACHE_WAYS=2       │
├─────────────────────────────────────────────────────────────────────────┤

  ════════════════════ STAGE 1: INSTRUCTION FETCH (IF) ════════════════

  pc[31:0]
    │  PURPOSE: Points to the next instruction to execute.
    │  UPDATED BY (priority order):
    │    1. trap_target     ← CSR trap/MRET return (highest priority)
    │    2. ex_flush_target ← Branch misprediction correction
    │    3. if_pred_target  ← Branch predictor BTB hit (speculative)
    │    4. pc + 4          ← Normal sequential fetch (lowest priority)
    ▼
  l1_icache (u_icache)
    │  PURPOSE: Caches instructions so we don't hit slow memory every cycle.
    │  HOW: 2-way set-associative. 16 sets × 4 words/line = 256 bytes.
    │       Tag[31:8] | SetIdx[7:4] | WordOff[3:2] | ByteOff[1:0]
    │  ON HIT:  cpu_rdata = cached instruction. 1-cycle latency.
    │  ON MISS: Stalls pipeline. Fires AXI4 burst read to refill line.
    │           M_I_ARADDR = line-aligned address.
    │           M_I_ARLEN  = 3 (4-beat burst for 4 words/line).
    │           Waits for M_I_RLAST to finish refill.
    ▼
  branch_predictor (u_bp)
    │  PURPOSE: Guess where branches go BEFORE we know for sure.
    │  WHY: Without this, every branch wastes 2 cycles (flush penalty).
    │  INTERNALS:
    │    BTB[64]:    Direct-mapped. Stores target address of taken branches.
    │               Index = pc[7:2]. Tag = pc[31:8]. Hit = tag match + valid.
    │    LHT[512]:  Local 2-bit saturating counters. Index = pc[10:2].
    │    PHT[512]:  Global 2-bit counters. Index = pc[10:2] XOR GHR[7:0].
    │    CHS[512]:  Tournament chooser. MSB=0 → use Local, MSB=1 → use Global.
    │    GHR[7:0]:  Shift register of last 8 branch outcomes.
    │  OUTPUT: pred_taken (direction), pred_target (address), pred_valid (BTB hit).
    ▼
  ┌─── IF/ID Pipeline Register ───────────────────────────────────────┐
  │ ifid_valid          1b   Is this a real instruction or a bubble?  │
  │ ifid_pc            32b   PC of this instruction.                  │
  │ ifid_pc_plus4      32b   PC+4 for JAL/JALR link register.        │
  │ ifid_instr         32b   Raw 32-bit instruction word.             │
  │ ifid_pred_taken     1b   Did predictor say "taken"?               │
  │ ifid_pred_target   32b   Where did predictor say to jump?         │
  │ ifid_pred_valid     1b   Did BTB actually have an entry for this? │
  │ FLUSHED WHEN: ex_flush OR trap_take OR mret_take                  │
  │ STALLED WHEN: pipeline_stall (load hazard, mem busy, mul/div)     │
  └───────────────────────────────────────────────────────────────────┘

  ════════════════════ STAGE 2: INSTRUCTION DECODE (ID) ════════════════

  control_unit (u_ctrl)
    │  PURPOSE: Looks at opcode[6:0] and funct3/funct7, outputs ~20 control signals.
    │  WHY: Tells every mux in the pipeline what position to be in.
    │  KEY OUTPUTS:
    │    reg_write    → Should we write to a register at the end?
    │    mem_write    → Is this a STORE instruction?
    │    mem_read     → Is this a LOAD instruction?
    │    branch       → Is this BEQ/BNE/BLT/BGE/BLTU/BGEU?
    │    jump         → Is this JAL or JALR?
    │    alu_ctrl[3:0]→ Which ALU operation? (ADD=0000, SUB=0001, etc.)
    │    alu_src_a[1:0]→ ALU input A: 00=rs1, 01=PC(AUIPC), 10=Zero(LUI)
    │    alu_src_b    → ALU input B: 0=rs2, 1=immediate
    │    result_src[1:0]→ What to write back: 00=ALU, 01=Mem, 10=PC+4, 11=CSR
    │    mul_div      → Is this a MUL/DIV/REM instruction?
    │    csr_we       → Is this CSRRW/CSRRS/CSRRC?
    │    npu_start_trigger → Custom opcode 0x0B, funct3=000
    │    npu_wait_trigger  → Custom opcode 0x0B, funct3=001
    │    npu_swap_trigger  → Custom opcode 0x0B, funct3=010
    ▼
  reg_file (u_regs)
    │  PURPOSE: 32 general-purpose 32-bit registers (x0-x31).
    │  WHY: x0 is hardwired to zero (RISC-V spec requirement).
    │  READ: Asynchronous. ra1→rd1, ra2→rd2. Instant output.
    │  WRITE: On NEGEDGE clk (first half of cycle).
    │    WHY negedge? So WB writes in first half, ID reads updated value
    │    in second half. Eliminates one forwarding path for free.
    ▼
  imm_gen (u_imm)
    │  PURPOSE: Extracts immediate bits from instruction, sign-extends to 32b.
    │  WHY: RISC-V scatters immediate bits across 5 different formats.
    │  I-Type: {{20{instr[31]}}, instr[31:20]}           → Loads, ALU-imm, JALR
    │  S-Type: {{20{instr[31]}}, instr[31:25], instr[11:7]} → Stores, NPU config
    │  B-Type: {{19{instr[31]}}, [31],[7],[30:25],[11:8],0} → Branches (×2 aligned)
    │  U-Type: {instr[31:12], 12'd0}                     → LUI, AUIPC
    │  J-Type: {{11{instr[31]}}, [31],[19:12],[20],[30:21],0} → JAL (×2 aligned)
    ▼
  HAZARD DETECTION (combinational logic in cpu_core_pipeline.v)
    │  PURPOSE: Detects when we MUST stall to avoid using stale data.
    │  CASES:
    │    load_use_hazard: EX stage has a LOAD writing to rd, and ID reads it.
    │      → Stall IF/ID for 1 cycle, insert NOP bubble into ID/EX.
    │      → WHY: Load data isn't available until END of MEM stage.
    │    npu_wait_stall: ID has npu.wait instruction and npu_irq hasn't fired.
    │      → Stall entire pipeline until NPU signals completion.
    │    stall_for_mul_div: EX has active multiply/divide, not done yet.
    │      → Freeze EX/MEM and everything upstream.
    │    mem_busy: MEM stage cache miss, AXI refill in progress.
    │      → Freeze entire pipeline until cpu_done handshakes.
    │  MASTER STALL: pipeline_stall = load_use | npu_wait | mem_busy | mul_div
    ▼
  ┌─── ID/EX Pipeline Register ───────────────────────────────────────┐
  │ idex_valid, idex_pc, idex_pc_plus4, idex_rd1, idex_rd2,          │
  │ idex_imm, idex_rs1_a, idex_rs2_a, idex_rd_a, idex_funct3,       │
  │ idex_alu_ctrl, idex_alu_src_a, idex_alu_src_b, idex_result_src,  │
  │ idex_reg_write, idex_mem_write, idex_branch, idex_jump,           │
  │ idex_jump_reg, idex_mul_div, idex_pred_taken/valid/target,        │
  │ idex_csr_we, idex_is_mret, idex_is_ecall,                        │
  │ idex_npu_start_trigger, idex_npu_swap_trigger                     │
  │ FLUSHED WHEN: ex_flush OR trap_take (bubble inserted)             │
  │ STALLED WHEN: stall_idex_exmem (mem_busy or mul_div_stall)        │
  │ SPECIAL: If stalled AND WB is writing to rs1/rs2, update in-place │
  └───────────────────────────────────────────────────────────────────┘

  ════════════════════ STAGE 3: EXECUTE (EX) ═══════════════════════════

  FORWARDING UNIT (combinational)
    │  PURPOSE: Bypass results from later stages to avoid stalls.
    │  WHY: If instruction N writes x5, and instruction N+1 reads x5,
    │       we can't wait 2 cycles. We forward the result directly.
    │  PRIORITY: EX/MEM (newest) > MEM/WB (older) > ID/EX (register file)
    │  LOGIC:
    │    fwd_a = exmem matches rs1? → 2'b10 (use exmem_exec_result)
    │            memwb matches rs1? → 2'b01 (use memwb_result)
    │            else               → 2'b00 (use idex_rd1 from regfile)
    │    fwd_b = same logic for rs2.
    │    EXCEPTION: Cannot forward from EX/MEM if it's a LOAD (data not ready).
    │  OUTPUT: fwd_rs1[31:0], fwd_rs2[31:0] → feed into ALU input muxes.
    ▼
  alu (u_alu)
    │  PURPOSE: The calculator. Pure combinational, no clock.
    │  INPUTS:
    │    ex_alu_a = (alu_src_a==00) ? fwd_rs1 : (==01) ? PC : 0
    │    ex_alu_b = (alu_src_b==0)  ? fwd_rs2 : immediate
    │  OPERATIONS (alu_ctrl[3:0]):
    │    0000=ADD, 0001=SUB, 0010=AND, 0011=OR, 0100=XOR,
    │    0101=SLL, 0110=SRL, 0111=SRA, 1000=SLT, 1001=SLTU
    │  FLAGS: zero (result==0), lt (signed a<b), ltu (unsigned a<b)
    │    WHY: Branches check these flags to decide taken/not-taken.
    ▼
  mul_div_unit (u_muldiv)
    │  PURPOSE: Hardware RV32M extension. MUL is 1-cycle. DIV is 32 cycles.
    │  WHY: Software division takes ~100 instructions. Hardware does it in 32.
    │  OPERATIONS (funct3):
    │    000=MUL(lo), 001=MULH(hi,s×s), 010=MULHSU(hi,s×u), 011=MULHU(hi,u×u)
    │    100=DIV(signed), 101=DIVU(unsigned), 110=REM(signed), 111=REMU(unsigned)
    │  SPECIAL CASES: div-by-zero → 0xFFFFFFFF. Overflow (-2^31/-1) → 0x80000000.
    │  STALLS: stall_for_mul_div = idex_mul_div && !mul_div_ready
    ▼
  csr (u_csr)
    │  PURPOSE: Privileged Machine-mode Control & Status Registers.
    │  WHY: Handles interrupts, traps, and system configuration.
    │  REGISTERS:
    │    mstatus (0x300): MIE(bit3)=global IRQ enable, MPIE(bit7)=saved MIE
    │    mie     (0x304): MTIE(bit7)=timer IRQ enable, MEIE(bit11)=external IRQ
    │    mtvec   (0x305): Trap handler base address (aligned to 4 bytes)
    │    mscratch(0x340): Scratch register for trap handler context save
    │    mepc    (0x341): Saved PC on trap entry (return address for MRET)
    │    mcause  (0x342): Why did we trap? 0x8000000B=ext, 0x80000007=timer, 0xB=ecall
    │    mip     (0x344): Pending IRQ bits (read-only hardware wire)
    │  ATOMIC OPS: CSRRW(write), CSRRS(set bits), CSRRC(clear bits)
    │  TRAP ENTRY: mepc←pc, MIE←0, pc←mtvec
    │  MRET:       MIE←MPIE, pc←mepc
    ▼
  BRANCH RESOLUTION (combinational)
    │  PURPOSE: Check if the branch predictor guessed correctly.
    │  HOW: Compare actual direction & target vs predicted direction & target.
    │    ex_actual_taken = jump OR (branch AND condition_met)
    │    ex_actual_target = jump_reg ? (fwd_rs1+imm)&~1 : (pc+imm)
    │    ex_mispredict = (pred_taken != actual_taken) OR (target mismatch)
    │  IF MISPREDICTED:
    │    ex_flush = 1 → Kill IF/ID and ID/EX (wrong instructions fetched)
    │    pc ← ex_flush_target (correct address)
    │  ALSO: Sends training feedback to branch_predictor (update counters/BTB)
    ▼
  ┌─── EX/MEM Pipeline Register ──────────────────────────────────────┐
  │ exmem_valid, exmem_exec_result (ALU or CSR or MulDiv or PC+4),   │
  │ exmem_store_data (fwd_rs2 for stores), exmem_alu_result_addr,    │
  │ exmem_rd_a, exmem_funct3, exmem_result_src, exmem_reg_write,    │
  │ exmem_mem_write, exmem_npu_start/swap_trigger,                   │
  │ exmem_dma_src/dst/cfg (for custom NPU DMA instruction)           │
  └───────────────────────────────────────────────────────────────────┘

  ════════════════════ STAGE 4: MEMORY ACCESS (MEM) ════════════════════

  l1_dcache (u_dcache)
    │  PURPOSE: Caches data memory so loads/stores don't always hit slow RAM.
    │  HOW: 2-way set-associative. 16 sets × 4 words/line. Write-through.
    │       Tag[31:8] | SetIdx[7:4] | WordOff[3:2] | ByteOff[1:0]
    │  MMIO BYPASS: If addr[31]==1 (peripheral space 0x8000_xxxx),
    │       skip cache entirely → single-beat AXI4 transaction to peripheral.
    │       WHY: You NEVER cache hardware registers. GPIO changes every cycle.
    │  ON HIT:  cpu_rdata available, cpu_done=1. No stall.
    │  ON MISS: Stalls pipeline (mem_busy=1). Fires AXI4 burst refill.
    │           Refills entire cache line (4 words). Then resumes.
    │  WRITE-THROUGH: Every store also writes to backing memory via AXI4.
    │       WHY: Keeps SDRAM/BRAM coherent without dirty-bit writeback logic.
    ▼
  STORE DATA ALIGNMENT (combinational)
    │  PURPOSE: Pack byte/halfword stores into the correct lane of a 32-bit word.
    │  SB: Replicate byte to all 4 lanes, set 1 of 4 wstrb bits based on addr[1:0]
    │  SH: Replicate halfword to both lanes, set 2 of 4 wstrb bits based on addr[1]
    │  SW: Pass word through, wstrb = 4'b1111
    ▼
  LOAD DATA EXTRACTION (combinational)
    │  PURPOSE: Extract and sign/zero-extend the loaded data.
    │  LB:  Extract byte at addr[1:0], sign-extend to 32b.
    │  LBU: Extract byte at addr[1:0], zero-extend to 32b.
    │  LH:  Extract halfword at addr[1], sign-extend to 32b.
    │  LHU: Extract halfword at addr[1], zero-extend to 32b.
    │  LW:  Pass full 32-bit word through.
    ▼
  NPU SIDEBAND PULSES (combinational)
    │  npu_start_pulse = exmem_valid & exmem_npu_start_trigger (1-cycle pulse)
    │  npu_swap_pulse  = exmem_valid & exmem_npu_swap_trigger  (1-cycle pulse)
    │  WHY: Generated in MEM stage so DMA config registers are already latched.
    ▼
  ┌─── MEM/WB Pipeline Register ──────────────────────────────────────┐
  │ memwb_valid      1b   Did a real instruction reach retirement?    │
  │ memwb_result    32b   Final value to write (load_result or exec)  │
  │ memwb_rd_a       5b   Which register to write to.                 │
  │ memwb_reg_write  1b   Should we actually write? (not for stores)  │
  └───────────────────────────────────────────────────────────────────┘

  ════════════════════ STAGE 5: WRITE-BACK (WB) ════════════════════════

  RESULT MUX (combinational)
    │  result_src == 00 → ALU/CSR/MulDiv result (arithmetic)
    │  result_src == 01 → load_result (memory load)
    │  result_src == 10 → PC+4 (JAL/JALR link address)
    │  result_src == 11 → CSR read data
    ▼
  reg_file WRITE PORT
    │  wa = memwb_rd_a          (which register)
    │  wd = memwb_result        (what value)
    │  we = memwb_reg_write     (enable)
    │  CLOCKED ON NEGEDGE (first half of cycle)
    ▼
  PERFORMANCE COUNTERS
    │  perf_cycle[63:0] ← perf_cycle + 1  (every clock, unconditional)
    │  perf_instr[63:0] ← perf_instr + 1  (only when memwb_valid == 1)
    │  WHY: Mapped to CSR mcycle/minstret for benchmarking.

  ══════════════════════════════════════════════════════════════════════
```

---

## LAYER 4: PERIPHERAL REGISTER MAPS
```
┌─────────────────────────────────────────────────────────────────────────┐
│  GPIO (axi4_gpio_slave.v) — Base: 0x8000_0000                         │
│  PURPOSE: Read/write physical pins. Bit-bang protocols like DHT11.    │
├──────────┬───────┬──────────────────────────────────────────────────────┤
│ Offset   │ Name  │ What It Does                                       │
├──────────┼───────┼──────────────────────────────────────────────────────┤
│ +0x00    │ DIR   │ Bit=1 → pin is OUTPUT. Bit=0 → pin is INPUT.       │
│ +0x04    │ OUT   │ Write here to set output pin levels (1=high, 0=low)│
│ +0x08    │ IN    │ Read here to see current pin levels (live hardware) │
└──────────┴───────┴──────────────────────────────────────────────────────┘

┌─────────────────────────────────────────────────────────────────────────┐
│  UART (axi4_uart_slave.v) — Base: 0x8000_1000                         │
│  PURPOSE: Serial console. printf debugging. AI prediction output.     │
├──────────┬──────────┬───────────────────────────────────────────────────┤
│ +0x00    │ TX_DATA  │ Write a byte here → it goes out the TX wire.     │
│ +0x04    │ RX_DATA  │ Read a byte here ← received from the RX wire.   │
│ +0x08    │ STATUS   │ Bit0:TX_BUSY  Bit1:RX_VALID  Bit2:TX_EMPTY     │
│          │          │ Bit3:TX_FULL  Bit4:RX_EMPTY  Bit5:RX_FULL       │
│ +0x0C    │ BAUD_DIV │ Clock divider. CLK_FREQ / BAUD_RATE.            │
└──────────┴──────────┴───────────────────────────────────────────────────┘

┌─────────────────────────────────────────────────────────────────────────┐
│  TIMER (axi4_timer_slave.v) — Base: 0x8000_2000                        │
│  PURPOSE: 64-bit free-running counter. Generates timer interrupts.    │
├──────────┬─────────────┬────────────────────────────────────────────────┤
│ +0x00    │ MTIME_LO    │ Low 32 bits of 64-bit counter (always runs).  │
│ +0x04    │ MTIME_HI    │ High 32 bits of 64-bit counter.               │
│ +0x08    │ MTIMECMP_LO │ When MTIME >= MTIMECMP → timer_irq fires.    │
│ +0x0C    │ MTIMECMP_HI │ Write both halves to set the alarm deadline.  │
└──────────┴─────────────┴────────────────────────────────────────────────┘

┌─────────────────────────────────────────────────────────────────────────┐
│  NPU (axi4_npu_slave.v) — Base: 0x8000_3000                           │
│  PURPOSE: 4×4 INT8 Systolic Array AI accelerator.                     │
├──────────┬───────────────┬──────────────────────────────────────────────┤
│ +0x000   │ Buf A Weights │ 4 rows × packed 4×INT8 = 4 words.          │
│ +0x010   │ Buf A Act     │ 1 packed activation vector (4×INT8).        │
│ +0x014   │ Buf A Bias    │ 4 × INT32 bias values.                      │
│ +0x024   │ Buf A Output  │ 4 × INT32 accumulator results (read-only). │
│ +0x400   │ Buf B Weights │ Same layout, alternate buffer.              │
│ +0x800   │ CTRL          │ Bit0:Start Bit1:BufSel Bit2:BiasEn Bit3:ReLU│
│ +0x804   │ STATUS        │ Bit0:Busy (poll this or use IRQ).           │
└──────────┴───────────────┴──────────────────────────────────────────────┘

┌─────────────────────────────────────────────────────────────────────────┐
│  DMA (axi4_dma.v) — Base: 0x8000_6000                                 │
│  PURPOSE: Autonomous bulk data mover. CPU triggers, DMA does the rest.│
├──────────┬───────────┬──────────────────────────────────────────────────┤
│ +0x00    │ CTRL      │ Bit0:Start Bit1:IRQ_Enable.                    │
│ +0x04    │ STATUS    │ Bit0:Busy Bit1:Done (write-1-to-clear).        │
│ +0x08    │ SRC_ADDR  │ Where to read from (source pointer).            │
│ +0x0C    │ DST_ADDR  │ Where to write to (destination pointer).        │
│ +0x10    │ LENGTH    │ How many words to transfer.                     │
│ +0x14    │ STRIDE    │ Address stride between transfers.               │
│ +0x18    │ CONFIG    │ Transfer configuration bits.                    │
└──────────┴───────────┴──────────────────────────────────────────────────┘

┌─────────────────────────────────────────────────────────────────────────┐
│  7-SEGMENT (axi4_seg7_slave.v) — Base: 0x8000_4000                     │
│  PURPOSE: Drive 8 hex digits on the DE2-115 display.                  │
├──────────┬───────────┬──────────────────────────────────────────────────┤
│ +0x00    │ DISP_LO   │ Write hex value → auto-decoded to segments.    │
│ +0x04    │ DISP_HI   │ Upper 4 digits hex value.                      │
│ +0x08    │ RAW_LO    │ Direct segment control (bypass decoder).        │
│ +0x0C    │ RAW_HI    │ Direct segment control upper digits.            │
│ +0x10    │ MODE      │ 0=hex decode mode, 1=raw segment mode.         │
│ +0x14    │ EN        │ Digit enable mask.                              │
└──────────┴───────────┴──────────────────────────────────────────────────┘
```

---

## LAYER 5: SOFTWARE PSEUDOCODE — WHAT THE C CODE DOES
```
┌─────────────────────────────────────────────────────────────────────────┐
│  BOOT SEQUENCE (crt0.s → main.c)                                      │
├─────────────────────────────────────────────────────────────────────────┤
│                                                                       │
│  _start:                          // Entry point, runs on power-on     │
│    sp = __stack_top               // Set stack pointer to end of DMEM  │
│    for addr in [__bss_start, __bss_end]:                               │
│        *(addr) = 0               // Zero-init all uninitialized globals│
│    setup_trap_vector(mtvec)      // Point mtvec to our trap handler    │
│    enable_interrupts(MIE=1)      // Turn on global interrupt enable    │
│    call main()                   // Jump to C application              │
│    loop_forever()                // If main() returns, hang here       │
│                                                                       │
│  main():                                                               │
│    uart_init()                   // Set baud divider = CLK/115200      │
│    npu_init()                    // Reset DMA done flag                 │
│    dht_init()                    // Set GPIO[4] direction to OUTPUT     │
│    print("NeuralRV Edge AI Booted!")                                   │
│                                                                       │
│    loop forever:                                                       │
│      temp, hum = dht_read()      // 1-Wire bit-bang: pull low 18ms,   │
│                                  //   release, read 40 bits of data    │
│      if read failed: print("Retry"); continue                         │
│                                                                       │
│      input[16] = {temp, hum, 0, 0, ...}  // Pack into NPU input array│
│                                                                       │
│      output[2] = run_anomaly_model(input) // Calls npu_dense_layer()  │
│        // INSIDE npu_dense_layer():                                    │
│        //   1. Pack weights into npu_payload[] buffer (4 INT8 per word)│
│        //   2. Pack activations into npu_payload[]                     │
│        //   3. DMA burst: npu_payload[] → NPU hardware (0x8000_3000)  │
│        //   4. Custom RISC-V instruction: __asm__(".word 0x0000000B") │
│        //   5. WFI (sleep until DMA done interrupt wakes us)           │
│        //   6. DMA burst: NPU output → tile_out[] (read back results) │
│        //   7. Accumulate partial_sums[] in software                   │
│        //   8. Repeat for each 4×4 tile of the weight matrix          │
│        //   9. Add bias, apply ReLU, store to output Y[]              │
│                                                                       │
│      if output[1] > output[0]:   // Anomaly score > Normal score      │
│        print("WARNING: ANOMALY DETECTED!")                             │
│      else:                                                             │
│        print("Status: ALL CLEAR")                                      │
│                                                                       │
│      delay(2 seconds)            // DHT11 needs 1s+ between reads     │
│                                                                       │
└─────────────────────────────────────────────────────────────────────────┘
```

---

## LAYER 6: LINKER MEMORY MAP (link.ld)
```
  0x0000_0000 ┌──────────────────┐
              │     IMEM (32KB)  │  .text (code) + .rodata (strings, const arrays)
              │   Instruction    │  WHY: Code lives here. CPU fetches from here.
              │     Memory       │  Boot ROM. Loaded from program.hex at synthesis.
  0x0000_7FFF └──────────────────┘

  0x2000_0000 ┌──────────────────┐
              │     DMEM (512B)  │  .data (initialized globals) + .bss (zeroed globals)
              │   Data Memory    │  WHY: Variables, stack, heap live here.
              │   Stack ↓ grows  │  __stack_top = ORIGIN(DMEM) + LENGTH(DMEM)
  0x2000_01FF └──────────────────┘

  0x4000_0000 ┌──────────────────┐
              │  SDRAM (256MB)   │  External DDR. For large data, model weights, etc.
              │  (via AXI4       │  WHY: BRAM is tiny. SDRAM gives us real memory.
              │   SDRAM Bridge)  │
  0x4FFF_FFFF └──────────────────┘

  0x8000_0000 ┌──────────────────┐
              │  MMIO Peripherals│  GPIO, UART, Timer, NPU, 7-Seg, DMA
              │  (addr[31]=1     │  WHY: L1 D-Cache BYPASSES these addresses.
              │   → cache bypass)│  Hardware registers must never be cached.
  0x8000_6FFF └──────────────────┘
```
