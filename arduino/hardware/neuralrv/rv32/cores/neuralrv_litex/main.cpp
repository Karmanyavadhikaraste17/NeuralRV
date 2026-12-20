/**
 * @file main.cpp
 * @brief Arduino entry point: crt0 -> main() -> setup() once, loop() forever.
 */
#include "Arduino.h"

int main(void)
{
    init();
    setup();
    for (;;) {
        loop();
        yield();
    }
}
