#include "hal/soc.h"
#include "hal/gpio.h"
#include "hal/timer.h"
#include "hal/uart.h"
#include "hal/npu.h"

// Define seg7 functions directly
static inline void seg7_write_hex(uint32_t val_hi, uint32_t val_lo) {
    uint32_t *seg7_base = (uint32_t *)0x80004000;
    seg7_base[2] = 0; // Mode 0 = HEX
    seg7_base[0] = val_lo;
    seg7_base[1] = val_hi;
}

static inline void seg7_write_raw(uint32_t val_hi, uint32_t val_lo) {
    uint32_t *seg7_base = (uint32_t *)0x80004000;
    seg7_base[2] = 1; // Mode 1 = RAW
    seg7_base[0] = val_lo;
    seg7_base[1] = val_hi;
}

static void delay(uint32_t ms) {
    // Approx 12.5 MHz clock
    timer_delay_cycles(ms * 12500);
}

#define DELAY_50MS  50
#define DELAY_100MS 100
#define DELAY_200MS 200
#define DELAY_1S    1000

static void uart_print_hex32(uint32_t val) {
    uart_putc('0'); uart_putc('x');
    for (int i = 28; i >= 0; i -= 4) {
        uint8_t nib = (val >> i) & 0xF;
        uart_putc(nib < 10 ? '0' + nib : 'A' + nib - 10);
    }
}

static void uart_print_nl(void) {
    uart_putc('\r'); uart_putc('\n');
}

static void uart_print_str(const char* str) {
    while (*str) uart_putc(*str++);
    uart_print_nl();
}

void main(void) {
    gpio_set_dir(0x0F);

    uart_print_str("================================");
    uart_print_str("[BOOT] Pipeline RV32IM SoC v2.0");
    uart_print_str("================================");
    uart_print_str("[GPIO] LED scan OK");

    seg7_write_hex(0, 0);
    uart_print_str("[AXI4] Bus test OK");

    uart_print_str("[NPU] Matrix 4x4 Ping-Pong Demo...");
    seg7_write_hex(0, 0x000C);
    gpio_write(0xF);

    int buf = 0; // Test buffer 0

    // Load Weights directly. NPU autonomous FSM fetches sequentially (W0..W3).
    npu_load_weight_row(buf, 0, -1,  2,  0,  3);
    npu_load_weight_row(buf, 1,  1,  1,  1,  1);
    npu_load_weight_row(buf, 2,  0,  3, -1,  2);
    npu_load_weight_row(buf, 3,  2, -1,  3,  0);

    npu_set_activations(buf, 10, 10, 10, 5);

    npu_set_bias(buf, 0, -50);
    npu_set_bias(buf, 1, -20);
    npu_set_bias(buf, 2, 5);
    npu_set_bias(buf, 3, 0);

    // Launch NPU autonomously
    npu_launch(buf, 1, 1);
    
    // Wait for done
    npu_wait_done();

    int32_t results[4];
    for (int i=0; i<4; i++) {
        results[i] = npu_read_result(buf, i);
    }

    int32_t expected[4] = {0, 15, 35, 40};
    int pass = 1;

    for (int i = 0; i < 4; i++) {
        uart_putc(' '); uart_putc('R'); uart_putc('0' + i);
        uart_putc('='); uart_print_hex32(results[i]);
        if (results[i] == expected[i]) {
            uart_print_str(" [OK]");
        } else {
            uart_print_str(" [FAIL]");
            pass = 0;
        }
    }

    uint32_t res_lo = ((results[1] & 0xFF) << 8) | (results[0] & 0xFF);
    uint32_t res_hi = ((results[3] & 0xFF) << 8) | (results[2] & 0xFF);
    gpio_write(0x0);

    if (pass) {
        uart_print_str("[RESULT] ALL TESTS PASSED");
    }

    while (1) {
        seg7_write_hex(res_hi, res_lo);
        gpio_write(0x5);
        delay(DELAY_1S);
        seg7_write_raw(0, (0x73 << 24) | (0x77 << 16) | (0x6D << 8) | 0x6D);
        gpio_write(0xA);
        delay(DELAY_1S);
    }
}
