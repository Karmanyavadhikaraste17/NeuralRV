#!/usr/bin/env python3
"""Op-coverage tests: random-weight torch models -> ONNX -> nrvc -> host C (ref + emulated NPU)
must equal the numpy golden model bit-exactly on 200 inputs each; also reports
float-vs-int8 agreement (top-1 match and dequantised output SNR)."""
import os
import sys
import tempfile
import numpy as np
import torch
import torch.nn as nn

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import harness  # noqa: E402
from nrvc import compile_model, golden, qmath  # noqa: E402
from nrvc.quantize import run_float  # noqa: E402

torch.manual_seed(0)


class MLP(nn.Module):
    def __init__(self):
        super().__init__()
        self.f = nn.Sequential(nn.Linear(16, 24), nn.ReLU(), nn.Linear(24, 10), nn.ReLU6(), nn.Linear(10, 5))

    def forward(self, x):
        return self.f(x)


class CNN1D(nn.Module):
    def __init__(self):
        super().__init__()
        self.c1 = nn.Conv1d(3, 8, 5, stride=2, padding=2)
        self.bn = nn.BatchNorm1d(8)
        self.dw = nn.Conv1d(8, 8, 3, padding=1, groups=8)
        self.pw = nn.Conv1d(8, 8, 1)
        self.mp = nn.MaxPool1d(2)
        self.ap = nn.AvgPool1d(3, stride=2, padding=1)
        self.fc = nn.Linear(8 * 8, 6)

    def forward(self, x):
        x = torch.relu(self.bn(self.c1(x)))          # 64 -> 32
        y = torch.relu(self.pw(torch.relu(self.dw(x))))
        x = torch.relu(x + y)                        # residual Add + fused relu
        x = self.mp(x)                               # 16
        x = self.ap(x)                               # 8
        x = torch.flatten(x, 1)                      # CHW flatten -> permuted FC weights
        return torch.softmax(self.fc(x), dim=1)


class CNN2D(nn.Module):
    def __init__(self):
        super().__init__()
        self.c1 = nn.Conv2d(1, 8, (5, 3), stride=(2, 1), padding=(2, 1))
        self.dw = nn.Conv2d(8, 8, 3, padding=1, groups=8, stride=2)
        self.pw = nn.Conv2d(8, 12, 1)
        self.c3 = nn.Conv2d(12, 12, 3, padding=2, dilation=2)
        self.gap = nn.AdaptiveAvgPool2d(1)
        self.fc = nn.Linear(12, 4)

    def forward(self, x):
        x = torch.relu(self.c1(x))
        x = torch.clamp(self.pw(torch.relu(self.dw(x))), 0, 6)
        x = torch.relu(self.c3(x))
        x = nn.functional.max_pool2d(x, 2)
        x = self.gap(x).flatten(1)
        return self.fc(x)


class EE1D(nn.Module):
    """Early-exit toy: exit head after block 1."""
    def __init__(self):
        super().__init__()
        self.b1 = nn.Sequential(nn.Conv1d(1, 8, 7, stride=2, padding=3), nn.ReLU())
        self.exit = nn.Linear(8, 3)
        self.b2 = nn.Sequential(nn.Conv1d(8, 16, 5, stride=2, padding=2), nn.ReLU())
        self.head = nn.Linear(16, 3)

    def forward(self, x):
        h = self.b1(x)
        e = self.exit(h.mean(dim=2))
        y = self.head(self.b2(h).mean(dim=2))
        return y, e


def export(model, shape, path, outs=("out",)):
    model.eval()
    torch.onnx.export(model, torch.randn(1, *shape), path, input_names=["in"], output_names=list(outs),
                      opset_version=13, dynamo=False)


def run_case(name, model, shape, tmp, n=200, int4=(), early=None, outs=("out",)):
    path = os.path.join(tmp, f"{name}.onnx")
    export(model, shape, path, outs)
    rng = np.random.default_rng(1)
    calib = rng.standard_normal((128, *shape)).astype(np.float32)
    r = compile_model(path, calib, os.path.join(tmp, name), name=name, int4_layers=int4,
                      early_exit=early, verbose=False)
    Q = r["Q"]
    xs = harness.random_inputs(Q, n, seed=2, calib=calib)
    res = {}
    for npu in (False, True):
        exe = harness.build_host(os.path.join(tmp, name), name, npu=npu)
        ok, tot, msg = harness.check_bitexact(Q, exe, xs)
        res["npu" if npu else "ref"] = (ok, tot)
        if msg:
            print(f"   FAIL {name} {'npu' if npu else 'ref'}: {msg}")
    # float vs int8
    test = rng.standard_normal((100, *shape)).astype(np.float32)
    fo = run_float(r["onnx"], test)[Q.outputs[0]]
    agree, snr_num, snr_den = 0, 0.0, 0.0
    for x, f in zip(test, fo):
        g = golden.run(Q, golden.quantize_input(Q, x), force_full=True)
        q = g["outputs"][Q.outputs[0]].reshape(-1)
        t = Q.tensors[Q.outputs[0]]
        dq = qmath.dequantize(q, t["scale"], t["zp"])
        agree += int(np.argmax(dq) == np.argmax(f.reshape(-1)))
        snr_num += float((f.reshape(-1) ** 2).sum())
        snr_den += float(((f.reshape(-1) - dq) ** 2).sum())
    snr = 10 * np.log10(snr_num / max(snr_den, 1e-12))
    print(f"  {name:8s} ref {res['ref'][0]}/{res['ref'][1]}  npu-emul {res['npu'][0]}/{res['npu'][1]}  "
          f"top1 agree float/int8 {agree}/100  output SNR {snr:.1f} dB  arena {r['plan']['arena']} B")
    return res["ref"][0] == res["ref"][1] and res["npu"][0] == res["npu"][1]


def main():
    tmp = tempfile.mkdtemp(prefix="nrvc_ops_")
    ok = True
    ok &= run_case("mlp", MLP(), (16,), tmp)
    ok &= run_case("mlp_w4", MLP(), (16,), tmp, int4=["/f/f.2/Gemm", "/f/f.4/Gemm"])
    ok &= run_case("cnn1d", CNN1D(), (3, 64), tmp)
    ok &= run_case("cnn2d", CNN2D(), (1, 20, 10), tmp)
    m = EE1D()
    ok &= run_case("ee1d", m, (1, 64), tmp, early=("exit", 10), outs=("out", "exit"))
    print("ALL PASS" if ok else "SOME FAILED")
    return 0 if ok else 1


if __name__ == "__main__":
    raise SystemExit(main())
