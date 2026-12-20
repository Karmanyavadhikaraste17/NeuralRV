/**
 * ============================================================================
 * @file soc.h
 * @brief Master System-on-Chip (SoC) Memory Map and Hardware Register Definitions
 *
 * @details
 * This header defines the complete physical memory map, peripheral base addresses,
 * control/status registers, bitfields, and low-level MMIO accessor macros for the
 * NeuralRV dual-core RV32IM SoC.
 *
 * Complete SoC Memory Map (AXI4 Interconnect 13-Slave Address Space):
 * ----------------------------------------------------------------------------
 *  Base Address  | End Address   | Peripheral / Memory Block
 * ---------------+---------------+--------------------------------------------
 *  0x0000_0000   | 0x0000_7FFF   | Instruction Memory (IMEM / BootROM, 32 KB)
 *  0x2000_0000   | 0x2000_FFFF   | Data Memory (DMEM BRAM, 64 KB)
 *  0x4000_0000   | 0x4FFF_FFFF   | External SDRAM Subsystem (256 MB Space)
 *  0x8000_0000   | 0x8000_0FFF   | GPIO Controller (Direction, In, Out)
 *  0x8000_1000   | 0x8000_1FFF   | UART Controller (115200 Baud, TX/RX FIFO)
 *  0x8000_2000   | 0x8000_2FFF   | 64-bit RISC-V Machine Timer (MTIME/MTIMECMP)
 *  0x8000_3000   | 0x8000_3FFF   | NPU Systolic Array (Ping-Pong SRAM + CTRL)
 *  0x8000_4000   | 0x8000_4FFF   | 7-Segment Display Subsystem (HEX / Raw mode)
 *  0x8000_6000   | 0x8000_6FFF   | High-Speed Direct Memory Access (DMA) Engine
 * ----------------------------------------------------------------------------
 *
 * All register addresses and bitfield positions strictly match the Verilog RTL
 * definitions in `rtl/axi4_interconnect.v` and respective peripheral slave modules.
 * ============================================================================
 */

#ifndef SOC_H
#define SOC_H

#include <stdint.h>

/**
 * @name Volatile Register Access Macros
 * @{
 */
#define REG32(addr)     (*(volatile uint32_t *)(uintptr_t)(addr))   ///< Read/Write 32-bit volatile hardware register
#define REG16(addr)     (*(volatile uint16_t *)(uintptr_t)(addr))   ///< Read/Write 16-bit volatile hardware register
#define REG8(addr)      (*(volatile uint8_t  *)(uintptr_t)(addr))   ///< Read/Write 8-bit volatile hardware register
/** @} */

/* ============================================================================
 * GPIO Controller - Base 0x8000_0000
 * ============================================================================ */
/**
 * @name GPIO Controller Registers (Base: 0x8000_0000)
 * @{
 */
#define GPIO_BASE       0x80000000UL                                ///< GPIO MMIO Base Address
#define GPIO_DIR        REG32(GPIO_BASE + 0x00)                     ///< Direction Register: 1 = Output, 0 = Input
#define GPIO_OUT        REG32(GPIO_BASE + 0x04)                     ///< Output Data Register: Writes pin logic levels
#define GPIO_IN         REG32(GPIO_BASE + 0x08)                     ///< Synchronized Input Register: Reads external pins
/** @} */

/* ============================================================================
 * UART Controller - Base 0x8000_1000
 * ============================================================================ */
/**
 * @name UART Controller Registers and Status Flags (Base: 0x8000_1000)
 * @{
 */
#define UART_BASE       0x80001000UL                                ///< UART MMIO Base Address
#define UART_TX_DATA    REG32(UART_BASE + 0x00)                     ///< TX FIFO Data Register (Write Only)
#define UART_RX_DATA    REG32(UART_BASE + 0x04)                     ///< RX FIFO Data Register (Read Only)
#define UART_STATUS     REG32(UART_BASE + 0x08)                     ///< Line Status Register (Read Only)
#define UART_BAUD_DIV   REG32(UART_BASE + 0x0C)                     ///< Baud Rate Clock Divisor Register

#define UART_STATUS_TX_BUSY     (1 << 0)                            ///< Bit 0: Transmitter currently active
#define UART_STATUS_RX_VALID    (1 << 1)                            ///< Bit 1: RX FIFO has available data to read
#define UART_STATUS_TX_EMPTY    (1 << 2)                            ///< Bit 2: TX FIFO completely empty
#define UART_STATUS_TX_FULL     (1 << 3)                            ///< Bit 3: TX FIFO full (must stall writes)
#define UART_STATUS_RX_EMPTY    (1 << 4)                            ///< Bit 4: RX FIFO empty
#define UART_STATUS_RX_FULL     (1 << 5)                            ///< Bit 5: RX FIFO full
#define UART_STATUS_FRAME_ERR   (1 << 6)                            ///< Bit 6: Framing error detected
#define UART_STATUS_OVERRUN     (1 << 7)                            ///< Bit 7: Receiver overrun error
/** @} */

/* ============================================================================
 * RISC-V Standard Timer - Base 0x8000_2000
 * ============================================================================ */
/**
 * @name RISC-V Timer Registers (Base: 0x8000_2000)
 * @{
 */
#define TIMER_BASE          0x80002000UL                            ///< Timer MMIO Base Address
#define TIMER_MTIME_LO      REG32(TIMER_BASE + 0x00)                ///< 64-bit Real-Time Counter MTIME [31:0]
#define TIMER_MTIME_HI      REG32(TIMER_BASE + 0x04)                ///< 64-bit Real-Time Counter MTIME [63:32]
#define TIMER_MTIMECMP_LO   REG32(TIMER_BASE + 0x08)                ///< Timer Compare Threshold MTIMECMP [31:0]
#define TIMER_MTIMECMP_HI   REG32(TIMER_BASE + 0x0C)                ///< Timer Compare Threshold MTIMECMP [63:32]
/** @} */

/* ============================================================================
 * NPU Systolic Array Accelerator - Base 0x8000_3000
 * ============================================================================ */
/**
 * @name NPU Accelerator Registers and Ping-Pong Memory Map (Base: 0x8000_3000)
 * @details
 * Hardware Buffer Layout (1 KB per buffer):
 *   0x8000_3000 - 0x8000_33FF : Ping-Pong Buffer A (Weight, Act, Bias, Output)
 *   0x8000_3400 - 0x8000_37FF : Ping-Pong Buffer B (Weight, Act, Bias, Output)
 *   0x8000_3800               : NPU_CTRL Register
 *   0x8000_3804               : NPU_STATUS Register
 * @{
 */
#define NPU_BASE        0x80003000UL                                ///< NPU MMIO Base Address

/** @brief Macro computing the base address for Ping-Pong Buffer (0 = Buffer A, 1 = Buffer B) */
#define NPU_BUF_BASE(buf_id) (NPU_BASE + (((uint32_t)(buf_id)) << 10))

#define NPU_WEIGHT(buf, row) REG32(NPU_BUF_BASE(buf) + (((uint32_t)(row)) << 2))
#define NPU_ACT(buf)         REG32(NPU_BUF_BASE(buf) + 0x10)
#define NPU_BIAS(buf, col)   REG32(NPU_BUF_BASE(buf) + 0x14 + (((uint32_t)(col)) << 2))
#define NPU_OUT(buf, col)    REG32(NPU_BUF_BASE(buf) + 0x24 + (((uint32_t)(col)) << 2))

#define NPU_CTRL        REG32(NPU_BASE + 0x800)                     ///< Accelerator Control Register
#define NPU_STATUS      REG32(NPU_BASE + 0x804)                     ///< Accelerator Status Register

#define NPU_CTRL_START      (1 << 0)                                ///< Bit 0: Pulse 1 to launch systolic array execution
#define NPU_CTRL_BUF_SEL    (1 << 1)                                ///< Bit 1: Active buffer select (0=Buffer A, 1=Buffer B)
#define NPU_CTRL_EN_BIAS    (1 << 2)                                ///< Bit 2: Enable hardware bias vector addition
#define NPU_CTRL_EN_RELU    (1 << 3)                                ///< Bit 3: Enable hardware ReLU non-linear activation

#define NPU_STATUS_BUSY     (1 << 0)                                ///< Bit 0: 1 when systolic compute engine is running

/* Hardware Array Geometry */
#define NPU_ARRAY_SIZE  4                                           ///< Systolic Array Matrix Dimensions (4x4)
#define NPU_DATA_WIDTH  8                                           ///< Weight and Activation INT8 bitwidth
/** @} */

/**
 * @brief Pack four 8-bit signed integers (INT8) into a 32-bit machine word.
 *
 * Little-endian packing format:
 *   [31:24] = b3, [23:16] = b2, [15:8] = b1, [7:0] = b0.
 *
 * @param b0 Byte 0 (lowest byte, bits 7:0)
 * @param b1 Byte 1 (bits 15:8)
 * @param b2 Byte 2 (bits 23:16)
 * @param b3 Byte 3 (highest byte, bits 31:24)
 * @return Packed 32-bit word.
 */
static inline uint32_t pack_int8x4(int8_t b0, int8_t b1, int8_t b2, int8_t b3) {
    return (((uint32_t)(uint8_t)b3) << 24) |
           (((uint32_t)(uint8_t)b2) << 16) |
           (((uint32_t)(uint8_t)b1) <<  8) |
           (((uint32_t)(uint8_t)b0));
}

/* ============================================================================
 * 7-Segment Display Subsystem - Base 0x8000_4000
 * ============================================================================ */
/**
 * @name 7-Segment Display Controller Registers (Base: 0x8000_4000)
 * @{
 */
#define SEG7_BASE       0x80004000UL                                ///< 7-Segment Display MMIO Base Address
#define SEG7_DISP_LO    REG32(SEG7_BASE + 0x00)                     ///< Hexadecimal Display Digits 3..0
#define SEG7_DISP_HI    REG32(SEG7_BASE + 0x04)                     ///< Hexadecimal Display Digits 7..4
#define SEG7_RAW_LO     REG32(SEG7_BASE + 0x08)                     ///< Raw Segment Bitmask Digits 3..0
#define SEG7_RAW_HI     REG32(SEG7_BASE + 0x0C)                     ///< Raw Segment Bitmask Digits 7..4
#define SEG7_MODE       REG32(SEG7_BASE + 0x10)                     ///< Display Mode: 0 = Hardware Hex Decoder, 1 = Raw
#define SEG7_EN         REG32(SEG7_BASE + 0x14)                     ///< 8-bit Display Enable Mask (1 = on, 0 = off)
/** @} */

/* ============================================================================
 * Direct Memory Access (DMA) Controller - Base 0x8000_6000
 * ============================================================================ */
/**
 * @name DMA Controller Registers and Control Flags (Base: 0x8000_6000)
 * @{
 */
#define DMA_BASE        0x80006000UL                                ///< DMA Controller MMIO Base Address
#define DMA_CTRL        REG32(DMA_BASE + 0x00)                      ///< Control Register: Start and Interrupt Enable
#define DMA_STATUS      REG32(DMA_BASE + 0x04)                      ///< Status Register: Busy and Done (W1C)
#define DMA_SRC_ADDR    REG32(DMA_BASE + 0x08)                      ///< Source Memory Address (32-bit aligned)
#define DMA_DST_ADDR    REG32(DMA_BASE + 0x0C)                      ///< Destination Memory Address (32-bit aligned)
#define DMA_LENGTH      REG32(DMA_BASE + 0x10)                      ///< Burst Transfer Word Count
#define DMA_STRIDE      REG32(DMA_BASE + 0x14)                      ///< Address Step Stride between words
#define DMA_CONFIG      REG32(DMA_BASE + 0x18)                      ///< Operating Configuration and Channel Flags

#define DMA_CTRL_START  (1 << 0)                                    ///< Bit 0: Pulse 1 to begin burst DMA transfer
#define DMA_CTRL_IRQ_EN (1 << 1)                                    ///< Bit 1: Enable CPU external interrupt on completion
#define DMA_STATUS_BUSY (1 << 0)                                    ///< Bit 0: 1 when DMA transfer engine is active
#define DMA_STATUS_DONE (1 << 1)                                    ///< Bit 1: 1 on transfer complete (Write 1 to clear)
/** @} */

#endif /* SOC_H */

