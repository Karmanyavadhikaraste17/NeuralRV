/* nrv_hello - the smallest program that uses the systolic array. Nothing in it is about hardware. */
#include <nrv.h>
#include <nrv_print.h>          /* printf works too, but takes 2 to 6 KB of the 32 KB program memory */

static int8_t A[32][64], x[64];
static int    y[32];

int main(void)
{
    for (int i = 0; i < 32; i++)
        for (int k = 0; k < 64; k++)
            A[i][k] = (int8_t)(i - k);
    for (int k = 0; k < 64; k++)
        x[k] = (int8_t)(k % 7);

    nrv_matvec(y, A, x, 32, 64);        /* y = A * x */

    nrv_print("y[0] = ");
    nrv_print_int(y[0]);
    nrv_print(", y[31] = ");
    nrv_print_int(y[31]);
    nrv_print("\n");
    nrv_explain();
    return 0;
}
