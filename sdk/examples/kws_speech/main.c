/**
 * kws_speech - keyword spotting on real Google Speech Commands audio features.
 *
 * Model: DS-CNN-32 (7.2 k weights, 816 k MACs), trained on Speech Commands v0.02
 * (12 classes: silence, unknown, yes, no, up, down, left, right, on, off, stop, go),
 * 4-bit pointwise/FC weights and 8-bit activations, compiled by nrvc
 * (models/kws_dscnn/pretrained/dscnn32_w4). 92.53 % INT8 / 89.45 % W4A8 on the
 * official 5 688-clip test set.
 *
 *   make APP=examples/kws_speech             CPU kernels (sw/nrv_nn)
 *   make APP=examples/kws_speech USE_ARRAY=1 matrix products through libnrv (sw/nrv): on the
 *                                            systolic array if the chip has one (NRV_NPU_V2)
 *   make APP=examples/kws_speech USE_NPU=1   matmuls on the legacy 4x4 NPU
 *
 * Each stored clip (golden.h, real MFCC features) is classified and every logit is
 * checked against the nrvc numpy golden model. Last line: "KWS PASSED" / "KWS FAILED".
 */
#include <neuralrv.h>
#include <nrv_print.h>
#include "dscnn32_w4.h"
#include "golden.h"

static uint32_t rdcycle(void)
{
    uint32_t v;
    __asm__ volatile("csrr %0, mcycle" : "=r"(v));
    return v;
}

#ifndef MAX_CLIPS
#define MAX_CLIPS GOLDEN_N     /* -DMAX_CLIPS=1 for a quick simulation run */
#endif
#define NCLIP (MAX_CLIPS < GOLDEN_N ? MAX_CLIPS : GOLDEN_N)

int main(void)
{
#if defined(NRV_USE_NPU)
    nrv_print("kws_speech (DS-CNN-32 W4A8) on NPU (4x4) + CPU\n");
#elif defined(NRV_USE_ARRAY)
    nrv_print("kws_speech (DS-CNN-32 W4A8) through libnrv\n");
#else
    nrv_print("kws_speech (DS-CNN-32 W4A8) on CPU\n");
#endif
    int bad = 0, correct = 0;
    uint32_t sum = 0;
    for (int i = 0; i < NCLIP; i++) {
        int8_t out[KWS_NCLASS];
        uint32_t c0 = rdcycle();
        int cls = dscnn32_w4_run(golden_in[i], out, 0);
        uint32_t cyc = rdcycle() - c0;
        int ok = 1;
        for (int k = 0; k < KWS_NCLASS; k++)
            ok &= out[k] == golden_ref[i].out[k];
        bad += !ok;
        correct += cls == golden_ref[i].label;
        sum += cyc;
        nrv_print("clip"); nrv_print_u32((uint32_t)i, 1);
        nrv_print(": said \""); nrv_print(kws_class_name[(int)golden_ref[i].label]);
        nrv_print("\" -> heard \""); nrv_print(kws_class_name[cls]);
        nrv_print("\"  cycles="); nrv_print_u32(cyc, 1);
        nrv_print(ok ? "  bit-exact\n" : "  MISMATCH\n");
    }
    nrv_print("avg cycles/inference: "); nrv_print_u32(sum / NCLIP, 1);
    nrv_print(", "); nrv_print_u32((uint32_t)correct, 1); nrv_print(" of "); nrv_print_u32(NCLIP, 1);
    nrv_print(" clips recognised\n");
    nrv_print(bad ? "KWS FAILED\n" : "KWS PASSED\n");
    return bad;
}
