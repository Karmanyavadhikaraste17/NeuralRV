/**
 * hw_selftest - checks the Dec 2026 RTL additions from C:
 *   1. byte / halfword stores to GPIO, SEG7, TIMER (AXI WSTRB honoured)
 *   2. illegal-instruction trap (mcause 2, mepc = faulting instruction)
 *   3. NPU-done interrupt through the PLIC-lite (TIMER+0x100) -> MEIP, on the legacy array and on the NPU v2
 *   4. DMA-done interrupt through the PLIC-lite
 *   5. UART sticky error flags are write-1-to-clear
 *      (simulation: feed >8 RX bytes without reading -> OVERRUN)
 * Prints "hw_selftest: N failures" and "HW SELFTEST PASSED" when all pass.
 *
 * Simulation: make APP=examples/hw_selftest sim   (sdk/sim/run_all.sh feeds +uart_in)
 */
#include <stdio.h>
#include <neuralrv.h>
#include <nrv_vmm.h>

static unsigned g_fail;
static void check(const char *what, int ok)
{
    printf("  %-34s %s\n", what, ok ? "ok" : "FAIL");
    if (!ok)
        g_fail++;
}

/* ------------------------------------------------------------ traps */
static volatile uint32_t g_trap_cause, g_trap_epc;
static uint32_t on_trap(uint32_t mcause, uint32_t mepc, uint32_t *regs)
{
    (void)regs;
    g_trap_cause = mcause;
    g_trap_epc = mepc;
    return mepc + 4;                       /* skip the faulting word */
}

static volatile uint32_t g_ext_irqs, g_ext_seen;
static void on_ext(void)
{
    uint32_t p = nrv_irq_ext_pending() & nrv_irq_ext_enabled();
    g_ext_seen |= p;
    g_ext_irqs++;
    if (p & NRV_IRQ_SRC_NPU) {
        if (nrv_vmm_present())
            NRV_VMM_REG(NRV_STATUS) = NRV_ST_DONE;      /* the NPU v2 holds its line until this */
        nrv_irq_ext_clear(NRV_IRQ_SRC_NPU);
    }
    if (p & NRV_IRQ_SRC_DMA)
        NRV_DMA_STATUS = NRV_DMA_STATUS_DONE_Msk;   /* W1C, drops the level */
}

static volatile uint32_t dma_src[8] = {1, 2, 3, 4, 5, 6, 7, 8};
static volatile uint32_t dma_dst[8];

int main(void)
{
    printf("hw_selftest\n");

    /* 1. sub-word MMIO stores ------------------------------------------ */
    NRV_GPIO_OUT = 0x11223344u;
    *(volatile uint8_t *)(NRV_GPIO_BASE + NRV_GPIO_OUT_OFFSET + 1) = 0xAB;
    check("GPIO sb lane 1", NRV_GPIO_OUT == 0x1122AB44u);
    *(volatile uint16_t *)(NRV_GPIO_BASE + NRV_GPIO_OUT_OFFSET + 2) = 0xBEEF;
    check("GPIO sh upper half", NRV_GPIO_OUT == 0xBEEFAB44u);
    NRV_GPIO_OUT = 0;

    NRV_SEG7_RAW_LO = 0x01020304u;
    *(volatile uint8_t *)(NRV_SEG7_BASE + NRV_SEG7_RAW_LO_OFFSET + 3) = 0x7F;
    check("SEG7 sb digit 3", NRV_SEG7_RAW_LO == 0x7F020304u);

    NRV_TIMER_MTIMECMP_HI = 0xFFFFFFFFu;
    NRV_TIMER_MTIMECMP_LO = 0xFFFFFFFFu;
    *(volatile uint8_t *)(NRV_TIMER_BASE + NRV_TIMER_MTIMECMP_LO_OFFSET) = 0x12;
    check("TIMER sb mtimecmp", NRV_TIMER_MTIMECMP_LO == 0xFFFFFF12u);
    NRV_TIMER_MTIMECMP_LO = 0xFFFFFFFFu;

    /* 2. illegal instruction ------------------------------------------- */
    nrv_trap_attach(on_trap);
    uint32_t pc_ill;
    __asm__ volatile("auipc %0, 0\n\t"
                     "addi  %0, %0, 8\n\t"
                     ".word 0x00000000\n\t"       /* all-zero = illegal */
                     : "=&r"(pc_ill)::"memory");
    check("illegal instr -> mcause 2", g_trap_cause == 2u);
    check("illegal instr -> mepc exact", g_trap_epc == pc_ill);
    nrv_trap_attach(0);

    /* 3. NPU done -> MEIP ---------------------------------------------- */
    nrv_irq_attach(NRV_IRQ_EXTERNAL, on_ext);
    nrv_irq_ext_clear(NRV_IRQ_SRC_NPU);
    nrv_irq_ext_enable(NRV_IRQ_SRC_NPU | NRV_IRQ_SRC_DMA);
    nrv_irq_enable(NRV_IRQ_EXTERNAL);
    nrv_irq_global_enable();
    static const int8_t W[4][4] = {{1, 0, 0, 0}, {0, 1, 0, 0}, {0, 0, 1, 0}, {0, 0, 0, 1}};
    static const int8_t x[4] = {5, -6, 7, -8};
    int32_t y[4];
    nrv_npu_tile4(W, x, 0, y);
    if (nrv_vmm_present())                              /* the driver polls; run its job once more with the interrupt */
        NRV_VMM_REG(NRV_CTRL) = NRV_CTRL_START | NRV_CTRL_CLEAR_ACC | NRV_CTRL_IRQ_EN;
    for (volatile int i = 0; i < 200 && !(g_ext_seen & NRV_IRQ_SRC_NPU); i++) {
    }
    check("NPU done raised MEIP", (g_ext_seen & NRV_IRQ_SRC_NPU) != 0);
    check("NPU result", y[0] == 5 && y[1] == -6 && y[2] == 7 && y[3] == -8);

    /* 4. DMA done -> MEIP ---------------------------------------------- */
    NRV_DMA_STATUS = NRV_DMA_STATUS_DONE_Msk;
    NRV_DMA_SRC = (uint32_t)(uintptr_t)dma_src;
    NRV_DMA_DST = (uint32_t)(uintptr_t)dma_dst;
    NRV_DMA_LENGTH = 8;
    NRV_DMA_CONFIG = 8;
    NRV_DMA_SRC_STRIDE = 0;
    NRV_DMA_DST_STRIDE = 0;
    NRV_DMA_ROW_COUNT = 1;
    NRV_DMA_CTRL = NRV_DMA_CTRL_START_Msk | NRV_DMA_CTRL_IRQ_EN_Msk;
    for (volatile int i = 0; i < 2000 && !(g_ext_seen & NRV_IRQ_SRC_DMA); i++) {
    }
    check("DMA done raised MEIP", (g_ext_seen & NRV_IRQ_SRC_DMA) != 0);
    check("DMA copied data", dma_dst[0] == 1 && dma_dst[7] == 8);
    nrv_irq_disable(NRV_IRQ_EXTERNAL);
    nrv_irq_ext_enable(NRV_IRQ_SRC_UART);               /* back to reset default */

    /* 5. UART W1C error flags ------------------------------------------ */
    uint32_t t0 = nrv_timer_now32();
    while (!nrv_uart_errors() && (uint32_t)(nrv_timer_now32() - t0) < 4000000u) {
    }
    uint32_t e = nrv_uart_errors();
    if (e) {
        nrv_uart_clear_errors();
        check("UART overrun flagged", (e & NRV_UART_STATUS_OVERRUN_Msk) != 0);
        check("UART W1C clears flags", nrv_uart_errors() == 0);
    } else {
        printf("  (no UART RX traffic: overrun check skipped)\n");
    }
    while (nrv_uart_available())
        (void)nrv_uart_read();

    printf("hw_selftest: %u failures, %lu ext irqs\n", g_fail, (unsigned long)g_ext_irqs);
    if (!g_fail)
        printf("HW SELFTEST PASSED\n");
    return (int)g_fail;
}
