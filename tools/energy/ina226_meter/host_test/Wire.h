/* Host mock of the Arduino core + Wire + an INA226 with a known load (see test_meter.py). */
#pragma once
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#define HIGH 1
#define LOW 0
#define INPUT_PULLUP 2
static uint32_t mock_us;
static uint32_t micros(void) { return mock_us += 15; }
static inline void delay(uint32_t ms) { mock_us += 1000 * ms; }
static void pinMode(int, int) {}
/* What the marker pin does. Milliseconds: left low by the last program; 1500 ms floating high (FPGA configuration);
 * the program pulls it low, warms up, sends 4 pulses of 10 ms, then 10 events of EVENT_MS with 300 ms idle before each. */
#ifndef EVENT_MS
#define EVENT_MS 137
#endif
static int marker_at(double ms)
{
  if (ms < 200) return 0;
  if (ms < 1700) return 1;
  ms -= 1800;
  if (ms < 0) return 0;
  if (ms < 80) return ((int)(ms / 10) & 1) == 0;
  ms -= 80;
  int n = (int)(ms / (300 + EVENT_MS));
  return n < 10 && ms - n * (300.0 + EVENT_MS) >= 300;
}
static int digitalRead(int) { mock_us += 3; return marker_at(mock_us / 1000.0); }
struct MockSerial {
  void begin(long) {}
  void print(const char *s) { fputs(s, stdout); }
  void print(char c) { putchar(c); }
  void print(long v) { printf("%ld", v); }
  void print(int v) { printf("%d", v); }
  void print(unsigned v) { printf("%u", v); }
  void print(unsigned long v) { printf("%lu", v); }
  template <class T> void println(T v) { print(v); putchar('\n'); }
} Serial;
/* 12 V, shunt 100 mOhm: idle 200 mA (2.4 W), busy 250 mA (3.0 W). Like the chip, a register holds the average over the
 * last finished conversion of 8.8 ms, and conversions run on their own clock. */
struct MockWire {
  uint8_t reg; uint8_t q[2]; int n;
  void begin() {}
  void setClock(long) {}
  void beginTransmission(int) { n = 0; }
  void write(uint8_t b) { if (n++ == 0) reg = b; }
  int endTransmission(bool = true) { return 0; }
  int requestFrom(int, int) {
    mock_us += 100;
    double conv = 8.8 * 1.013, end = (long)(mock_us / 1000.0 / conv) * conv, busy = 0;
    for (int i = 0; i < 100; i++) busy += marker_at(end - conv + conv * i / 100) / 100.0;
    uint16_t v = reg == 0x01 ? (uint16_t)((200 + 50 * busy) * 100 * 2 / 5) : (uint16_t)(12000 * 4 / 5);
    q[0] = v >> 8; q[1] = v & 255; n = 0; return 2;
  }
  int read() { return q[n++]; }
} Wire;
