#!/usr/bin/env python3
"""
NeuralRV Neural Network AOT Compiler - thin CLI wrapper around compiler/nrvc.

    python neuralrv_compiler.py model.onnx --calib calib.npy -o build --name mymodel \
        [--int4-weights fc_exit] [--early-exit exit_logits 20]

Pipeline (see compiler/README.md):
  ONNX float model + calibration .npy
    -> per-channel int8 PTQ (TFLite scheme, CONTRACTS.md bit-exact requantization)
    -> op lowering (FC, Conv1D/2D, depthwise, pools, Add, Softmax, ArgMax; Relu/Relu6 fused)
    -> static arena memory planner (peak SRAM report)
    -> 4x4 NPU tiling report
    -> <name>.c / <name>.h calling only sw/nrv_nn (CPU kernels, or NPU with -DNRV_USE_NPU)
    -> <name>.qgraph.pkl for the bit-exact numpy golden model (compiler/nrvc/golden.py)

The previous single-file compiler (Gemm/MatMul/Relu only, per-tensor scale, no
requantization) was replaced by this package.
"""
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "compiler"))

from nrvc.cli import main  # noqa: E402

if __name__ == "__main__":
    raise SystemExit(main())
