/**
 * @file HardwareSerial.cpp
 * @brief Serial implementation on top of nrv_uart.
 */
#include "Arduino.h"

HardwareSerial Serial;

void HardwareSerial::begin(unsigned long baud, bool rx_irq)
{
    nrv_uart_init((uint32_t)baud);
    m_peek = -1;
    if (rx_irq)
        nrv_uart_rx_irq_enable();
}

void HardwareSerial::end()
{
    nrv_uart_flush();
    nrv_uart_rx_irq_disable();
}

int HardwareSerial::available()
{
    return nrv_uart_available() + (m_peek >= 0 ? 1 : 0);
}

int HardwareSerial::read()
{
    if (m_peek >= 0) {
        int c = m_peek;
        m_peek = -1;
        return c;
    }
    return nrv_uart_read();
}

int HardwareSerial::peek()
{
    if (m_peek < 0)
        m_peek = nrv_uart_read();
    return m_peek;
}

void HardwareSerial::flush()
{
    nrv_uart_flush();
}

size_t HardwareSerial::write(uint8_t c)
{
    nrv_uart_putc((char)c);
    return 1;
}
