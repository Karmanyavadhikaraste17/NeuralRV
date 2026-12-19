#!/usr/bin/env python3
"""Random-weight build test for the DS-CNN KWS model: ONNX -> nrvc -> C, bit-exact vs golden on
100 inputs (reference kernels and emulated-NPU kernels), rv32im cross-build + size report.
(No Speech Commands download needed; see train.py for real training.)"""
import json
import os
import sys
import numpy as np
import torch

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, ".."))
sys.path.insert(0, HERE)
import common  # noqa: E402
from model import DSCNN, N_FRAMES, N_MFCC  # noqa: E402
from nrvc import golden  # noqa: E402


def main(n=100):
    torch.manual_seed(0)
    m = DSCNN()
    # non-trivial BN statistics so folding is exercised
    for mod in m.modules():
        if isinstance(mod, torch.nn.BatchNorm2d):
            mod.running_mean.uniform_(-0.2, 0.2)
            mod.running_var.uniform_(0.5, 2.0)
            mod.weight.data.uniform_(0.5, 1.5)
            mod.bias.data.uniform_(-0.2, 0.2)
    out = os.path.join(HERE, "build")
    os.makedirs(out, exist_ok=True)
    path = os.path.join(out, "dscnn_random.onnx")
    common.export_onnx(m, (1, N_FRAMES, N_MFCC), path)
    rng = np.random.default_rng(0)
    calib = (rng.standard_normal((64, 1, N_FRAMES, N_MFCC)) * 3).astype(np.float32)
    r = common.compile_model(path, calib, out, name="kws_dscnn")
    Q = r["Q"]
    xs = [golden.quantize_input(Q, calib[i % 64]) for i in range(n // 2)] + \
         [rng.integers(-128, 128, size=Q.tensors[Q.input]["shape"]) for _ in range(n - n // 2)]
    be = common.c_bitexact(out, "kws_dscnn", Q, xs)
    sz = common.rv32_build(out, "kws_dscnn")
    szn = common.rv32_build(out, "kws_dscnn", npu=True)
    print(f"[kws] bit-exact {be}")
    print(f"[kws] rv32 model {sz['model']}  nrv_nn .text {sz['lib']['text']}  linked={sz['linked']}")
    print(f"[kws] rv32 +NPU model {szn['model']}  nrv_nn .text {szn['lib']['text']}  linked={szn['linked']}")
    res = dict(params=r["report"]["params"], macs=r["report"]["macs"], arena=r["plan"]["arena"],
               bitexact=be, rv32=sz, rv32_npu=szn, note="random weights (build/bit-exact test only)")
    with open(os.path.join(out, "results.json"), "w") as f:
        json.dump(res, f, indent=1)
    ok = all(v[0] == v[1] for v in be.values())
    print("PASS" if ok else "FAIL")
    return 0 if ok else 1


if __name__ == "__main__":
    raise SystemExit(main())
