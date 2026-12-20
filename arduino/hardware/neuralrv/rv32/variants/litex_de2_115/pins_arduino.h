/**
 * @file pins_arduino.h
 * @brief Pin map for NeuralRV on the Terasic DE2-115 (rtl/fpga_top_pipeline.v).
 *
 * | Arduino pin | GPIO bit | Board connection                         |
 * |-------------|----------|------------------------------------------|
 * | 0 (LED_BUILTIN, LED0) | OUT[0] | LEDG0                          |
 * | 1 (LED1)    | OUT[1]   | LEDG1                                    |
 * | 2 (LED2)    | OUT[2]   | LEDG2                                    |
 * | 3 (LED3)    | OUT[3]   | LEDG3                                    |
 * | 8 (PIN_SENSOR) | IN[8] | sensor_in (DHT11 data / switch, input only) |
 * | 4..7, 9..31 | -        | not routed to pins by the current top    |
 *
 * Extend fpga_top_pipeline.v (e.g. SW[17:0] -> gpio_in, LEDR[17:0] <- gpio_out)
 * and update this table to expose more pins.
 */
#ifndef PINS_ARDUINO_H
#define PINS_ARDUINO_H

#define NUM_DIGITAL_PINS 32
#define NUM_ANALOG_INPUTS 0

#define LED_BUILTIN 0
#define LED0 0
#define LED1 1
#define LED2 2
#define LED3 3
#define PIN_SENSOR 8

#define digitalPinIsValid(p) ((p) < NUM_DIGITAL_PINS)

#endif /* PINS_ARDUINO_H */
