// de2_gpio_demo -- raw-CSR C on the nrv_soc DE2-115 SoC (litex/boards/de2_115_nrv.py).
// Switches -> red LEDs, KEY0 presses counted on the 7-seg, one npu_v2 CFU MAC4 on the green LEDs.
// All register accessors come from the LiteX-generated <generated/csr.h>. For the
// Arduino-style API use the SDK instead: make -C sdk TARGET=litex BOARD=de2_115 APP=...
// GPIO pin map: out 0..8 = LEDG, 9..26 = LEDR; in 0..17 = SW, 28..31 = KEY (pressed = 1).
#include <stdio.h>
#include <stdint.h>
#include <generated/csr.h>
#include <generated/soc.h>

static const uint8_t seg_lut[16] = {            // active-high a..g (the gateware inverts)
    0x3F,0x06,0x5B,0x4F,0x66,0x6D,0x7D,0x07,0x7F,0x6F,0x77,0x7C,0x39,0x5E,0x79,0x71 };

static void seg7_show_hex(uint32_t v) {
    uint32_t lo = 0, hi = 0;
    for (int d = 0; d < 4; d++) {
        lo |= (uint32_t)seg_lut[(v >> (4 * d)) & 0xF] << (8 * d);
        hi |= (uint32_t)seg_lut[(v >> (4 * d + 16)) & 0xF] << (8 * d);
    }
    nrv_seg7_lo_write(lo);
    nrv_seg7_hi_write(hi);
}

#ifdef NRV_HAS_CFU
static inline int32_t cfu_mac4_first(uint32_t x, uint32_t w) {  // npu_v2: funct3=0, funct7=1 (clear)
    uint32_t r; __asm__ volatile(".insn r 0x0B, 0, 1, %0, %1, %2" : "=r"(r) : "r"(x), "r"(w)); return (int32_t)r;
}
#endif

int main(void) {
    uint32_t presses = 0, last = 0;
    printf("NeuralRV nrv_soc DE2-115 GPIO demo\n");
    nrv_gpio_oe_write(0x07FFFFFF);                      // pins 0..26 = LEDs (outputs)
    uint32_t ledg = 0;
#ifdef NRV_HAS_CFU
    ledg = (uint32_t)cfu_mac4_first(0x01020304, 0x01010101) & 0x1FF;   // 1+2+3+4 = 10 (x_zp = 0)
#endif
    while (1) {
        // switches are inputs 0..17, but pins 0..17 are outputs here -> read the switches via a
        // second view: make pins 0..17 inputs for one read, then restore.
        nrv_gpio_oe_write(0x07FC0000);                  // pins 0..17 inputs, 18..26 outputs
        uint32_t in = nrv_gpio_in_read();
        nrv_gpio_oe_write(0x07FFFFFF);
        uint32_t sw = in & 0x3FFFF, key0 = (in >> 28) & 1;
        if (key0 && !last) presses++;
        last = key0;
        nrv_gpio_out_write((ledg & 0x1FF) | (sw << 9));
        seg7_show_hex(presses);
    }
    return 0;
}
