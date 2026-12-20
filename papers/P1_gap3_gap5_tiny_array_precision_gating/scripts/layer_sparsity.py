#!/usr/bin/env python3
"""
Measure per-layer activation sparsity (x == in_zp) on real CWRU test windows (n=2760)
using the bit-exact nrvc golden model, and re-weight P1 Table IV (tab:cwru) with it.

Usage:
  python papers/P1_gap3_gap5_tiny_array_precision_gating/scripts/layer_sparsity.py
"""
import json
import os
import sys
import tempfile
import numpy as np

REPO = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".."))
sys.path.insert(0, os.path.join(REPO, "models"))
sys.path.insert(0, os.path.join(REPO, "models", "vibration"))
sys.path.insert(0, os.path.join(REPO, "models", "flagship_study"))
sys.path.insert(0, os.path.join(REPO, "compiler"))

import common  # noqa: E402
import qat  # noqa: E402
import cwru  # noqa: E402
from cwru_model import VibNetQ  # noqa: E402
from nrvc import golden  # noqa: E402
from nrvc.frontend import load_onnx  # noqa: E402
import train_variants as tv  # noqa: E402

OUT_JSON = os.path.join(os.path.dirname(__file__), "layer_sparsity_results.json")

# SKY130 Table II (pJ/MAC, chip-level) at 0%, 50%, 80% activation sparsity
PTS_BASE_W8 = [(0.0, 13.54), (0.5, 11.80), (0.8, 9.17)]
PTS_ADAPT_V20_W8 = [(0.0, 16.85), (0.5, 14.86), (0.8, 12.27)]
PTS_ADAPT_V20_W4 = [(0.0, 8.96), (0.5, 7.87), (0.8, 6.33)]
PTS_ADAPT_V21_W8 = [(0.0, 14.32), (0.5, 12.54), (0.8, 10.32)]
PTS_ADAPT_V21_W4 = [(0.0, 7.59), (0.5, 6.60), (0.8, 5.31)]


def interp_pj(pts, sp):
    sp_c = max(pts[0][0], min(pts[-1][0], float(sp)))
    for (s0, e0), (s1, e1) in zip(pts[:-1], pts[1:]):
        if s0 <= sp_c <= s1:
            t = (sp_c - s0) / (s1 - s0)
            return e0 + t * (e1 - e0)
    return pts[-1][1]


def calib_data(n=512, seed=5):
    rng = np.random.default_rng(seed)
    g = cwru.train_batches(rng, batch=128)
    xs = []
    while sum(len(x) for x in xs) < n:
        xb, _ = next(g)
        if xb is not None:
            xs.append(xb)
    return np.concatenate(xs)[:n]


def measure_model(arch, tag, modes, int4_idx, q0, te, calib, workdir):
    m = tv.get_qat(arch, tag, [modes] if isinstance(modes[0], str) else modes, q0, 1500)
    mq = qat.materialize(m, modes)
    onnx_p = os.path.join(workdir, f"{arch}_{tag}.onnx")
    common.export_onnx(mq, (1, cwru.WIN), onnx_p)
    G, _ = load_onnx(onnx_p)
    names = [n.name for n in G.nodes if n.op in ("fc", "conv")]
    r = common.compile_model(
        onnx_p, calib, os.path.join(workdir, f"{arch}_{tag}"),
        name=f"{arch}_{tag}",
        int4_layers=[names[i] for i in int4_idx],
        input_qparams=(cwru.INPUT_SCALE, cwru.INPUT_ZP),
        verbose=False,
    )
    Q = r["Q"]
    mac_ops = [op for op in Q.ops if op["op"] in ("conv", "dwconv", "fc")]
    out = {}
    for split in ("clean", "noisy", "hard"):
        X, y = te[split]
        Xq = golden.quantize_input_batch(Q, X)
        env = golden.run_batch(Q, Xq, keep=True)
        logits = env[Q.outputs[0]].reshape(len(Xq), -1)
        acc = float((np.argmax(logits, axis=1) == y).mean())
        layers = []
        for li, op in enumerate(mac_ops):
            x = env[op["inputs"][0]]
            zp = op["in_zp"]
            sp_tensor = float((x == zp).mean())
            if op["op"] in ("conv", "dwconv"):
                xp = golden._bpad(x, op["pad"], zp)
                H, W, _ = Q.tensors[op["output"]]["shape"]
                win = golden._batch_windows(
                    xp, op["kh"], op["kw"], op["sh"], op["sw"], op["dh"], op["dw"], H, W
                )
                sp_mac = float((win == zp).mean())
            else:
                sp_mac = sp_tensor
            macs = golden.op_macs(Q, op)
            layers.append(dict(
                layer=li,
                op=op["op"],
                wbits=op.get("wbits", 8),
                in_zp=int(zp),
                macs=int(macs),
                sparsity_tensor=sp_tensor,
                sparsity_mac=sp_mac,
            ))
        tot_macs = sum(l["macs"] for l in layers)
        w_sp_mac = sum(l["macs"] * l["sparsity_mac"] for l in layers) / tot_macs
        # Energy estimates (uJ) at 0% vs sparsity-weighted
        e_0 = {}
        e_sp = {}
        if all(l["wbits"] == 8 for l in layers):
            e_0["base_v20"] = tot_macs * PTS_BASE_W8[0][1] / 1e6
            e_sp["base_v20"] = sum(l["macs"] * interp_pj(PTS_BASE_W8, l["sparsity_mac"]) for l in layers) / 1e6
        e_0["adapt_v20"] = sum(l["macs"] * (PTS_ADAPT_V20_W4[0][1] if l["wbits"] == 4 else PTS_ADAPT_V20_W8[0][1]) for l in layers) / 1e6
        e_sp["adapt_v20"] = sum(
            l["macs"] * interp_pj(PTS_ADAPT_V20_W4 if l["wbits"] == 4 else PTS_ADAPT_V20_W8, l["sparsity_mac"])
            for l in layers
        ) / 1e6
        e_0["adapt_v21"] = sum(l["macs"] * (PTS_ADAPT_V21_W4[0][1] if l["wbits"] == 4 else PTS_ADAPT_V21_W8[0][1]) for l in layers) / 1e6
        e_sp["adapt_v21"] = sum(
            l["macs"] * interp_pj(PTS_ADAPT_V21_W4 if l["wbits"] == 4 else PTS_ADAPT_V21_W8, l["sparsity_mac"])
            for l in layers
        ) / 1e6
        out[split] = dict(acc=acc, weighted_sparsity_mac=w_sp_mac, layers=layers, E_uJ_0pct=e_0, E_uJ_sp=e_sp)
    return out


def main():
    assert cwru.available(), "CWRU data not found; set CWRU_DIR"
    te = cwru.test_sets()
    calib = calib_data()
    with tempfile.TemporaryDirectory() as workdir:
        results = {}
        for arch, mixed_tag, mixed_idx in [
            ("base", "mixed_134", [1, 3, 4]),
            ("small", "mixed_0134", [0, 1, 3, 4]),
        ]:
            mf = tv.get_float(arch, 4000)
            q0 = VibNetQ.from_bn(mf)
            nL = len(qat.qlayers(q0))
            configs = [
                ("q8", ["8"] * nL, []),
                (mixed_tag, ["4" if i in mixed_idx else "8" for i in range(nL)], mixed_idx),
                ("q4", ["4"] * nL, list(range(nL))),
            ]
            results[arch] = {}
            for tag, modes, idx4 in configs:
                results[arch][tag] = measure_model(arch, tag, modes, idx4, q0, te, calib, workdir)
    with open(OUT_JSON, "w") as f:
        json.dump(results, f, indent=2)
    print(f"Wrote {OUT_JSON}")
    for arch in ("base",):
        print(f"\n=== {arch} (n=2760) ===")
        for tag, d in results[arch].items():
            for split in ("clean", "noisy", "hard"):
                s = d[split]
                sp_str = ", ".join(f"L{l['layer']}:{l['sparsity_mac']*100:.1f}%" for l in s["layers"])
                print(f"  {tag:10s} {split:5s} acc={s['acc']*100:5.2f}% w_sp={s['weighted_sparsity_mac']*100:4.1f}% "
                      f"E_sp(v20)={s['E_uJ_sp']} | {sp_str}")


if __name__ == "__main__":
    main()
