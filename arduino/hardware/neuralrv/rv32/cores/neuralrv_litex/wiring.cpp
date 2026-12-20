/**
 * @file wiring.cpp
 * @brief Arduino digital I/O, timing and helper functions for NeuralRV.
 */
#include "Arduino.h"

extern "C" {

void init(void)
{
    /* crt0 already programmed the UART baud; nothing else is required. */
}

void pinMode(uint8_t pin, uint8_t mode)
{
    nrv_gpio_mode(pin, mode == OUTPUT ? NRV_GPIO_OUTPUT : NRV_GPIO_INPUT);
}

void digitalWrite(uint8_t pin, uint8_t val)
{
    nrv_gpio_write(pin, val != LOW);
}

int digitalRead(uint8_t pin)
{
    return nrv_gpio_read(pin) ? HIGH : LOW;
}

void analogWrite(uint8_t pin, int val)
{
    pinMode(pin, OUTPUT);
    digitalWrite(pin, val >= 128 ? HIGH : LOW);   /* no PWM hardware */
}

int analogRead(uint8_t pin)
{
    (void)pin;
    return 0;                                     /* no ADC */
}

unsigned long millis(void) { return nrv_millis(); }
unsigned long micros(void) { return nrv_micros(); }
void delay(unsigned long ms) { nrv_delay_ms((uint32_t)ms); }
void delayMicroseconds(unsigned int us) { nrv_delay_us(us); }
void yield(void) {}

unsigned long pulseIn(uint8_t pin, uint8_t state, unsigned long timeout)
{
    uint32_t t0 = nrv_micros();
    while (digitalRead(pin) == state)             /* wait for any previous pulse to end */
        if (nrv_micros() - t0 > timeout) return 0;
    while (digitalRead(pin) != state)
        if (nrv_micros() - t0 > timeout) return 0;
    uint32_t start = nrv_micros();
    while (digitalRead(pin) == state)
        if (nrv_micros() - t0 > timeout) return 0;
    return nrv_micros() - start;
}

void shiftOut(uint8_t dataPin, uint8_t clockPin, uint8_t bitOrder, uint8_t val)
{
    for (int i = 0; i < 8; i++) {
        int b = (bitOrder == LSBFIRST) ? (val >> i) & 1 : (val >> (7 - i)) & 1;
        digitalWrite(dataPin, (uint8_t)b);
        digitalWrite(clockPin, HIGH);
        digitalWrite(clockPin, LOW);
    }
}

uint8_t shiftIn(uint8_t dataPin, uint8_t clockPin, uint8_t bitOrder)
{
    uint8_t v = 0;
    for (int i = 0; i < 8; i++) {
        digitalWrite(clockPin, HIGH);
        if (digitalRead(dataPin))
            v |= (bitOrder == LSBFIRST) ? (uint8_t)(1u << i) : (uint8_t)(1u << (7 - i));
        digitalWrite(clockPin, LOW);
    }
    return v;
}

/* ---------------- attachInterrupt: edge detection from the timer interrupt ---------------- */
static void (*s_isr[NUM_DIGITAL_PINS])(void);
static uint8_t  s_mode[NUM_DIGITAL_PINS];
static uint32_t s_watch, s_last;

static void pin_poll_tick(void)
{
    uint32_t now = NRV_GPIO_IN;
    uint32_t changed = (now ^ s_last) & s_watch;
    s_last = now;
    while (changed) {
        int pin = __builtin_ctz(changed);
        changed &= changed - 1u;
        int level = (now >> pin) & 1;
        uint8_t m = s_mode[pin];
        if (m == CHANGE || (m == RISING && level) || (m == FALLING && !level))
            if (s_isr[pin]) s_isr[pin]();
    }
}

void attachInterrupt(int interruptNum, void (*userFunc)(void), int mode)
{
    if (interruptNum < 0 || interruptNum >= NUM_DIGITAL_PINS)
        return;
    uint32_t irq = nrv_irq_save();
    s_isr[interruptNum] = userFunc;
    s_mode[interruptNum] = (uint8_t)mode;
    s_last = NRV_GPIO_IN;
    s_watch |= 1u << interruptNum;
    nrv_irq_restore(irq);
    nrv_timer_periodic(NRV_ARDUINO_PIN_IRQ_US, pin_poll_tick);
}

void detachInterrupt(int interruptNum)
{
    if (interruptNum < 0 || interruptNum >= NUM_DIGITAL_PINS)
        return;
    s_watch &= ~(1u << interruptNum);
    s_isr[interruptNum] = 0;
    if (!s_watch)
        nrv_timer_periodic(0, 0);
}

} /* extern "C" */

/* ---------------- math helpers ---------------- */
long map(long x, long in_min, long in_max, long out_min, long out_max)
{
    if (in_max == in_min)
        return out_min;
    return (x - in_min) * (out_max - out_min) / (in_max - in_min) + out_min;
}

static uint32_t s_rand = 1u;
void randomSeed(unsigned long seed) { if (seed) s_rand = (uint32_t)seed; }
long random(long howbig)
{
    if (howbig <= 0)
        return 0;
    s_rand ^= s_rand << 13; s_rand ^= s_rand >> 17; s_rand ^= s_rand << 5;   /* xorshift32 */
    return (long)(s_rand % (uint32_t)howbig);
}
long random(long howsmall, long howbig)
{
    return howsmall >= howbig ? howsmall : howsmall + random(howbig - howsmall);
}
