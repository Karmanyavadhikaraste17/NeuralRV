/**
 * @file HardwareSerial.h
 * @brief Serial (UART0) object, 8N1, polled or IRQ-buffered RX.
 */
#ifndef HARDWARE_SERIAL_H
#define HARDWARE_SERIAL_H

#include "Print.h"

class HardwareSerial : public Print {
public:
    /** Set the baud rate. Pass rx_irq=true to buffer RX in a 64-byte ring from the UART IRQ. */
    void begin(unsigned long baud, bool rx_irq = false);
    void end();
    int available();
    int read();
    int peek();
    int availableForWrite() { return 1; }
    void flush() override;
    size_t write(uint8_t c) override;
    using Print::write;
    operator bool() const { return true; }
private:
    int m_peek = -1;
};

extern HardwareSerial Serial;

#endif /* HARDWARE_SERIAL_H */
