/**
 * @file Arduino.h
 * @brief Arduino API for the NeuralRV RV32IM SoC (DE2-115), built on the NeuralRV SDK.
 *
 * Supported: pinMode/digitalWrite/digitalRead, delay/delayMicroseconds/millis/micros,
 * Serial (UART0), attachInterrupt (emulated: pins are sampled every
 * NRV_ARDUINO_PIN_IRQ_US microseconds from the timer interrupt, the RTL has no GPIO
 * interrupts), random(), map(), constrain(), bit helpers, noInterrupts()/interrupts().
 * Not available on this hardware: analogRead (no ADC), real PWM (analogWrite is a
 * threshold at 128), tone(), EEPROM, Wire/SPI.
 */
#ifndef ARDUINO_H
#define ARDUINO_H

#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>
#include <string.h>
#include <stdlib.h>
#include <math.h>
#include <ctype.h>
#include <stdio.h>
#include "neuralrv.h"
#include "pins_arduino.h"

#define ARDUINO_ARCH_NEURALRV 1

#define HIGH 0x1
#define LOW  0x0

#define INPUT         0x0
#define OUTPUT        0x1
#define INPUT_PULLUP  0x2   /**< no pull-ups in the RTL: behaves like INPUT */

#define CHANGE  1
#define FALLING 2
#define RISING  3

#define DEC 10
#define HEX 16
#define OCT 8
#define BIN 2

#define PI         3.1415926535897932384626433832795
#define HALF_PI    1.5707963267948966192313216916398
#define TWO_PI     6.283185307179586476925286766559
#define DEG_TO_RAD 0.017453292519943295769236907684886
#define RAD_TO_DEG 57.295779513082320876798154814105

#define LSBFIRST 0
#define MSBFIRST 1

typedef uint8_t byte;
typedef bool boolean;
typedef unsigned int word;

#define PROGMEM
#define PSTR(s) (s)
#define F(s) (s)
#define pgm_read_byte(addr) (*(const uint8_t *)(addr))
#define pgm_read_word(addr) (*(const uint16_t *)(addr))
#define pgm_read_dword(addr) (*(const uint32_t *)(addr))

#define lowByte(w)  ((uint8_t)((w) & 0xff))
#define highByte(w) ((uint8_t)((w) >> 8))
#define bitRead(value, bit)  (((value) >> (bit)) & 0x01)
#define bitSet(value, bit)   ((value) |= (1UL << (bit)))
#define bitClear(value, bit) ((value) &= ~(1UL << (bit)))
#define bitToggle(value, bit) ((value) ^= (1UL << (bit)))
#define bitWrite(value, bit, bitvalue) ((bitvalue) ? bitSet(value, bit) : bitClear(value, bit))
#define bit(b) (1UL << (b))

#define interrupts()   nrv_irq_global_enable()
#define noInterrupts() nrv_irq_global_disable()

#define clockCyclesPerMicrosecond() (NRV_CLK_HZ / 1000000L)
#ifndef F_CPU
#define F_CPU NRV_CLK_HZ
#endif

#define digitalPinToInterrupt(p) (((p) < NUM_DIGITAL_PINS) ? (int)(p) : -1)
#define NOT_AN_INTERRUPT -1

#ifndef NRV_ARDUINO_PIN_IRQ_US
#define NRV_ARDUINO_PIN_IRQ_US 1000u
#endif

#ifdef __cplusplus
extern "C" {
#endif

void pinMode(uint8_t pin, uint8_t mode);
void digitalWrite(uint8_t pin, uint8_t val);
int digitalRead(uint8_t pin);
void analogWrite(uint8_t pin, int val);
int analogRead(uint8_t pin);
unsigned long millis(void);
unsigned long micros(void);
void delay(unsigned long ms);
void delayMicroseconds(unsigned int us);
void attachInterrupt(int interruptNum, void (*userFunc)(void), int mode);
void detachInterrupt(int interruptNum);
unsigned long pulseIn(uint8_t pin, uint8_t state, unsigned long timeout);
void shiftOut(uint8_t dataPin, uint8_t clockPin, uint8_t bitOrder, uint8_t val);
uint8_t shiftIn(uint8_t dataPin, uint8_t clockPin, uint8_t bitOrder);
void yield(void);
void init(void);

void setup(void);
void loop(void);

#ifdef __cplusplus
} /* extern "C" */

#include "HardwareSerial.h"

template <class T, class L> auto min(const T &a, const L &b) -> decltype((b < a) ? b : a) { return (b < a) ? b : a; }
template <class T, class L> auto max(const T &a, const L &b) -> decltype((b < a) ? b : a) { return (a < b) ? b : a; }
template <class T> T abs(const T &x) { return x > 0 ? x : -x; }
template <class T, class L, class H> T constrain(const T &x, const L &lo, const H &hi)
{ return x < lo ? lo : (x > hi ? hi : x); }
#define sq(x) ((x) * (x))
long map(long x, long in_min, long in_max, long out_min, long out_max);
long random(long howbig);
long random(long howsmall, long howbig);
void randomSeed(unsigned long seed);
#endif /* __cplusplus */

#endif /* ARDUINO_H */
