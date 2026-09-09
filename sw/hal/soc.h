/* ===================================================================
 * soc.h - Hardware Abstraction Layer: Memory Map & Register Definitions
 *
 * This single header defines every hardware register in the SoC.
 * All addresses and bitfields are derived from the RTL source -
 * nothing is hardcoded or guessed.
 *
 * RISC-V SoC Memory Map:
 *   0x0000_0000 - 0x0000_0FFF : Data RAM (4 KB, via AXI4 D-port)
 *   0x8000_0xxx               : GPIO Controller
 *   0x8000_1xxx               : UART Controller
 *   0x8000_2xxx               : RISC-V Timer
 *   0x8000_3xxx               : NPU Systolic Array Accelerator
 * =================================================================== */
#ifndef SOC_H
#define SOC_H

#include <stdint.h>

/* ---- Volatile register access macros ---- */
#define REG32(addr)     (*(volatile uint32_t *)(addr))
#define REG16(addr)     (*(volatile uint16_t *)(addr))
#define REG8(addr)      (*(volatile uint8_t  *)(addr))

/* ===================================================================
 * GPIO Controller - Base 0x8000_0000
 * =================================================================== */
#define GPIO_BASE       0x80000000UL
#define GPIO_DIR        REG32(GPIO_BASE + 0x00)
#define GPIO_OUT        REG32(GPIO_BASE + 0x04)
#define GPIO_IN         REG32(GPIO_BASE + 0x08)

/* ===================================================================
 * UART Controller - Base 0x8000_1000
 * =================================================================== */
#define UART_BASE       0x80001000UL
#define UART_TX_DATA    REG32(UART_BASE + 0x00)
#define UART_RX_DATA    REG32(UART_BASE + 0x04)
#define UART_STATUS     REG32(UART_BASE + 0x08)
#define UART_BAUD_DIV   REG32(UART_BASE + 0x0C)

#define UART_STATUS_TX_BUSY     (1 << 0)
#define UART_STATUS_RX_VALID    (1 << 1)
#define UART_STATUS_TX_EMPTY    (1 << 2)
#define UART_STATUS_TX_FULL     (1 << 3)
#define UART_STATUS_RX_EMPTY    (1 << 4)
#define UART_STATUS_RX_FULL     (1 << 5)
#define UART_STATUS_FRAME_ERR   (1 << 6)
#define UART_STATUS_OVERRUN     (1 << 7)

/* ===================================================================
 * RISC-V Timer - Base 0x8000_2000
 * =================================================================== */
#define TIMER_BASE      0x80002000UL
#define TIMER_MTIME_LO      REG32(TIMER_BASE + 0x00)
#define TIMER_MTIME_HI      REG32(TIMER_BASE + 0x04)
#define TIMER_MTIMECMP_LO   REG32(TIMER_BASE + 0x08)
#define TIMER_MTIMECMP_HI   REG32(TIMER_BASE + 0x0C)

/* ===================================================================
 * NPU Systolic Array Accelerator - Base 0x8000_3000
 *
 * Phase 2 Memory Map:
 *   0x8000_3000 - 0x8000_33FF : Local RAM Buffer A (1 KB)
 *   0x8000_3400 - 0x8000_37FF : Local RAM Buffer B (1 KB)
 *   0x8000_3800               : CTRL Register
 *   0x8000_3804               : STATUS Register
 * =================================================================== */
#define NPU_BASE        0x80003000UL

// Macros to access internal SRAM offsets
// buf_id = 0 for Buffer A, 1 for Buffer B
#define NPU_BUF_BASE(buf_id) (NPU_BASE + ((buf_id) << 10))

#define NPU_WEIGHT(buf, row) REG32(NPU_BUF_BASE(buf) + ((row) << 2))
#define NPU_ACT(buf)         REG32(NPU_BUF_BASE(buf) + 0x10)
#define NPU_BIAS(buf, col)   REG32(NPU_BUF_BASE(buf) + 0x14 + ((col) << 2))
#define NPU_OUT(buf, col)    REG32(NPU_BUF_BASE(buf) + 0x24 + ((col) << 2))

#define NPU_CTRL        REG32(NPU_BASE + 0x800)
#define NPU_STATUS      REG32(NPU_BASE + 0x804)

// Control Flags
#define NPU_CTRL_START      (1 << 0)
#define NPU_CTRL_BUF_SEL    (1 << 1)
#define NPU_CTRL_EN_BIAS    (1 << 2)
#define NPU_CTRL_EN_RELU    (1 << 3)

#define NPU_STATUS_BUSY     (1 << 0)

/* ---- NPU array geometry (must match RTL parameters) ---- */
#define NPU_ARRAY_SIZE  4
#define NPU_DATA_WIDTH  8

/* ===================================================================
 * Utility: Pack 4 INT8 values into a 32-bit word
 * Layout: [byte3 | byte2 | byte1 | byte0]
 * =================================================================== */
static inline uint32_t pack_int8x4(int8_t b0, int8_t b1, int8_t b2, int8_t b3) {
    return ((uint32_t)(uint8_t)b3 << 24) |
           ((uint32_t)(uint8_t)b2 << 16) |
           ((uint32_t)(uint8_t)b1 <<  8) |
           ((uint32_t)(uint8_t)b0);
}

#endif /* SOC_H */
