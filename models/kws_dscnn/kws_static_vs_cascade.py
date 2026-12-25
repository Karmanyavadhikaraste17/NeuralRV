#!/usr/bin/env python3
"""
Paper P2: is the bit-plane cascade better than the best STATIC mixed-precision model on real keyword spotting?

    python models/kws_dscnn/kws_static_vs_cascade.py            both networks, needs the feature cache of
                                                                run_kws_pc.py (~/speech_commands_v0.02/features_full.npz)

Protocol (nothing is chosen on the test set):
  1. The pretrained float networks are quantised with the calibration clips of run_kws_pc.py. No re-training:
     the static models and the cascade get the same treatment (post-training quantisation).
  2. Static baseline: EVERY assignment of INT4/INT8 to the 6 conv/FC layers (64 configurations) is evaluated on
     the validation set. The depthwise layers stay INT8, as in the cascade.
  3. For an accuracy target (INT8 validation accuracy minus 0, 0.25, 0.5 or 1.0 points) the cheapest static configuration and
     the cheapest cascade threshold that reach it on VALIDATION are chosen.
  4. Both run once on the official test list. Paired comparison on the same clips: exact McNemar test and a 95 %
     interval for the accuracy difference.
Verdict, fixed in advance: at the target of 0 points, the cascade is worth it only if it keeps INT8 accuracy (95 % interval above -0.5
points) AND needs less energy than the cheapest static model that keeps it too, AND less than INT8 on the INT8-only chip.
Limits: one training run, post-training quantisation, INT4 depthwise layers do not exist in nrvc, the test set was used before.
Energy = MACs x post-layout pJ/MAC (an estimate) plus 2 pJ per 32-bit access for the stored partial sums
(45 nm table value, so this term is only an order of magnitude). A non-significant McNemar test does not prove equality: use the interval.
"""
import argparse
import itertools
import json
import math
import os
import sys
import time
import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "..", "compiler"))
from nrvc import golden, quantize  # noqa: E402
from nrvc.frontend import load_onnx  # noqa: E402

E8, E4 = 16.85, 8.96                 # pJ/MAC, SKY130 post-route v2.0, adaptive chip (asic/README.md section 5)
E8_ONLY = 13.54                      # pJ/MAC of the INT8-only chip, same flow
MARGIN_PP = 0.5                      # fixed before the run: a model "keeps" INT8 accuracy if the 95 % interval stays above -0.5 points
E_WORD = 2.0                         # pJ per 32-bit SRAM access, 45 nm (sim/npu_v2/RESULTS.md section 3.2)
TARGETS = (0.0, 0.0025, 0.005, 0.01)
BATCH = 256


def logits(Q, X, cheap=()):
    out = [golden.run_batch(Q, golden.quantize_input_batch(Q, X[i:i + BATCH]), cheap_layers=cheap)[Q.outputs[0]]
           for i in range(0, len(X), BATCH)]
    return np.concatenate(out).reshape(len(X), -1)


def margins(L):
    s = np.sort(L, axis=1)
    return s[:, -1] - s[:, -2]


def mcnemar(a_ok, b_ok):
    """(only a right, only b right, exact two-sided p)"""
    b, c = int(np.sum(a_ok & ~b_ok)), int(np.sum(~a_ok & b_ok))
    n = b + c
    if n == 0:
        return b, c, 1.0
    lg = [math.lgamma(n + 1) - math.lgamma(k + 1) - math.lgamma(n - k + 1) - n * math.log(2)
          for k in range(min(b, c) + 1)]
    return b, c, min(1.0, 2 * sum(math.exp(v) for v in lg))


def paired(a_ok, b_ok):
    b, c, p = mcnemar(a_ok, b_ok)
    n = len(a_ok)
    d = (b - c) / n
    half = 1.96 * math.sqrt(max(b + c - (b - c) ** 2 / n, 0)) / n
    return dict(diff_pp=100 * d, ci95_pp=[100 * (d - half), 100 * (d + half)], only_first=b, only_second=c, p=p)


def study(width, D, a):
    tag = f"dscnn{width}"
    onnx = os.path.join(HERE, "pretrained", f"{tag}.onnx")
    tv = np.load(os.path.join(HERE, "pretrained", f"{tag}_testvec_balanced.npz"))
    norm = lambda X: ((X - tv["mu"]) / tv["sd"]).astype(np.float32)  # noqa: E731
    Xtr = D["X_train"]
    calib = norm(Xtr[np.random.default_rng(0).choice(len(Xtr), min(500, len(Xtr)), replace=False)])
    Xv, yv, Xt, yt = norm(D["X_val"]), D["y_val"], norm(D["X_test"]), D["y_test"]
    if a.limit:
        Xv, yv, Xt, yt = Xv[:a.limit], yv[:a.limit], Xt[:a.limit], yt[:a.limit]
    G, _ = load_onnx(onnx)
    names = [n.name for n in G.nodes if n.op in ("fc", "conv")]

    def build(int4=(), **kw):
        return quantize.quantize_model(onnx, calib, name=tag, int4_layers=list(int4), **kw)[0]

    def energy(Q):
        m = {4: 0, 8: 0}
        for op in Q.ops:
            m[4 if golden._wkind(op) == "w4" else 8] += golden.op_macs(Q, op)
        return (m[8] * E8 + m[4] * E4) * 1e-6

    def ok(L, y):
        return np.argmax(L, 1) == y

    # static models: exhaustive
    static = []
    t0 = time.time()
    for k in range(len(names) + 1):
        for cfg in itertools.combinations(range(len(names)), k):
            Q = build(names[j] for j in cfg)
            static.append(dict(int4=list(cfg), uJ=energy(Q), val=float(ok(logits(Q, Xv), yv).mean())))
    print(f"{tag}: {len(static)} static configurations in {time.time() - t0:.0f} s", flush=True)
    ref = static[0]["val"]
    e8 = static[0]["uJ"]

    # cascade: conv1 INT8, the others bit-plane; the escalated answer reuses the stored sums
    Qb = build(bitplane=names[1:], cascade=dict(threshold=8))
    C = Qb.cascade
    r = golden.run_cascade(Qb, golden.quantize_input(Qb, Xv[0]), threshold=1 << 30)["macs"]
    pj = lambda m: m["w8"] * E8 + m["bp2"] * 2 * E4 + m["w4"] * E4  # noqa: E731   (both planes = two 4-bit passes)
    words = Qb.size(Qb.ops[C["first"]]["output"])
    e_cheap = (pj(r["cheap"]) + words * E_WORD) * 1e-6
    e_esc = (pj(r["esc"]) + words * E_WORD) * 1e-6

    def both(X, y):
        Lc, Lf = logits(Qb, X, cheap=C["layers"]), logits(Qb, X)
        return ok(Lc, y), ok(Lf, y), margins(Lc)

    vc, vf, vm = both(Xv, yv)
    tc, tf, tm = both(Xt, yt)
    sweep = []
    for t in range(0, 129):
        esc = vm < t
        sweep.append(dict(threshold=t, val=float(np.where(esc, vf, vc).mean()), uJ=e_cheap + float(esc.mean()) * e_esc))

    int8_ok = ok(logits(build(), Xt), yt)
    out = dict(tag=tag, layers=names, n_val=len(yv), n_test=len(yt), int8_val=ref, int8_test=float(int8_ok.mean()),
               int8_uJ=e8, int8_only_rel=E8_ONLY / E8, static=static, cascade_sweep=sweep, reuse_words=int(words), targets=[])
    for eps in TARGETS:
        s = min((c for c in static if c["val"] >= ref - eps - 1e-12), key=lambda c: (c["uJ"], -c["val"]))
        cand = [c for c in sweep if c["val"] >= ref - eps - 1e-12]
        s_ok = ok(logits(build(names[j] for j in s["int4"]), Xt), yt)
        row = dict(target_drop_pp=100 * eps, static=dict(int4=s["int4"], test=float(s_ok.mean()), rel_energy=s["uJ"] / e8),
                   static_vs_int8=paired(s_ok, int8_ok))
        if cand:
            c = min(cand, key=lambda c: c["uJ"])
            esc = tm < c["threshold"]
            c_ok = np.where(esc, tf, tc)
            row.update(cascade=dict(threshold=c["threshold"], escalated=float(esc.mean()), test=float(c_ok.mean()),
                                    rel_energy=(e_cheap + float(esc.mean()) * e_esc) / e8),
                       cascade_vs_int8=paired(c_ok, int8_ok), cascade_vs_static=paired(c_ok, s_ok))
        out["targets"].append(row)
    t = out["targets"][0]
    keeps = lambda v: v["ci95_pp"][0] > -MARGIN_PP  # noqa: E731
    if "cascade" not in t:
        out["verdict"] = "cascade never reaches INT8 on the validation set"
    else:
        c, s = t["cascade"], t["static"]
        reasons = []
        if not keeps(t["cascade_vs_int8"]): reasons.append("it does not keep INT8 accuracy")
        if keeps(t["static_vs_int8"]) and s["rel_energy"] <= c["rel_energy"]: reasons.append("a static model keeps it for less energy")
        if c["rel_energy"] >= E8_ONLY / E8: reasons.append("INT8 on the INT8-only chip needs less energy")
        out["verdict"] = "cascade is worth it" if not reasons else "cascade is NOT worth it: " + "; ".join(reasons)
    return out


def report(R):
    L = ["# KWS: bit-plane cascade against the best static mixed-precision model", "",
         "Written by `kws_static_vs_cascade.py`. Choices were made on the validation set, numbers are from the test set.",
         "Energy is relative to INT8 and is an estimate (MACs x post-layout pJ/MAC, plus stored partial sums).", ""]
    for r in R:
        L += [f"## {r['tag']}: INT8 test accuracy {100 * r['int8_test']:.2f} % ({r['n_test']} clips)", "",
              "| Allowed loss (validation) | Best static: INT4 layers | accuracy | energy | Cascade: threshold | escalated | accuracy | energy | "
              "Cascade - static, 95 % interval | McNemar p |", "|---|---|---|---|---|---|---|---|---|---|"]
        for t in r["targets"]:
            s = t["static"]
            row = f"| {t['target_drop_pp']:.2f} pp | {s['int4'] or 'none'} | {100 * s['test']:.2f} % | {s['rel_energy']:.2f}x | "
            if "cascade" in t:
                c, v = t["cascade"], t["cascade_vs_static"]
                row += (f"{c['threshold']} | {100 * c['escalated']:.1f} % | {100 * c['test']:.2f} % | {c['rel_energy']:.2f}x | "
                        f"{v['diff_pp']:+.2f} pp [{v['ci95_pp'][0]:+.2f}, {v['ci95_pp'][1]:+.2f}] | {v['p']:.3f} |")
            else:
                row += "not reached | | | | | |"
            L.append(row)
        L += ["", f"INT8 on the INT8-only chip: {r['int8_only_rel']:.2f}x on this scale. **Verdict: {r['verdict']}.**", ""]
    return "\n".join(L)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--features", default=os.path.join(os.path.expanduser("~"), "speech_commands_v0.02", "features_full.npz"))
    ap.add_argument("--models", default="64,32")
    ap.add_argument("--limit", type=int, default=0, help="use only the first N clips (pipeline check only)")
    ap.add_argument("--out", default=os.path.join(HERE, "static_vs_cascade"))
    a = ap.parse_args()
    if not os.path.exists(a.features):
        sys.exit(f"{a.features} not found: run models/kws_dscnn/run_kws_pc.py first (or give --features)")
    D = np.load(a.features)
    D = {k: D[k] for k in D.files}
    R = [study(int(w), D, a) for w in a.models.split(",")]
    for r in R:                                    # same data and quantiser as the published run?
        p = os.path.join(HERE, "pretrained", f"{r['tag']}_results.json")
        if not a.limit and os.path.exists(p):
            old = json.load(open(p))["int8_test"]
            same = abs(old - r["int8_test"]) < 1e-9
            print(f"{r['tag']}: INT8 test {r['int8_test']:.6f}, published {old:.6f} -> {'same' if same else 'DIFFERENT'}")
    json.dump(R, open(a.out + ".json", "w"), indent=1)
    open(a.out + ".md", "w").write(report(R))
    print("\n" + report(R))
    print(f"wrote {a.out}.json and .md")


if __name__ == "__main__":
    main()
