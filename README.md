# RV32I 5-Stage Pipelined RISC-V SoC — Full AXI4

A complete, from-scratch 5-stage pipelined RV32I processor with a full
AXI4 bus fabric, memory-mapped peripherals (GPIO, UART, Timer), and
FPGA-ready integration. Designed as a production-quality proof of
concept that runs real RISC-V machine code on real hardware.

## Architecture

```
fpga_top_pipeline  (reset synchronizer + pin mapping)
└── soc_top_pipeline
    ├── cpu_core_pipeline     (5-stage: IF│ID│EX│MEM│WB)
    │   ├── control_unit      (opcode → control signals)
    │   ├── reg_file          (32×32-bit, negedge write)
    │   ├── imm_gen           (I/S/B/U/J immediate decode)
    │   ├── alu               (ADD/SUB/AND/OR/XOR/SLL/SRL/SRA/SLT/SLTU)
    │   └── axi4_data_master  (CPU MEM stage → AXI4 transactions)
    │
    ├── axi4_imem_slave       (instruction ROM, AXI4 burst read-only)
    │   └── imem              (BRAM, $readmemh loaded)
    │
    └── axi4_interconnect     (1→4 AXI4 router + DECERR default)
        ├── S0: axi4_dmem_slave   (data RAM, AXI4 burst, byte-enable)
        │       └── data_mem       (BRAM with WSTRB)
        ├── S1: axi4_gpio_slave   (GPIO, decoupled AW/W)
        │       └── gpio           (DIR/OUT/IN registers, 2-flop sync)
        ├── S2: axi4_uart_slave   (UART 8N1, TX/RX FIFOs)
        │       └── uart           (configurable baud, IRQ)
        └── S3: axi4_timer_slave  (RISC-V MTIME/MTIMECMP)
                └── timer          (64-bit free-running, IRQ)
```

## Memory Map

| Address Range           | Peripheral | Access |
|------------------------|------------|--------|
| `0x0000_0000–0x7FFF_FFFF` | Data RAM  | R/W    |
| `0x8000_0000` + 0x0–0xF   | GPIO      | R/W    |
| `0x8000_1000` + 0x0–0xF   | UART      | R/W    |
| `0x8000_2000` + 0x0–0xF   | Timer     | R/W    |
| Everything else            | DECERR    | —      |

### GPIO Registers (base: `0x8000_0000`)
| Offset | Name       | Access | Description |
|--------|-----------|--------|-------------|
| 0x0    | GPIO_DIR  | RW     | 1 = output  |
| 0x4    | GPIO_OUT  | RW     | Output value |
| 0x8    | GPIO_IN   | RO     | Synchronized input |

### UART Registers (base: `0x8000_1000`)
| Offset | Name      | Access | Description |
|--------|----------|--------|-------------|
| 0x0    | TX_DATA  | WO     | Write byte to TX FIFO |
| 0x4    | RX_DATA  | RO     | Read byte from RX FIFO |
| 0x8    | STATUS   | RO     | tx_busy, tx_empty, rx_valid, rx_empty, etc. |
| 0xC    | CTRL     | RW     | Baud divisor override |

### Timer Registers (base: `0x8000_2000`)
| Offset | Name        | Access | Description |
|--------|------------|--------|-------------|
| 0x0    | MTIME_LO   | RW     | Lower 32 bits of free-running counter |
| 0x4    | MTIME_HI   | RW     | Upper 32 bits |
| 0x8    | MTIMECMP_LO | RW    | Lower 32 bits of compare value |
| 0xC    | MTIMECMP_HI | RW    | Upper 32 bits (IRQ when MTIME ≥ MTIMECMP) |

## ISA Support

Full RV32I base integer instruction set including sub-word memory access:
- All R/I/S/B/U/J-type instructions
- `LB`, `LBU`, `LH`, `LHU`, `LW` (byte/halfword/word loads with sign/zero extension)
- `SB`, `SH`, `SW` (byte/halfword/word stores with proper byte-enable)
- `fence`/`ecall`/`ebreak` decode as no-ops

## Pipeline Features

- **5-stage classic pipeline**: IF → ID → EX → MEM → WB
- **Full data forwarding**: EX/MEM and MEM/WB paths with correct priority
- **Load-use hazard**: 1-cycle stall, qualified by `uses_rs1`/`uses_rs2`
- **Control hazard**: branches/jumps resolve in EX → 2-instruction flush
- **Variable-latency stall**: `mem_busy` freezes entire pipeline for slow AXI responses
- **Performance counters**: 64-bit cycle count and instruction count

## AXI4 Bus Features

- **Full AXI4 protocol** (not AXI4-Lite): ID tracking, burst support, all sideband signals
- **Burst-capable slaves**: data RAM and instruction ROM support INCR bursts
- **Latched W-channel routing**: interconnect latches slave select on AW handshake
- **DECERR default slave**: unmapped addresses return bus error (never hang)
- **Decoupled AW/W**: GPIO/UART/Timer slaves accept AW and W independently
- **Byte-enable writes**: `WSTRB` passed through from CPU to BRAM for SB/SH support

## Simulating

```bash
cd riscv_soc/sim
iverilog -o sim_pipeline.out -I ../rtl \
  ../rtl/alu.v ../rtl/imm_gen.v ../rtl/reg_file.v ../rtl/control_unit.v \
  ../rtl/cpu_core_pipeline.v ../rtl/data_mem.v ../rtl/imem.v ../rtl/gpio.v \
  ../rtl/uart.v ../rtl/timer.v ../rtl/rst_sync.v ../rtl/csr.v \
  ../rtl/axi4_data_master.v ../rtl/axi4_interconnect.v \
  ../rtl/axi4_dmem_slave.v ../rtl/axi4_imem_slave.v ../rtl/axi4_gpio_slave.v \
  ../rtl/axi4_uart_slave.v ../rtl/axi4_timer_slave.v ../rtl/axi4_npu_slave.v \
  ../rtl/npu_systolic_array.v ../rtl/branch_predictor.v ../rtl/mul_div_unit.v \
  ../rtl/soc_top_pipeline.v tb_soc_top_pipeline.v
vvp sim_pipeline.out
```

Expected output:
```
PASS: LEDs=0x3 with sensor=1
PASS: LEDs=0xC with sensor=0
Performance: NNNN cycles, NNNN instructions retired (CPI = X.XX)
Simulation complete.
```

## Targeting an FPGA

1. Add all `rtl/*.v` files to your project.
2. Set `fpga_top_pipeline` as the top module.
3. Ensure `program.hex` is visible at the path in `FIRMWARE_HEX`.
4. Map `clk_100mhz`, `btn_rst_n`, `led[3:0]`, `sensor_in`, `uart_txd`, `uart_rxd`.
5. Synthesize, implement, program.

## Software Toolchain

- `sw/assembler.py` — RV32I assembler (`program.s` → `program.hex`)
- `sw/emulate.py` — Python functional emulator for verification
- `sw/program.s` — Demo firmware (sensor polling, LED control)
- `sw/program.hex` — Pre-assembled machine code

## Evolution History

| Phase | What Changed |
|-------|-------------|
| 1     | Single-cycle RV32I + GPIO (combinational memory) |
| 2     | AXI4-Lite bus, BRAM memories, master bridge FSM |
| 3     | Burst-capable data slave, true AXI4 data port |
| 4     | 5-stage pipeline, pipelined instruction fetch |
| 5     | **Full AXI4 everywhere**, UART, Timer, reset sync, sub-word access, all bugs fixed, performance counters |
