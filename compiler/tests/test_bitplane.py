#!/usr/bin/env python3
"""Bit-plane cascade tests (CONTRACTS.md 5/6).

  * qmath.bitplane_split: w == 16*hi + lo, hi in [-7,7], lo in [-8,7] for all w in [-119,119]
  * golden.run_cascade: ESCALATE output == plain INT8 golden model (bit-exact) on every input
  * generated C (portable weak hooks AND legacy-NPU backend emulator) == golden cascade for
    forced EXIT, forced ESCALATE, ACCEPT_CHEAP, SKIP and a mid threshold (action, logits, margin)
"""
import os
import subprocess
import sys
import tempfile
import numpy as np
import torch
import torch.nn as nn

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import harness  # noqa: E402
from nrvc import compile_model, golden, qmath  # noqa: E402
from test_ops import MLP, CNN1D, CNN2D, export  # noqa: E402

torch.manual_seed(0)

RUNNER = r"""
#include <stdio.h>
#include <stdlib.h>
#ifdef _WIN32
#include <io.h>
#include <fcntl.h>
#endif
#include "%(name)s.h"
int main(int argc, char **argv) {
#ifdef _WIN32
    _setmode(_fileno(stdin), _O_BINARY);
    _setmode(_fileno(stdout), _O_BINARY);
#endif
    int n = atoi(argv[1]);
    %(name)s_exit_threshold = atoi(argv[2]);
    %(name)s_energy_level = atoi(argv[3]);
    %(name)s_min_level = atoi(argv[4]);
    %(name)s_skip_level = atoi(argv[5]);
    static int8_t in[%(U)s_INPUT_SIZE], out[%(U)s_OUTPUT_SIZE];
    for (int s = 0; s < n; s++) {
        if (fread(in, 1, sizeof in, stdin) != sizeof in) return 2;
        nrv_exit_info_t info = {0, 0, 0, 0};
        for (int i = 0; i < %(U)s_OUTPUT_SIZE; i++) out[i] = 0;
        int t = %(name)s_run(in, out, &info);
        fwrite(out, 1, sizeof out, stdout);
        int32_t meta[3] = {t, info.action, info.margin};
        fwrite(meta, 4, 3, stdout);
    }
    return 0;
}
"""


class Conv1dNet(nn.Module):
    def __init__(self):
        super().__init__()
        self.c1 = nn.Conv1d(1, 8, 9, stride=2, padding=4)
        self.c2 = nn.Conv1d(8, 16, 5, padding=2)
        self.c3 = nn.Conv1d(16, 16, 1)
        self.fc = nn.Linear(16, 5)

    def forward(self, x):
        x = torch.relu(self.c1(x))
        x = nn.functional.max_pool1d(torch.relu(self.c2(x)), 2)
        x = torch.relu(self.c3(x)) + x
        return self.fc(x.mean(dim=2))


def build(gen_dir, name, npu):
    with open(os.path.join(gen_dir, f"runc_{name}.c"), "w") as f:
        f.write(RUNNER % dict(name=name, U=name.upper()))
    exe = os.path.join(gen_dir, f"runc_{name}{'_npu' if npu else ''}")
    srcs = [os.path.join(gen_dir, f"runc_{name}.c"), os.path.join(gen_dir, f"{name}.c"),
            os.path.join(harness.NN, "nrv_nn.c")]
    flags = ["-std=c99", "-O2", "-Wall", "-Wextra", "-Werror", "-Wno-unused-parameter", "-I", gen_dir,
             "-I", harness.NN]
    if npu:
        flags += ["-DNRV_USE_NPU", "-I", os.path.join(HERE, "host_npu")]
        srcs += [os.path.join(harness.NN, "backend_npu_legacy.c"), os.path.join(HERE, "host_npu", "npu_emul.c")]
    subprocess.run(["gcc"] + flags + srcs + ["-o", exe], check=True)
    return exe


def run_c(exe, Q, xs, thr, lvl, mn, sk):
    n_out = Q.size(Q.outputs[0])
    data = b"".join(np.asarray(x, dtype=np.int8).reshape(-1).tobytes() for x in xs)
    p = subprocess.run([exe, str(len(xs)), str(thr), str(lvl), str(mn), str(sk)], input=data,
                       capture_output=True, check=True)
    rec = n_out + 12
    out = []
    for i in range(len(xs)):
        ch = p.stdout[i * rec:(i + 1) * rec]
        meta = np.frombuffer(ch[n_out:], dtype=np.int32)
        out.append((np.frombuffer(ch[:n_out], dtype=np.int8).astype(np.int64), int(meta[0]), int(meta[1]), int(meta[2])))
    return out


def test_split():
    w = np.arange(-119, 120)
    hi, lo = qmath.bitplane_split(w)
    assert np.array_equal(16 * hi + lo, w) and hi.min() >= -7 and hi.max() <= 7 and lo.min() >= -8 and lo.max() <= 7
    print("  bitplane_split: 239/239 weights exact, hi in [-7,7], lo in [-8,7]")
    return True


def case(name, model, shape, tmp, bitplane, n=150):
    path = os.path.join(tmp, f"{name}.onnx")
    export(model, shape, path)
    rng = np.random.default_rng(3)
    calib = rng.standard_normal((128, *shape)).astype(np.float32)
    gd = os.path.join(tmp, name)
    r = compile_model(path, calib, gd, name=name, bitplane=bitplane,
                      cascade=dict(threshold=6, min_level=2, skip_level=1), verbose=False)
    Q = r["Q"]
    assert all(np.abs(Q.ops[i]["W"]).max() <= 119 for i in Q.cascade["layers"])
    xs = harness.random_inputs(Q, n, seed=4, calib=calib)
    ok = True
    # golden: escalation == INT8 model
    n_eq = 0
    for x in xs:
        g = golden.run_cascade(Q, x, threshold=1 << 20)
        ref = golden.run(Q, x)["outputs"][Q.outputs[0]].reshape(-1)
        n_eq += int(g["action"] == golden.ACT_ESCALATE and np.array_equal(g["output"], ref))
    ok &= n_eq == n
    # batched golden (used by the model studies) == per-sample golden, full and cheap
    Xb = np.stack([np.asarray(x).reshape(Q.tensors[Q.input]["shape"]) for x in xs])
    fb = golden.run_batch(Q, Xb)[Q.outputs[0]].reshape(n, -1)
    cb = golden.run_batch(Q, Xb, cheap_layers=Q.cascade["layers"])[Q.outputs[0]].reshape(n, -1)
    n_b = sum(int(np.array_equal(fb[i], golden.run(Q, x)["outputs"][Q.outputs[0]].reshape(-1)) and
                  np.array_equal(cb[i], golden.run_cascade(Q, x, threshold=-1000)["output"]))
              for i, x in enumerate(xs))
    ok &= n_b == n
    msg = [f"golden escalate==INT8 {n_eq}/{n}", f"batch==golden {n_b}/{n}"]
    # C vs golden under several policies
    scen = dict(escalate=(1 << 20, 5, 2, 1), exit=(-1000, 5, 2, 1), accept=(1 << 20, 1, 2, 0),
                skip=(6, 0, 2, 1), mid=(6, 5, 2, 1), mid_low=(6, 1, 2, 0))
    for npu in (False, True):
        exe = build(gd, name, npu)
        for sname, (thr, lvl, mn, sk) in scen.items():
            cres = run_c(exe, Q, xs, thr, lvl, mn, sk)
            good = 0
            acts = {}
            for x, (o, t, act, m) in zip(xs, cres):
                g = golden.run_cascade(Q, x, threshold=thr, energy_level=lvl, min_level=mn, skip_level=sk)
                acts[g["action"]] = acts.get(g["action"], 0) + 1
                if g["action"] == golden.ACT_SKIP:
                    good += int(act == golden.ACT_SKIP and t == -1)
                    continue
                good += int(act == g["action"] and np.array_equal(o, g["output"]) and m == g["margin"]
                            and t == int(np.argmax(g["output"])))
            ok &= good == n
            if sname in ("mid",) or good != n:
                msg.append(f"{'npu' if npu else 'ref'}:{sname} {good}/{n} "
                           f"{ {golden.ACT_NAMES[k]: v for k, v in sorted(acts.items())} }")
            elif sname == "escalate":
                msg.append(f"{'npu' if npu else 'ref'}:all-6-policies")
    print(f"  {name:10s} bp-layers {Q.cascade['layers']} reuse@{Q.cascade['first']}: " + "  ".join(msg)
          + ("" if ok else "  <-- FAIL"))
    return ok


def main():
    tmp = tempfile.mkdtemp(prefix="nrvc_bp_")
    ok = test_split()
    ok &= case("bp_mlp", MLP(), (16,), tmp, "all")
    ok &= case("bp_mlp2", MLP(), (16,), tmp, ["/f/f.2/Gemm", "/f/f.4/Gemm"])
    ok &= case("bp_cnn1d", CNN1D(), (3, 64), tmp, "all")
    ok &= case("bp_conv1d", Conv1dNet(), (1, 64), tmp, "all")
    ok &= case("bp_conv1d_b", Conv1dNet(), (1, 64), tmp, ["/c2/Conv", "/fc/Gemm"])
    ok &= case("bp_cnn2d", CNN2D(), (1, 20, 10), tmp, "all")
    print("ALL PASS" if ok else "SOME FAILED")
    return 0 if ok else 1


if __name__ == "__main__":
    raise SystemExit(main())
