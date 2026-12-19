/**
 * @file boot_main.c
 * @brief NeuralRV UART BootROM, protocol v2 (ack + CRC32) with v1 compatibility.
 *
 * Build:  make -C sdk APP=../sw/bootloader      (or: make -C sw bootloader)
 * Host:   tools/flash_uart.py  (see its docstring for the wire protocol)
 *
 * v2: "NRV2" -> 'R''2' ; header {addr,size,crc32,flags} -> 'H' | 'E'code ;
 *     64-byte chunks each acked with 'K' ; 'C' crc32 'O'|'X' ; optional jump.
 * v1: EF BE AD DE, size, raw bytes -> stored at 0x4000_0000, then jump (no acks).
 *
 * Load windows accepted: DMEM 0x2000_4000-0x2000_5FFF (data only: DMEM is not
 * executable on the current RTL) and SDRAM 0x4000_0000-0x5FFF_FFFF.
 * Current RTL limitation: instruction fetch only reaches the private IMEM, so a
 * jump into a loaded image cannot run it yet (needs a writable IMEM / fetch path).
 */
#include <stdint.h>
#include <neuralrv.h>

#define V2_CHUNK 64u

/* Must not overlap this program's own DMEM (data/bss/stack); see neuralrv.ld. */
#define DMEM_LOAD_LO 0x20004000u
#define DMEM_LOAD_HI 0x20006000u
#define SDRAM_LO     0x40000000u
#define SDRAM_HI     0x60000000u

static uint32_t crc32_update(uint32_t crc, uint8_t b)
{
    static const uint32_t k[16] = {
        0x00000000, 0x1DB71064, 0x3B6E20C8, 0x26D930AC, 0x76DC4190, 0x6B6B51F4, 0x4DB26158, 0x5005713C,
        0xEDB88320, 0xF00F9344, 0xD6D6A3E8, 0xCB61B38C, 0x9B64C2B0, 0x86D3D2D4, 0xA00AE278, 0xBDBDF21C};
    crc ^= b;
    crc = (crc >> 4) ^ k[crc & 15u];
    crc = (crc >> 4) ^ k[crc & 15u];
    return crc;
}

static uint8_t rx(void)
{
    return (uint8_t)nrv_uart_getc();
}

static uint32_t rx32(void)
{
    uint32_t v = rx();
    v |= (uint32_t)rx() << 8;
    v |= (uint32_t)rx() << 16;
    v |= (uint32_t)rx() << 24;
    return v;
}

static void tx32(uint32_t v)
{
    for (int i = 0; i < 4; i++)
        nrv_uart_putc((char)(v >> (8 * i)));
}

static int window_ok(uint32_t addr, uint32_t size)
{
    uint32_t end = addr + size;
    if (end < addr || (addr & 3u))
        return 0;
    return (addr >= DMEM_LOAD_LO && end <= DMEM_LOAD_HI) || (addr >= SDRAM_LO && end <= SDRAM_HI);
}

static void jump_to(uint32_t addr)
{
    nrv_uart_flush();
    ((void (*)(void))(uintptr_t)addr)();
}

static void boot_v2(void)
{
    nrv_uart_puts("R2");
    uint32_t addr = rx32(), size = rx32(), crc_host = rx32(), flags = rx32();
    if (!window_ok(addr, size)) {
        nrv_uart_putc('E');
        nrv_uart_putc(size > 0x20000000u ? 1 : 2);
        return;
    }
    nrv_uart_putc('H');
    volatile uint8_t *dst = (volatile uint8_t *)(uintptr_t)addr;
    uint32_t crc = 0xFFFFFFFFu;
    for (uint32_t i = 0; i < size; i++) {
        uint8_t b = rx();
        dst[i] = b;
        crc = crc32_update(crc, b);
        if ((i % V2_CHUNK) == V2_CHUNK - 1u || i == size - 1u)
            nrv_uart_putc('K');
    }
    crc = ~crc;
    nrv_uart_putc('C');
    tx32(crc);
    nrv_uart_putc(crc == crc_host ? 'O' : 'X');
    nrv_gpio_port_write(crc == crc_host ? 0x1u : 0xFu);
    if (crc == crc_host && (flags & 1u))
        jump_to(addr);
}

static void boot_v1(void)
{
    uint32_t size = rx32();
    nrv_uart_puts("Size received. Downloading payload to SDRAM...\r\n");
    volatile uint8_t *sdram = (volatile uint8_t *)SDRAM_LO;
    for (uint32_t i = 0; i < size; i++)
        sdram[i] = rx();
    nrv_uart_puts("\r\nDownload complete. Jumping to 0x40000000...\r\n");
    jump_to(SDRAM_LO);
}

int main(void)
{
    nrv_gpio_port_dir(0xFu);
    nrv_gpio_port_write(0x8u);                     /* LEDG3: bootloader waiting */
    nrv_uart_puts("\r\nNeuralRV BootROM v2 (UART 115200 8N1). Waiting for NRV2/v1 magic...\r\n");
    uint32_t w = 0;
    for (;;) {
        w = (w >> 8) | ((uint32_t)rx() << 24);     /* sliding 4-byte window */
        if (w == 0x3256524Eu)                      /* "NRV2" */
            boot_v2();
        else if (w == 0xDEADBEEFu)                 /* EF BE AD DE */
            boot_v1();
        else
            continue;
        w = 0;
        nrv_gpio_port_write(0x8u);
    }
}
