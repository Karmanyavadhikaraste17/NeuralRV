/**
 * @file nrv_config.h
 * @brief Board / build configuration for the NeuralRV SDK.
 *
 * Every value can be overridden from the command line, e.g.
 * `make APP=examples/blink CLK_HZ=50000000` passes `-DNRV_CLK_HZ=50000000`.
 */
#ifndef NRV_CONFIG_H
#define NRV_CONFIG_H

/**
 * System clock in Hz - the ONE place the SDK learns the clock (Makefile CLK_HZ=...
 * passes -DNRV_CLK_HZ). Must equal fpga_top_pipeline CLK_HZ (synth/NeuralRV_DE2_115.qsf
 * `set_parameter -name CLK_HZ`, ALTPLL output, default 25 MHz). Builds for the
 * pre-PLL top (CLOCK_50 / 4) need CLK_HZ=12500000.
 */
#ifndef NRV_CLK_HZ
#define NRV_CLK_HZ 25000000UL
#endif

/** Default UART baud rate used by crt0 / printf / Serial.begin() default. */
#ifndef NRV_UART_BAUD
#define NRV_UART_BAUD 115200UL
#endif

/** Translate '\n' into "\r\n" on stdout (printf/puts). */
#ifndef NRV_STDIO_CRLF
#define NRV_STDIO_CRLF 1
#endif

/** Size of the software RX ring buffer used when UART RX interrupts are enabled. */
#ifndef NRV_UART_RX_RING
#define NRV_UART_RX_RING 64
#endif

/** Print "Exception cause=.. mepc=.." on the UART when an unhandled trap occurs. */
#ifndef NRV_TRAP_VERBOSE
#define NRV_TRAP_VERBOSE 1
#endif

/** @name DE2-115 board wiring (rtl/fpga_top_pipeline.v) */
/** @{ */
#define NRV_LED0        0   /**< GPIO OUT[0] -> LEDG[0] */
#define NRV_LED1        1   /**< GPIO OUT[1] -> LEDG[1] */
#define NRV_LED2        2   /**< GPIO OUT[2] -> LEDG[2] */
#define NRV_LED3        3   /**< GPIO OUT[3] -> LEDG[3] */
#define NRV_NUM_LEDS    4
#define NRV_SENSOR_PIN  8   /**< GPIO IN[8]  <- sensor_in (input only on current top) */
#define NRV_NUM_GPIO    32
/** @} */

#endif /* NRV_CONFIG_H */
