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
    # ---- W4A8 variant and bit-plane cascade variant (pointwise convs + FC), same random net ----
    from nrvc.frontend import load_onnx
    G, _ = load_onnx(path)
    mac_names = [nd.name for nd in G.nodes if nd.op in ("fc", "conv")]
    var = {}
    for vn, kw in (("kws_dscnn_w4", dict(int4_layers=mac_names[1:])),
                   ("kws_dscnn_bp", dict(bitplane=mac_names[1:], cascade=dict(threshold=8)))):
        vd = os.path.join(out, vn)
        rv = common.compile_model(path, calib, vd, name=vn, verbose=False, **kw)
        Qv = rv["Q"]
        xs_v = xs[:20] + xs[-10:]
        if Qv.cascade:
            sys.path.insert(0, os.path.join(common.ROOT, "compiler", "tests"))
            import test_bitplane as tbp
            good = tot = 0
            for npu in (False, True):
                exe = tbp.build(vd, vn, npu)
                for thr, lvl in ((1 << 20, 5), (-1000, 5), (8, 5)):
                    for x, (o, t, act, mg) in zip(xs_v, tbp.run_c(exe, Qv, xs_v, thr, lvl, 1, 0)):
                        g = golden.run_cascade(Qv, x, threshold=thr, energy_level=lvl)
                        tot += 1
                        good += int(act == g["action"] and np.array_equal(o, g["output"]))
            bev = dict(cascade_policies=(good, tot))
        else:
            bev = common.c_bitexact(vd, vn, Qv, xs_v)
        szv = common.rv32_build(vd, vn)
        for f in os.listdir(vd):
            if f.startswith("run"):
                os.remove(os.path.join(vd, f))
        var[vn] = dict(arena=rv["plan"]["arena"], bitexact=bev, rv32=szv,
                       store_bytes=(rv["report"]["cascade"] or {}).get("store_bytes", 0))
        print(f"[kws] {vn}: bit-exact {bev} rodata {szv['model']['rodata']} own-SoC {szv['own_soc']}")
    # ---- reduced DS-CNN (32 channels) with W4 pointwise/FC: does a KWS model fit the own-core SoC? ----
    torch.manual_seed(1)
    ms = DSCNN(c=32)
    ps = os.path.join(out, "dscnn32_random.onnx")
    common.export_onnx(ms, (1, N_FRAMES, N_MFCC), ps)
    Gs, _ = load_onnx(ps)
    names_s = [nd.name for nd in Gs.nodes if nd.op in ("fc", "conv")]
    vd = os.path.join(out, "kws_dscnn32_w4")
    rs = common.compile_model(ps, calib, vd, name="kws_dscnn32_w4", int4_layers=names_s[1:], verbose=False)
    bes = common.c_bitexact(vd, "kws_dscnn32_w4", rs["Q"], xs[:20] + xs[-10:])
    szs = common.rv32_build(vd, "kws_dscnn32_w4")
    for f in os.listdir(vd):
        if f.startswith("run"):
            os.remove(os.path.join(vd, f))
    var["kws_dscnn32_w4"] = dict(params=rs["report"]["params"], macs=rs["report"]["macs"], arena=rs["plan"]["arena"],
                                 bitexact=bes, rv32=szs, store_bytes=0)
    print(f"[kws] kws_dscnn32_w4: params {rs['report']['params']} MACs {rs['report']['macs']} bit-exact {bes} "
          f"own-SoC {szs['own_soc']}")
    res = dict(params=r["report"]["params"], macs=r["report"]["macs"], arena=r["plan"]["arena"],
               bitexact=be, rv32=sz, rv32_npu=szn, variants=var,
               note="random weights (build/bit-exact test only): Speech Commands download blocked (HTTP 403)")
    with open(os.path.join(out, "results.json"), "w") as f:
        json.dump(res, f, indent=1)
    ok = all(v[0] == v[1] for v in be.values()) and \
        all(b[0] == b[1] for v in var.values() for b in v["bitexact"].values())
    print("PASS" if ok else "FAIL")
    return 0 if ok else 1


if __name__ == "__main__":
    raise SystemExit(main())
