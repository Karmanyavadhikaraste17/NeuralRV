> **Dec 2026 note:** clocking, NPU size (4x4) and the address map were updated in the RTL; where this file disagrees with `docs/MEMORY_MAP.md` or `docs/RTL_FIXES.md`, those win.

# NeuralRV: Complete System Architecture Diagram

> Every module, every address, every wire — from FPGA pins down to pipeline registers.

---

## 1. FPGA Top-Level & Clock/Reset Tree

```mermaid
flowchart TD
    subgraph FPGA_PINS["🔌 DE2-115 FPGA External Pins"]
        direction LR
        CLK50["🕐 clk_50mhz\n50 MHz Crystal"]
        BTN["🔘 btn_rst_n\nKEY0 Reset"]
        LED["💡 led[3:0]\nLEDR Red LEDs"]
        SENSOR["📡 sensor_in\nGPIO[8] Digital"]
        TX_PIN["📤 uart_txd\nSerial TX"]
        RX_PIN["📥 uart_rxd\nSerial RX"]
        HEX_PINS["🔢 HEX0-HEX7\n8x 7-Segment"]
        DHT["🌡️ DHT_PIN\ninout GPIO[4]"]
    end

    subgraph CLK_RST["⏱️ Clock & Reset Conditioning"]
        direction TB
        DIV["ALTPLL u_pll\n(NEURALRV_USE_ALTPLL)"]
        CLK_SYS["clk_sys\nCLK_HZ (25 MHz default)"]
        RST50["rst_sync u_rst_50\n3-Stage Sync"]
        RST_SYS["rst_sync u_rst_sys\n3-Stage Sync"]
        RST_N["rst_n_sync\nClean Reset"]
    end

    CLK50 -->|"50 MHz"| DIV
    DIV -->|"c0 = CLK_HZ"| CLK_SYS
    CLK50 --> RST50
    BTN --> RST50
    CLK_SYS --> RST_SYS
    RST50 --> RST_SYS
    RST_SYS --> RST_N

    CLK_SYS --> SOC
    RST_N --> SOC

    subgraph SOC["🏗️ soc_top_pipeline"]
        direction TB
        SOC_INNER["Full SoC\n(See Diagram 2)"]
    end

    SOC -->|"gpio_out[3:0]"| LED
    SOC -->|"gpio_oe[4]"| DHT
    SENSOR -->|"gpio_in[8]"| SOC
    SOC -->|"uart_tx"| TX_PIN
    RX_PIN -->|"uart_rx"| SOC
    SOC -->|"hex0-hex7"| HEX_PINS

    style FPGA_PINS fill:#e3f2fd,stroke:#1565c0,stroke-width:3px
    style CLK_RST fill:#fff3e0,stroke:#e65100,stroke-width:2px
    style SOC fill:#e8f5e9,stroke:#2e7d32,stroke-width:3px
```

---

## 2. SoC Top-Level: Dual-Core + Arbitration + Interconnect

```mermaid
flowchart TD
    subgraph DUAL_CPU["🧠 Dual-Core RV32IM Processor Complex"]
        direction LR
        subgraph CPU0_BOX["CPU0 (u_cpu0)"]
            CPU0["cpu_core_pipeline\n5-Stage Pipeline\nRV32IM + CSR + NPU"]
        end
        subgraph CPU1_BOX["CPU1 (u_cpu1)"]
            CPU1["cpu_core_pipeline\n5-Stage Pipeline\nRV32IM + CSR + NPU"]
        end
    end

    subgraph IMEM_PAIR["📖 Private Instruction Memories"]
        direction LR
        IMEM0["axi4_imem_slave\nu_imem0\n32KB ROM\nprogram.hex"]
        IMEM1["axi4_imem_slave\nu_imem1\n32KB ROM\nprogram.hex"]
    end

    CPU0 -->|"M_I_AR*/R*\nI-Fetch Bus"| IMEM0
    CPU1 -->|"M_I_AR*/R*\nI-Fetch Bus"| IMEM1

    subgraph L1_ARB["🚦 Level-1 CPU Arbiter (u_cpu_arbiter)"]
        ARB1["axi4_arbiter\nFixed Priority:\nM1 > M0"]
    end

    CPU0 -->|"M0: M_D_AW/W/B/AR/R\nD-Cache Master"| ARB1
    CPU1 -->|"M1: M_D_AW/W/B/AR/R\nD-Cache Master"| ARB1

    subgraph COPROC["⚡ Coprocessor Engines"]
        direction LR
        DMA["axi4_dma\nu_dma\nBurst DMA Engine\n0x8000_6000"]
        USB["usb_controller\nu_usb\nUSB 2.0 Host\n0x6000_0000"]
    end

    CPU0 -->|"npu_start_pulse_0\ncustom_dma_src/dst/cfg"| DMA
    CPU1 -->|"npu_start_pulse_1\ncustom_dma_src/dst/cfg"| DMA

    subgraph L2_ARB["🚦 Level-2 Main Arbiter (u_main_arbiter)"]
        ARB2["axi4_arbiter\nFixed Priority:\nUSB > DMA > CPU"]
    end

    ARB1 -->|"M0: CPU_ARB_*\nLowest Priority"| ARB2
    DMA -->|"M1: DMA_M_*\nDMA Master Port"| ARB2
    USB -->|"M3: USB_M_*\nHighest Priority"| ARB2

    subgraph XBAR["🔀 AXI4 Interconnect (u_interconnect)\n13-Slave Address Decoder"]
        IC["axi4_interconnect\nAtomic Write/Read Locking\nBurst-Safe Routing"]
    end

    ARB2 -->|"MAIN_*\nSingle Master Port"| IC

    IC -->|"S0: 0x0000_0000"| DMEM
    IC -->|"S1: 0x8000_0000"| GPIO
    IC -->|"S2: 0x8000_1000"| UART
    IC -->|"S3: 0x8000_2000"| TIMER
    IC -->|"S4: 0x8000_3000"| NPU
    IC -->|"S5: 0x8000_4000"| SEG7
    IC -->|"S6: 0x6000_0000"| USB_S
    IC -->|"S7: 0x4000_0000"| SDRAM_BR
    IC -->|"S8: 0x9000_0000"| L2C
    IC -->|"S9: 0xA000_0000"| SD
    IC -->|"S10: 0xB000_0000"| ETH
    IC -->|"S11: 0xC000_0000"| SPI
    IC -->|"S12: 0xD000_0000"| MIPI

    subgraph PERIPH["📦 Peripheral Slaves"]
        direction TB
        DMEM["axi4_dmem_slave\nu_dmem\n32KB BRAM\n0x0000_0000-0x3FFF_FFFF"]
        GPIO["axi4_gpio_slave\nu_gpio\n32-bit Bidir I/O\n0x8000_0000-0x8000_0FFF"]
        UART["axi4_uart_slave\nu_uart\n115200 Baud\n0x8000_1000-0x8000_1FFF"]
        TIMER["axi4_timer_slave\nu_timer\n64-bit MTIME\n0x8000_2000-0x8000_2FFF"]
        NPU["axi4_npu_slave\nu_npu\nSystolic Array\n0x8000_3000-0x8000_3FFF"]
        SEG7["axi4_seg7_slave\nu_seg7\n8-Digit HEX\n0x8000_4000-0x8000_4FFF"]
        USB_S["usb_controller\nSlave Port\n0x6000_0000-0x6000_0FFF"]
        SDRAM_BR["axi4_sdram_bridge\nu_sdram_bridge\n256MB SDRAM\n0x4000_0000-0x5FFF_FFFF"]
        L2C["l2_cache_mesi\nu_l2\nMESI Stub\n0x9000_0000-0x9FFF_FFFF"]
        SD["sd_mmc_controller\nu_sd\nSD Card\n0xA000_0000"]
        ETH["eth_mac_controller\nu_eth\nEthernet\n0xB000_0000"]
        SPI["spi_qspi_controller\nu_spi\nSPI Flash\n0xC000_0000"]
        MIPI["mipi_csi2_rx\nu_mipi\nCamera\n0xD000_0000"]
    end

    SDRAM_BR -->|"req_valid/rw/addr\nreq_wdata/wstrb"| SDRAM_CTRL
    SDRAM_CTRL["sdram_controller\nu_sdram_controller\nNative SDR Interface"]

    TIMER -->|"timer_irq"| CPU0
    TIMER -->|"timer_irq"| CPU1
    UART -->|"uart_irq → ext_irq"| CPU0
    NPU -->|"npu_irq"| CPU0
    NPU -->|"npu_irq"| CPU1
    DMA -->|"dma_irq → npu_irq"| CPU0

    style DUAL_CPU fill:#e8eaf6,stroke:#283593,stroke-width:3px
    style IMEM_PAIR fill:#fce4ec,stroke:#b71c1c,stroke-width:2px
    style L1_ARB fill:#fff9c4,stroke:#f57f17,stroke-width:2px
    style COPROC fill:#f3e5f5,stroke:#6a1b9a,stroke-width:2px
    style L2_ARB fill:#fff9c4,stroke:#f57f17,stroke-width:2px
    style XBAR fill:#e0f7fa,stroke:#00695c,stroke-width:3px
    style PERIPH fill:#f1f8e9,stroke:#33691e,stroke-width:2px
```

---

## 3. CPU Pipeline Internals: 5-Stage Datapath

```mermaid
flowchart LR
    subgraph IF_STAGE["🟦 IF: Instruction Fetch"]
        direction TB
        PC["pc[31:0]\nProgram Counter"]
        PC_MUX["PC Mux Priority:\n1. trap_target\n2. ex_flush_target\n3. pred_target\n4. pc + 4"]
        ICACHE["l1_icache\nu_icache\n2-Way Set-Assoc\n16 Sets × 4 Words/Line"]
        BP["branch_predictor u_bp\nTournament Hybrid:\nLocal LHT[512] 2-bit\nGlobal PHT[512] gshare\nChoice CHS[512]\nBTB[64] direct-mapped\nGHR 8-bit"]
        PC --> ICACHE
        PC --> BP
        PC_MUX --> PC
    end

    subgraph IFID["IF/ID Reg"]
        direction TB
        IFID_R["ifid_valid\nifid_pc[31:0]\nifid_pc_plus4[31:0]\nifid_instr[31:0]\nifid_pred_taken\nifid_pred_target[31:0]\nifid_pred_valid"]
    end

    IF_STAGE --> IFID

    subgraph ID_STAGE["🟩 ID: Decode & Operand Read"]
        direction TB
        CTRL["control_unit u_ctrl\nMain Decoder + ALU Decoder\n→ reg_write, mem_write,\nbranch, jump, alu_ctrl[3:0],\nresult_src[1:0], mul_div,\ncsr_we, npu_triggers"]
        IMM["imm_gen u_imm\nI/S/B/U/J-Type\nSign Extension"]
        REGF["reg_file u_regs\n32×32-bit GPRs\nDual-Read Async\nWrite on negedge clk\nx0 Hardwired Zero"]
        HAZ["Hazard Detection:\nload_use_hazard\nnpu_wait_stall\n→ pipeline_stall\n→ stall_ifid"]
    end

    IFID --> ID_STAGE

    subgraph IDEX["ID/EX Reg"]
        direction TB
        IDEX_R["idex_valid, idex_pc[31:0]\nidex_rd1/rd2[31:0]\nidex_imm[31:0]\nidex_rs1_a/rs2_a/rd_a[4:0]\nidex_funct3[2:0]\nidex_alu_ctrl[3:0]\nidex_alu_src_a[1:0]\nidex_alu_src_b\nidex_result_src[1:0]\nidex_reg/mem_write\nidex_branch/jump/jump_reg\nidex_mul_div\nidex_pred_taken/valid/target\nidex_csr_we, is_mret, is_ecall\nidex_npu_start/swap_trigger"]
    end

    ID_STAGE --> IDEX

    subgraph EX_STAGE["🟨 EX: Execute & Branch Resolve"]
        direction TB
        FWD["Forwarding Unit:\nfwd_a/fwd_b [1:0]\n2'b10 → EX/MEM bypass\n2'b01 → MEM/WB bypass\n2'b00 → ID/EX register"]
        ALU["alu u_alu\nADD/SUB/AND/OR/XOR\nSLL/SRL/SRA/SLT/SLTU\n→ result[31:0]\n→ zero, lt, ltu flags"]
        MULDIV["mul_div_unit u_muldiv\nMUL/MULH/MULHSU/MULHU\nDIV/DIVU/REM/REMU\n1-cycle mul, 32-step div"]
        CSR["csr u_csr\nmstatus/mie/mtvec\nmscratch/mepc/mcause/mip\nCSRRW/CSRRS/CSRRC\nTrap Entry/MRET Return\n→ trap_take, trap_target"]
        BR_RES["Branch Resolution:\nex_actual_taken vs pred_taken\nex_actual_target vs pred_target\n→ ex_mispredict → ex_flush"]
    end

    IDEX --> EX_STAGE

    subgraph EXMEM["EX/MEM Reg"]
        direction TB
        EXMEM_R["exmem_valid\nexmem_exec_result[31:0]\nexmem_store_data[31:0]\nexmem_alu_result_addr[31:0]\nexmem_rd_a[4:0]\nexmem_funct3[2:0]\nexmem_result_src[1:0]\nexmem_reg/mem_write\nexmem_npu_start/swap\nexmem_dma_src/dst/cfg"]
    end

    EX_STAGE --> EXMEM

    subgraph MEM_STAGE["🟧 MEM: Memory Access"]
        direction TB
        DCACHE["l1_dcache u_dcache\n2-Way Set-Assoc\n16 Sets × 4 Words/Line\nWrite-Through Policy\nMMIO Bypass: addr[31]=1\n→ cpu_rdata, cpu_done"]
        ALIGN["Store Align:\nmem_wdata_aligned\nmem_wstrb[3:0]\nSB/SH/SW byte replication"]
        LOAD["Load Extend:\nLB/LBU/LH/LHU/LW\nSign/Zero Extension\n→ load_result[31:0]"]
        NPU_PULSE["NPU Sideband:\nnpu_start_pulse\nnpu_swap_pulse"]
    end

    EXMEM --> MEM_STAGE

    subgraph MEMWB["MEM/WB Reg"]
        direction TB
        MEMWB_R["memwb_valid\nmemwb_result[31:0]\nmemwb_rd_a[4:0]\nmemwb_reg_write"]
    end

    MEM_STAGE --> MEMWB

    subgraph WB_STAGE["🟥 WB: Write-Back & Retire"]
        direction TB
        WB_MUX["Result Mux:\n00 → ALU/CSR/MulDiv\n01 → load_result\n10 → PC+4 (link)\n11 → CSR read"]
        WB_WRITE["→ reg_file Write Port\nwa = memwb_rd_a\nwd = memwb_result\nwe = memwb_reg_write"]
        PERF["perf_cycle[63:0] ++\nperf_instr[63:0] ++\n(on memwb_valid)"]
    end

    MEMWB --> WB_STAGE

    WB_STAGE -.->|"MEM/WB Forward\nmemwb_result"| FWD
    MEM_STAGE -.->|"EX/MEM Forward\nexmem_exec_result"| FWD
    EX_STAGE -.->|"ex_flush\nFlush IF/ID + ID/EX"| IF_STAGE
    CSR -.->|"trap_take / mret_take\n→ trap_target"| PC_MUX
    BR_RES -.->|"ex_flush_target"| PC_MUX
    BP -.->|"pred_target"| PC_MUX
    EX_STAGE -.->|"Training Update:\nupdate_en, update_taken\nupdate_target, update_pc"| BP

    style IF_STAGE fill:#bbdefb,stroke:#1565c0,stroke-width:2px
    style ID_STAGE fill:#c8e6c9,stroke:#2e7d32,stroke-width:2px
    style EX_STAGE fill:#fff9c4,stroke:#f57f17,stroke-width:2px
    style MEM_STAGE fill:#ffe0b2,stroke:#e65100,stroke-width:2px
    style WB_STAGE fill:#ffcdd2,stroke:#b71c1c,stroke-width:2px
    style IFID fill:#e1f5fe,stroke:#0277bd
    style IDEX fill:#e8f5e9,stroke:#2e7d32
    style EXMEM fill:#fffde7,stroke:#f57f17
    style MEMWB fill:#fbe9e7,stroke:#bf360c
```

---

## 4. NPU Subsystem: Systolic Array + DMA + Double Buffer

```mermaid
flowchart TD
    subgraph NPU_SUB["🤖 Neural Processing Unit Subsystem"]
        direction TB

        subgraph NPU_SLAVE["axi4_npu_slave (0x8000_3000 - 0x8000_3FFF)"]
            direction LR
            NPU_AXI["AXI4 Slave\nInterface\nAW/W/B/AR/R"]
            NPU_CTRL_REG["Control Reg (+0x800)\nBit 0: Start\nBit 1: Buf Select\nBit 2: Bias Enable\nBit 3: ReLU Enable"]
            NPU_STATUS_REG["Status Reg (+0x804)\nBit 0: Busy"]
        end

        subgraph DOUBLE_BUF["Ping-Pong Double Buffer SRAM"]
            direction LR
            BUFA["Buffer A (Base +0x000)\nWeights: +0x00 (4×32b)\nAct: +0x10 (32b)\nBias: +0x14 (4×32b)\nOut: +0x24 (4×32b)"]
            BUFB["Buffer B (Base +0x400)\nWeights: +0x00 (4×32b)\nAct: +0x10 (32b)\nBias: +0x14 (4×32b)\nOut: +0x24 (4×32b)"]
        end

        subgraph SYSTOLIC["npu_systolic_array"]
            direction TB
            SA["4×4 INT8 MAC Array\nARRAY_SIZE = 4\nDATA_WIDTH = 8\nACCUM_WIDTH = 32\n\nActivations: ReLU/LeakyReLU/Sigmoid\nSparsity Skip: enable_sparsity\n\n→ accum_out[127:0]\n→ out_valid"]
        end

        NPU_LOCAL["npu_local_ram\n2KB Dual-Bank SRAM"]
    end

    subgraph DMA_ENGINE["⚡ DMA Controller (u_dma)"]
        direction TB
        DMA_REGS["Register Map (0x8000_6000):\nCTRL (+0x00): Start, IRQ En\nSTATUS (+0x04): Busy, Done(W1C)\nSRC_ADDR (+0x08)\nDST_ADDR (+0x0C)\nLENGTH (+0x10)\nSTRIDE (+0x14)\nCONFIG (+0x18)"]
        DMA_FSM["Burst FSM:\nRead src → Write dst\nAuto-increment addressing"]
        DMA_MASTER["AXI4 Master Port\n→ u_main_arbiter M1"]
    end

    CPU_TRIGGER["CPU Custom Instruction\nOpcode 0x0001011\nfunct3=000: npu.start\nfunct3=001: npu.wait\nfunct3=010: npu.swap"]

    CPU_TRIGGER -->|"npu_start_pulse\ncustom_dma_src[31:0]\ncustom_dma_dst[31:0]\ncustom_dma_cfg[31:0]"| DMA_ENGINE
    DMA_ENGINE -->|"AXI4 Master Bursts\nRead/Write via Interconnect"| NPU_SLAVE
    NPU_AXI --> NPU_LOCAL
    NPU_LOCAL --> BUFA
    NPU_LOCAL --> BUFB
    BUFA -->|"weight_in[31:0]\nactivation_in[31:0]\nbias_in[127:0]"| SA
    BUFB -->|"weight_in[31:0]\nactivation_in[31:0]\nbias_in[127:0]"| SA
    SA -->|"accum_out[127:0]"| NPU_LOCAL
    SA -->|"out_valid → irq"| IRQ_OUT["npu_irq → CPU"]

    style NPU_SUB fill:#f3e5f5,stroke:#6a1b9a,stroke-width:3px
    style DMA_ENGINE fill:#fce4ec,stroke:#880e4f,stroke-width:2px
    style SYSTOLIC fill:#ede7f6,stroke:#4527a0,stroke-width:2px
    style DOUBLE_BUF fill:#f8bbd0,stroke:#c2185b,stroke-width:1px
```

---

## 5. Cache Hierarchy & Memory Subsystem

```mermaid
flowchart TD
    subgraph CACHE_HIER["🗄️ Cache Hierarchy"]
        direction TB

        subgraph L1I["L1 I-Cache (per core)"]
            IC["l1_icache\n2-Way Set-Associative\n16 Sets × 4 Words/Line\nTag[31:8] | Set[7:4] | Word[3:2] | Byte[1:0]\nRead-Only (Fetch)\n\ncpu_addr → cpu_rdata\ncpu_hit / cpu_miss"]
        end

        subgraph L1D["L1 D-Cache (per core)"]
            DC["l1_dcache\n2-Way Set-Associative\n16 Sets × 4 Words/Line\nWrite-Through Policy\nMMIO Bypass: addr[31]==1\n\ncpu_addr/wdata/wstrb\ncpu_we/cpu_re\n→ cpu_rdata, cpu_done\ncache_hit / cache_miss"]
        end

        subgraph L2["L2 Cache MESI Stub"]
            L2C["l2_cache_mesi\n0x9000_0000-0x9FFF_FFFF\nReturns 0xDEADBEEF\n(Future: Coherent Shared Cache)"]
        end
    end

    subgraph MEM_HIER["💾 Physical Memory"]
        direction LR
        IMEM_MEM["IMEM BRAM\n32KB per core\n(program.hex)\n0x0000_0000"]
        DMEM_MEM["DMEM BRAM\n32KB Shared\nByte-Enabled\n0x2000_0000"]
        SDRAM_MEM["SDR SDRAM\n256MB External\nBank/Row/Col Mapping\n0x4000_0000"]
    end

    IC -->|"AXI4 AR/R Master\nBurst Refill on Miss"| IMEM_MEM
    DC -->|"AXI4 AW/W/B/AR/R Master\nBurst Refill + Write-Through"| XBAR_REF["AXI4 Interconnect"]
    XBAR_REF --> DMEM_MEM
    XBAR_REF --> SDRAM_BRIDGE["axi4_sdram_bridge\nByte→Word Addr Translation\naddr[26:2] → 25-bit word"]
    SDRAM_BRIDGE --> SDRAM_CTRL["sdram_controller\nNative SDR Interface\nreq_valid/rw/addr/wdata"]
    SDRAM_CTRL --> SDRAM_MEM

    style CACHE_HIER fill:#e0f2f1,stroke:#004d40,stroke-width:3px
    style MEM_HIER fill:#efebe9,stroke:#3e2723,stroke-width:2px
    style L1I fill:#b2dfdb,stroke:#00695c
    style L1D fill:#b2dfdb,stroke:#00695c
```

---

## 6. Peripheral Register Maps & Address Decode

```mermaid
flowchart LR
    subgraph ADDR_MAP["📍 Complete Address Map"]
        direction TB

        subgraph GPIO_REG["GPIO (0x8000_0000)"]
            G0["DIR  +0x00\nDirection: 0=In, 1=Out"]
            G1["OUT  +0x04\nOutput Data Latch"]
            G2["IN   +0x08\nLive Pin State Read"]
        end

        subgraph UART_REG["UART (0x8000_1000)"]
            U0["TX_DATA  +0x00\nWrite: Send Byte"]
            U1["RX_DATA  +0x04\nRead: Receive Byte"]
            U2["STATUS   +0x08\nBit0:TX_BUSY Bit1:RX_VALID\nBit2:TX_EMPTY Bit3:TX_FULL\nBit4:RX_EMPTY Bit5:RX_FULL"]
            U3["BAUD_DIV +0x0C\nDivisor = CLK/BAUD"]
        end

        subgraph TIMER_REG["Timer (0x8000_2000)"]
            T0["MTIME_LO    +0x00\n64-bit Free-Running Counter"]
            T1["MTIME_HI    +0x04"]
            T2["MTIMECMP_LO +0x08\nCompare → timer_irq"]
            T3["MTIMECMP_HI +0x0C"]
        end

        subgraph NPU_REG["NPU (0x8000_3000)"]
            N0["Buffer A: +0x000-0x3FF\nBuffer B: +0x400-0x7FF"]
            N1["CTRL  +0x800\nBit0:Start Bit1:BufSel\nBit2:BiasEn Bit3:ReLU"]
            N2["STATUS +0x804\nBit0:Busy"]
        end

        subgraph SEG7_REG["7-Seg (0x8000_4000)"]
            S0["DISP_LO +0x00  DISP_HI +0x04\nHex Value Auto-Decode"]
            S1["RAW_LO  +0x08  RAW_HI  +0x0C\nDirect Segment Control"]
            S2["MODE +0x10  EN +0x14"]
        end

        subgraph DMA_REG["DMA (0x8000_6000)"]
            D0["CTRL    +0x00 Bit0:Start Bit1:IRQ_En"]
            D1["STATUS  +0x04 Bit0:Busy Bit1:Done(W1C)"]
            D2["SRC     +0x08"]
            D3["DST     +0x0C"]
            D4["LENGTH  +0x10"]
            D5["STRIDE  +0x14"]
            D6["CONFIG  +0x18"]
        end

        subgraph CSR_REG["CSR Registers (Privileged)"]
            C0["mstatus 0x300\nBit3:MIE Bit7:MPIE"]
            C1["mie     0x304\nBit7:MTIE Bit11:MEIE"]
            C2["mtvec   0x305\nTrap Vector Base"]
            C3["mscratch 0x340"]
            C4["mepc    0x341\nReturn Address"]
            C5["mcause  0x342\nTrap Cause Code"]
            C6["mip     0x344\nBit7:MTIP Bit11:MEIP"]
        end
    end

    style GPIO_REG fill:#c8e6c9,stroke:#2e7d32
    style UART_REG fill:#bbdefb,stroke:#1565c0
    style TIMER_REG fill:#fff9c4,stroke:#f57f17
    style NPU_REG fill:#e1bee7,stroke:#6a1b9a
    style SEG7_REG fill:#ffe0b2,stroke:#e65100
    style DMA_REG fill:#ffcdd2,stroke:#b71c1c
    style CSR_REG fill:#d1c4e9,stroke:#4527a0
```

---

## 7. Software Stack: From PyTorch → C → Hardware

```mermaid
flowchart TD
    subgraph SW_STACK["💻 Software Stack"]
        direction TB

        subgraph PYTORCH["🐍 PyTorch Layer"]
            MODEL["anomaly_model.py\nAnomalyDetector MLP\nLinear(16,16) → ReLU\nLinear(16,2)"]
            COMPILER["neuralrv_pytorch.py\nCustom Backend Compiler\nTrace → ONNX → C Arrays\nHardcoded (1,16) input shape"]
            MODEL --> COMPILER
            COMPILER --> COMPILED["compiled_model.c\nBaked INT8 Weights\nrun_anomaly_model()"]
        end

        subgraph C_LAYER["🔧 Bare-Metal C Application"]
            MAIN["main.c\nBoot → Init UART/NPU/DHT\nLoop: Read Sensor → NPU Infer\n→ Print Anomaly/Normal"]
            NPU_DRV["npu_driver.c / .h\nnpu_init()\nnpu_dense_layer()\n4×4 tiles (driver text said 16×16)\nDMA Burst + WFI"]
            DHT_DRV["hal/dht.c / .h\ndht_init()\ndht_read()\n1-Wire Bit-Bang\nGPIO_DIR Toggle"]
        end

        subgraph HAL_LAYER["🔩 HAL Drivers"]
            UART_DRV["hal/uart.c / .h\nuart_init()\nuart_putc() / uart_puts()\nuart_getc()"]
            GPIO_DRV["hal/gpio.h\nGPIO_DIR / GPIO_OUT / GPIO_IN\nDirect MMIO Macros"]
            TIMER_DRV["hal/timer.h\ntimer_get_mtime()\ntimer_delay_cycles()"]
            SOC_H["hal/soc.h\nAll Base Addresses\nAll Register Definitions\nREG32() Macro"]
            SEG7_DRV["hal/seg7.h\nseg7_write_hex()\nDirect Display Control"]
            NPU_HAL["hal/npu.c / .h\nLow-Level NPU Register Access\npack_int8x4()"]
        end

        subgraph BOOT["🚀 Boot Sequence"]
            CRT0["crt0.s\n_start Entry Point\nSet sp = __stack_top\nClear .bss\nCall main()"]
            BOOT_S["bootloader/boot.s\nTrap Vector Setup\nmtvec → trap_handler\nEnable MIE Interrupts"]
            LINKER["link.ld\nIMEM: 0x0000_0000 (32KB)\nDMEM: 0x2000_0000 (512B)\n.text/.rodata → IMEM\n.data/.bss → DMEM"]
        end
    end

    COMPILED --> MAIN
    MAIN --> NPU_DRV
    MAIN --> DHT_DRV
    NPU_DRV --> NPU_HAL
    NPU_DRV --> SOC_H
    DHT_DRV --> GPIO_DRV
    DHT_DRV --> TIMER_DRV
    UART_DRV --> SOC_H
    CRT0 --> MAIN
    BOOT_S --> CRT0

    style PYTORCH fill:#fff3e0,stroke:#e65100,stroke-width:2px
    style C_LAYER fill:#e8eaf6,stroke:#283593,stroke-width:2px
    style HAL_LAYER fill:#e0f2f1,stroke:#004d40,stroke-width:2px
    style BOOT fill:#fce4ec,stroke:#880e4f,stroke-width:2px
```

---

## 8. ALU Operations & Control Unit Decode Table

```mermaid
flowchart LR
    subgraph ALU_OPS["⚙️ ALU Operation Encodings (alu_ctrl[3:0])"]
        direction TB
        A0["0000: ADD  → a + b"]
        A1["0001: SUB  → a - b"]
        A2["0010: AND  → a & b"]
        A3["0011: OR   → a | b"]
        A4["0100: XOR  → a ^ b"]
        A5["0101: SLL  → a << b[4:0]"]
        A6["0110: SRL  → a >> b[4:0]"]
        A7["0111: SRA  → a >>> b[4:0]"]
        A8["1000: SLT  → signed(a) < signed(b)"]
        A9["1001: SLTU → unsigned(a) < unsigned(b)"]
    end

    subgraph BRANCH_COND["🔀 Branch Condition Resolution (funct3)"]
        direction TB
        B0["000: BEQ  → zero == 1"]
        B1["001: BNE  → zero == 0"]
        B2["100: BLT  → lt == 1"]
        B3["101: BGE  → lt == 0"]
        B4["110: BLTU → ltu == 1"]
        B5["111: BGEU → ltu == 0"]
    end

    subgraph MULDIV_OPS["✖️ MulDiv Operations (funct3)"]
        direction TB
        M0["000: MUL    → lower 32b of a×b"]
        M1["001: MULH   → upper 32b signed×signed"]
        M2["010: MULHSU → upper 32b signed×unsigned"]
        M3["011: MULHU  → upper 32b unsigned×unsigned"]
        M4["100: DIV    → signed a/b (32-step)"]
        M5["101: DIVU   → unsigned a/b"]
        M6["110: REM    → signed a%b"]
        M7["111: REMU   → unsigned a%b"]
    end

    style ALU_OPS fill:#e3f2fd,stroke:#1565c0,stroke-width:2px
    style BRANCH_COND fill:#fff9c4,stroke:#f57f17,stroke-width:2px
    style MULDIV_OPS fill:#fce4ec,stroke:#b71c1c,stroke-width:2px
```

---

## 9. Interrupt & Trap Flow

```mermaid
flowchart TD
    subgraph IRQ_SOURCES["📡 Interrupt Sources"]
        direction LR
        TMR_IRQ["timer_irq\nMTIME >= MTIMECMP\nmip[7] = MTIP"]
        UART_IRQ["uart_irq\nRX_VALID or TX_EMPTY\n→ ext_irq\nmip[11] = MEIP"]
        NPU_IRQ["npu_irq / dma_irq\nCompute Complete\nor DMA Done"]
    end

    subgraph CSR_EVAL["🔒 CSR Interrupt Evaluation"]
        MIE_CHECK["mstatus.MIE == 1?\nGlobal Interrupt Enable"]
        MEIE_CHECK["mie.MEIE & mip.MEIP?\nExternal IRQ Enabled & Pending"]
        MTIE_CHECK["mie.MTIE & mip.MTIP?\nTimer IRQ Enabled & Pending"]
        ANY_IRQ["any_interrupt =\nmstatus_mie & (meip | mtip)"]
    end

    subgraph TRAP_ENTRY["⚡ Trap Entry Sequence"]
        SAVE_PC["mepc ← commit_pc\n(Save Return Address)"]
        SAVE_STATUS["mstatus.MPIE ← mstatus.MIE\nmstatus.MIE ← 0\n(Disable Further IRQs)"]
        SET_CAUSE["mcause ←\n0x8000_000B (External IRQ)\n0x8000_0007 (Timer IRQ)\n0x0000_000B (ECALL)"]
        REDIRECT["pc ← mtvec[31:2] || 00\n(Jump to Trap Handler)"]
        FLUSH["Flush IF/ID + ID/EX\n(Kill Speculative Instructions)"]
    end

    subgraph TRAP_RETURN["🔓 MRET Return Sequence"]
        RESTORE["mstatus.MIE ← mstatus.MPIE\nmstatus.MPIE ← 1\n(Re-enable Interrupts)"]
        RETURN_PC["pc ← mepc\n(Return to Saved PC)"]
    end

    TMR_IRQ --> MTIE_CHECK
    UART_IRQ --> MEIE_CHECK
    NPU_IRQ -->|"Wakes npu.wait\nBarrier Stall"| CPU_WAKE["CPU Pipeline Resumes"]

    MTIE_CHECK --> ANY_IRQ
    MEIE_CHECK --> ANY_IRQ
    MIE_CHECK --> ANY_IRQ
    ANY_IRQ -->|"trap_take = 1"| SAVE_PC
    SAVE_PC --> SAVE_STATUS --> SET_CAUSE --> REDIRECT --> FLUSH

    MRET_INSTR["MRET Instruction\nin EX Stage"] -->|"mret_take = 1"| RESTORE --> RETURN_PC

    style IRQ_SOURCES fill:#ffecb3,stroke:#ff6f00,stroke-width:2px
    style CSR_EVAL fill:#e8eaf6,stroke:#283593,stroke-width:2px
    style TRAP_ENTRY fill:#ffcdd2,stroke:#b71c1c,stroke-width:2px
    style TRAP_RETURN fill:#c8e6c9,stroke:#2e7d32,stroke-width:2px
```
