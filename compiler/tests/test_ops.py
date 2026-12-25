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


def run_case(name, model, shape, tmp, n=200, int4=(), early=None, outs=("out",), min_snr=25.0):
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
    if snr < min_snr:                                   # C == golden does not show that both are right
        print(f"   FAIL {name}: output SNR {snr:.1f} dB, at least {min_snr} dB expected")
    return res["ref"][0] == res["ref"][1] and res["npu"][0] == res["npu"][1] and snr >= min_snr


class Padded(nn.Module):                                # averages that count the padding, on data with a zero point
    def __init__(self, include):
        super().__init__()
        self.c = nn.Conv2d(2, 6, 3, padding=1)
        self.p = nn.AvgPool2d(3, stride=2, padding=1, count_include_pad=include)
        self.f = nn.Linear(6 * 4 * 4, 5)

    def forward(self, x):
        return self.f(torch.flatten(self.p(torch.relu(self.c(x))), 1))


class Refused(nn.Module):
    def __init__(self, kind):
        super().__init__()
        self.kind, self.c, self.bn = kind, nn.Conv2d(2, 6, 3, padding=1), nn.BatchNorm2d(6)
        self.k = nn.Parameter(torch.randn(6, 1, 1))
        self.row = nn.Parameter(torch.randn(1, 1, 8))

    def forward(self, x):
        y = torch.relu(self.c(x))
        if self.kind == "BatchNorm after Relu": y = self.bn(y)
        elif self.kind == "Add constant after Relu": y = y + self.k
        elif self.kind == "Add constant per column": y = self.c(x) + self.row
        elif self.kind == "Add with broadcast": y = y + y.mean(dim=(2, 3), keepdim=True)
        elif self.kind == "Softmax over a map": y = torch.softmax(y, dim=1)
        elif self.kind == "ArgMax over 384 values": y = torch.argmax(torch.flatten(y, 1), dim=1)
        elif self.kind == "MaxPool dilation": y = nn.functional.max_pool2d(y, 2, stride=1, dilation=2)
        return y


REFUSED = ["BatchNorm after Relu", "Add constant after Relu", "Add constant per column", "Add with broadcast", "Softmax over a map",
           "MaxPool dilation", "ArgMax over 384 values"]


def run_refused(tmp):
    ok = True
    for kind in REFUSED:
        path = os.path.join(tmp, "refused.onnx")
        torch.manual_seed(1)
        m = Refused(kind)
        with torch.no_grad():
            m.bn.running_mean += 0.5
        export(m, (2, 8, 8), path)
        try:
            compile_model(path, np.random.default_rng(0).standard_normal((16, 2, 8, 8)).astype(np.float32),
                          os.path.join(tmp, "refused"), name="refused", verbose=False)
            print(f"   FAIL {kind}: accepted")
            ok = False
        except NotImplementedError as e:
            print(f"  refused as it should be: {kind} ({e})")
    return ok


def main():
    tmp = tempfile.mkdtemp(prefix="nrvc_ops_")
    ok = True
    ok &= run_case("mlp", MLP(), (16,), tmp)
    ok &= run_case("mlp_w4", MLP(), (16,), tmp, int4=["/f/f.2/Gemm", "/f/f.4/Gemm"])
    ok &= run_case("cnn1d", CNN1D(), (3, 64), tmp)
    ok &= run_case("cnn2d", CNN2D(), (1, 20, 10), tmp)
    m = EE1D()
    ok &= run_case("ee1d", m, (1, 64), tmp, early=("exit", 10), outs=("out", "exit"))
    ok &= run_case("avgpool_pad", Padded(True), (2, 8, 8), tmp)
    ok &= run_case("avgpool_nopad", Padded(False), (2, 8, 8), tmp)
    ok &= run_refused(tmp)
    print("ALL PASS" if ok else "SOME FAILED")
    return 0 if ok else 1


if __name__ == "__main__":
    raise SystemExit(main())
