/**
 * vibration_ee - bearing-fault classifier (1-D CNN, 1024-sample window, 4 classes)
 * with a confidence-based early exit, compiled by nrvc (models/vibration).
 *
 *   make APP=examples/vibration_ee            CPU kernels (sw/nrv_nn)
 *   make APP=examples/vibration_ee USE_NPU=1  matmuls on the 4x4 NPU
 *
 * For each stored window (golden.h, from the synthetic generator) the model runs
 * twice: with the default exit threshold (cheap path when the exit head is
 * confident) and with the exit disabled (full network). Both outputs are checked
 * bit-exactly against the nrvc numpy golden model and the cycles are printed.
 * Last line: "VIBRATION EE PASSED" / "VIBRATION EE FAILED".
 */
#include <stdio.h>
#include <neuralrv.h>
#include "vibnet_ee.h"
#include "golden.h"

static uint32_t rdcycle(void)
{
    uint32_t v;
    __asm__ volatile("csrr %0, mcycle" : "=r"(v));
    return v;
}

#ifndef MAX_WIN
#define MAX_WIN GOLDEN_N       /* -DMAX_WIN=1 for a quick simulation run */
#endif
#define NWIN (MAX_WIN < GOLDEN_N ? MAX_WIN : GOLDEN_N)

static int same4(const int8_t *a, const int8_t *b)
{
    return a[0] == b[0] && a[1] == b[1] && a[2] == b[2] && a[3] == b[3];
}

int main(void)
{
#ifdef NRV_USE_NPU
    printf("vibration_ee on NPU (4x4) + CPU\n");
#else
    printf("vibration_ee on CPU\n");
#endif
    int bad = 0, n_exit = 0;
    uint32_t sum_ee = 0, sum_full = 0;
    for (int i = 0; i < NWIN; i++) {
        int8_t out[4];
        nrv_exit_info_t info;

        vibnet_ee_exit_threshold = GOLDEN_THRESHOLD;
        uint32_t c0 = rdcycle();
        int cls = vibnet_ee_run(golden_in[i], out, &info);
        uint32_t c_ee = rdcycle() - c0;
        int ok = same4(out, golden_ref[i].out_ee) && info.exited == golden_ref[i].exited &&
                 cls == golden_ref[i].top1;

        int8_t outf[4];
        vibnet_ee_exit_threshold = 1 << 30;           /* never exit: full network */
        c0 = rdcycle();
        vibnet_ee_run(golden_in[i], outf, 0);
        uint32_t c_full = rdcycle() - c0;
        ok &= same4(outf, golden_ref[i].out_full);

        bad += !ok;
        n_exit += info.exited;
        sum_ee += c_ee;
        sum_full += c_full;
        printf("win%d label=%d: %s margin=%d class=%d  cycles adaptive=%lu full=%lu  %s\n", i,
               golden_ref[i].label, info.exited ? "EXIT@block1" : "full     ", info.margin, cls,
               (unsigned long)c_ee, (unsigned long)c_full, ok ? "bit-exact" : "MISMATCH");
    }
    printf("avg cycles/inference: adaptive %lu, full %lu (%d of %d windows exit early)\n",
           (unsigned long)(sum_ee / NWIN), (unsigned long)(sum_full / NWIN), n_exit, NWIN);
    printf(bad ? "VIBRATION EE FAILED\n" : "VIBRATION EE PASSED\n");
    return bad;
}
