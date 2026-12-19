// de2_gpio_demo -- "Arduino-style" C on the VexRiscv/LiteX DE2-115 SoC.
// Switches -> red LEDs, KEY presses counted on 7-seg, one CFU dot-product on green LEDs.
// All register accessors come from the LiteX-generated <generated/csr.h>.
#include <stdio.h>
#include <stdint.h>
#include <generated/csr.h>
#include <generated/soc.h>

static const uint8_t seg_lut[16] = {            // active-high a..g, inverted on output
    0x3F,0x06,0x5B,0x4F,0x66,0x6D,0x7D,0x07,0x7F,0x6F,0x77,0x7C,0x39,0x5E,0x79,0x71 };

static void seg7_show_hex(uint32_t v) {         // 8 digits x 7 bits, active-low
    uint64_t bits = 0;
    for (int d = 0; d < 8; d++)
        bits |= (uint64_t)(~seg_lut[(v >> (4 * d)) & 0xF] & 0x7F) << (7 * d);
    seg7_out_write(bits);                       // 56-bit CSR (LiteX splits it into words)
}

#ifdef NRV_HAS_CFU
static inline int32_t cfu_dot4(uint32_t x, uint32_t w) {   // op 1: acc = dot(x,w)
    uint32_t r; __asm__ volatile(".insn r 0x0B, 1, 0, %0, %1, %2" : "=r"(r) : "r"(x), "r"(w)); return (int32_t)r;
}
#endif

int main(void) {
    uint32_t presses = 0, last_keys = 0xF;
    printf("NeuralRV DE2-115 GPIO demo\n");
#ifdef NRV_HAS_CFU
    leds_g_out_write((uint32_t)cfu_dot4(0x01020304, 0x01010101) & 0x1FF);  // = 10
#endif
    while (1) {
        leds_r_out_write(switches_in_read());           // like digitalWrite(led, digitalRead(sw))
        uint32_t k = keys_in_read();                    // KEYs are active-low
        if ((last_keys & ~k) & 0x1) presses++;          // falling edge on KEY0
        last_keys = k;
        seg7_show_hex(presses);
    }
    return 0;
}
