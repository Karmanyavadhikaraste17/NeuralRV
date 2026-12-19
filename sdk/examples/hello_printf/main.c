/**
 * hello_printf - the "Hello, world" of NeuralRV.
 *
 * printf() goes to the UART (115200 8N1 by default). Open a serial terminal on the
 * DE2-115 RS-232 / USB-UART port to see the output.
 */
#include <stdio.h>
#include <neuralrv.h>

static const char *const k_board = "DE2-115";

int main(void)
{
    printf("Hello from NeuralRV!\n");
    printf("board=%s clk=%lu Hz baud=%lu\n", k_board,
           (unsigned long)NRV_CLK_HZ, (unsigned long)nrv_uart_get_baud());
    printf("mtime=%lu cycles, millis=%lu\n",
           (unsigned long)nrv_timer_now32(), (unsigned long)nrv_millis());
    int sum = 0;
    for (int i = 1; i <= 10; i++)
        sum += i * i;
    printf("sum of squares 1..10 = %d (expect 385)\n", sum);
    return sum == 385 ? 0 : 1;
}
