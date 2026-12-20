/**
 * @file nrv_config.h  (TARGET=litex)
 * @brief Board configuration for the NeuralRV SDK on VexRiscv + LiteX (nrv_soc).
 * The clock comes from the LiteX-generated soc.h (CONFIG_CLOCK_FREQUENCY) of the BOARD.
 *
 * Pin map (litex/nrv_soc.py NrvGPIO): pin n as OUTPUT drives LED n, as INPUT reads input n.
 *   DE2-115: out 0..8 = LEDG0..8, out 9..26 = LEDR0..17; in 0..17 = SW0..17, in 28..31 = KEY0..3
 *   Arty A7: out 0..3 = LD4..7;  in 0..3 = SW0..3, in 28..31 = BTN0..3
 *   litex_sim: in 0..7 read 0xA5, in 8 toggles every 2^17 cycles (simulated button)
 */
#ifndef NRV_CONFIG_H
#define NRV_CONFIG_H
#include <generated/soc.h>

#ifndef NRV_CLK_HZ
#define NRV_CLK_HZ ((unsigned long)CONFIG_CLOCK_FREQUENCY)
#endif
#ifndef NRV_UART_BAUD
#define NRV_UART_BAUD 115200UL     /* fixed by the LiteX gateware (--uart-baudrate) */
#endif
#ifndef NRV_STDIO_CRLF
#define NRV_STDIO_CRLF 1
#endif
#ifndef NRV_UART_RX_RING
#define NRV_UART_RX_RING 64
#endif
#ifndef NRV_TRAP_VERBOSE
#define NRV_TRAP_VERBOSE 1
#endif

#define NRV_LED0        0
#define NRV_LED1        1
#define NRV_LED2        2
#define NRV_LED3        3
#define NRV_NUM_LEDS    4
#ifndef NRV_SENSOR_PIN
#define NRV_SENSOR_PIN  8   /* DE2-115: SW8 / sim: toggling input */
#endif
#define NRV_KEY0_PIN    28
#define NRV_NUM_GPIO    32
/* I2C = LiteX i2c0 hardware pads (DE2-115 GPIO[0]/GPIO[1], Arty PMOD JB 1/2) */
#define NRV_I2C_SCL_PIN 0
#define NRV_I2C_SDA_PIN 1
#endif
