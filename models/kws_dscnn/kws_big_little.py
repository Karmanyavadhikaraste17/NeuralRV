#!/usr/bin/env python3
"""
Paper P2: is the bit-plane cascade better than simply running a SMALL network first and the BIG one when it is unsure?

    python models/kws_dscnn/kws_big_little.py        needs the feature cache of run_kws_pc.py and static_vs_cascade.json

This is the reference a reviewer will ask for. Both networks are the published INT8 ones (dscnn32, dscnn64); both run on the INT8-only chip,
so no bit-plane hardware is needed. The price is a second set of weights.
Protocol: the threshold on the small network's margin is chosen on the validation set for the same targets as kws_static_vs_cascade.py
(INT8 validation accuracy of the big network minus 0, 0.25, 0.5, 1.0 points); every choice then runs once on the test set.
Rule, fixed before the run: at the target of 0 points the bit-plane cascade keeps an ENERGY claim only if it needs less energy than the
two-network cascade, or if the two-network cascade does not keep INT8 accuracy (95 % interval above -0.5 points). Otherwise P2 can claim
weight memory only.
Limits: one training run, post-training quantisation, energy = MACs x post-layout pJ/MAC (an estimate, v2.0 chips), the test set was used before.
"""
import argparse
import json
import os
import sys
import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import kws_static_vs_cascade as S  # noqa: E402   (same quantiser, energy numbers, targets and statistics)


def net(width, D, limit):
    tag = f"dscnn{width}"
    onnx = os.path.join(HERE, "pretrained", f"{tag}.onnx")
    tv = np.load(os.path.join(HERE, "pretrained", f"{tag}_testvec_balanced.npz"))
    norm = lambda X: ((X - tv["mu"]) / tv["sd"]).astype(np.float32)  # noqa: E731
    Xtr = D["X_train"]
    calib = norm(Xtr[np.random.default_rng(0).choice(len(Xtr), min(500, len(Xtr)), replace=False)])
    Q = S.quantize.quantize_model(onnx, calib, name=tag, int4_layers=[])[0]
    n = limit or None
    macs = sum(S.golden.op_macs(Q, op) for op in Q.ops)
    rep = json.load(open(os.path.join(HERE, "pretrained", f"{tag}_results.json")))
    return dict(tag=tag, val=S.logits(Q, norm(D["X_val"][:n])), test=S.logits(Q, norm(D["X_test"][:n])), uJ=macs * S.E8_ONLY * 1e-6,
                uJ_adaptive=macs * S.E8 * 1e-6, params=rep["int8_report"]["params"], published=rep["int8_test"])


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--features", default=os.path.join(os.path.expanduser("~"), "speech_commands_v0.02", "features_full.npz"))
    ap.add_argument("--cascade", default=os.path.join(HERE, "static_vs_cascade.json"))
    ap.add_argument("--limit", type=int, default=0, help="use only the first N clips (pipeline check only)")
    ap.add_argument("--out", default=os.path.join(HERE, "big_little"))
    a = ap.parse_args()
    for p in (a.features, a.cascade):
        if not os.path.exists(p):
            sys.exit(f"{p} not found (see the first lines of this file)")
    D = np.load(a.features)
    D = {k: D[k] for k in D.files}
    n = a.limit or None
    yv, yt = D["y_val"][:n], D["y_test"][:n]
    little, big = net(32, D, a.limit), net(64, D, a.limit)
    ok = lambda L, y: np.argmax(L, 1) == y  # noqa: E731
    lv, bv, lt, bt = ok(little["val"], yv), ok(big["val"], yv), ok(little["test"], yt), ok(big["test"], yt)
    for r, t in ((little, lt), (big, bt)):
        same = abs(t.mean() - r["published"]) < 1e-9
        print(f"{r['tag']}: INT8 test {t.mean():.6f}, published {r['published']:.6f} -> {'same' if same else 'DIFFERENT'}")
    mv, mt = S.margins(little["val"]), S.margins(little["test"])
    ref = float(bv.mean())
    e = lambda esc: little["uJ"] + esc * big["uJ"]  # noqa: E731
    sweep = [dict(threshold=t, val=float(np.where(mv < t, bv, lv).mean()), escalated=float((mv < t).mean())) for t in range(0, 257)]
    bp = next(r for r in json.load(open(a.cascade)) if r["tag"] == "dscnn64")
    rows = []
    for eps in S.TARGETS:
        c = next((s for s in sweep if s["val"] >= ref - eps - 1e-12), None)      # smallest threshold = least energy
        row = dict(target_drop_pp=100 * eps)
        if c:
            esc = mt < c["threshold"]
            t_ok = np.where(esc, bt, lt)
            row.update(threshold=c["threshold"], escalated=float(esc.mean()), test=float(t_ok.mean()), uJ=e(float(esc.mean())),
                       vs_int8=S.paired(t_ok, bt))
        k = next(t for t in bp["targets"] if abs(t["target_drop_pp"] - 100 * eps) < 1e-9).get("cascade")
        if k:
            row["bitplane"] = dict(test=k["test"], escalated=k["escalated"], uJ=k["rel_energy"] * bp["int8_uJ"])
        rows.append(row)
    z = rows[0]
    if "bitplane" not in z:
        verdict = "the bit-plane cascade has no point at 0 points of loss"
    elif "uJ" not in z or z["vs_int8"]["ci95_pp"][0] <= -S.MARGIN_PP:
        verdict = "the two-network cascade does not keep INT8 accuracy: the bit-plane cascade keeps its energy claim"
    elif z["bitplane"]["uJ"] < z["uJ"]:
        verdict = "the bit-plane cascade needs less energy: it keeps its energy claim"
    else:
        verdict = "the two-network cascade needs less energy: P2 can claim weight memory only"
    out = dict(limit=a.limit, n_val=len(yv), n_test=len(yt), int8_big_uJ=big["uJ"], int8_little_uJ=little["uJ"],
               weights=dict(big_only=big["params"], both=big["params"] + little["params"]), sweep=sweep, targets=rows, verdict=verdict)
    json.dump(out, open(a.out + ".json", "w", newline="\n"), indent=1)
    L = ["# KWS: small network first, big network when unsure", "",
         "Written by `kws_big_little.py`. Thresholds were chosen on the validation set, numbers are from the test set. Energy is an estimate",
         "(MACs x post-layout pJ/MAC). Two networks: INT8-only chip. Bit-plane: adaptive chip, `static_vs_cascade.json`.", "",
         f"Big network alone: {100 * bt.mean():.2f} %, {big['uJ']:.1f} uJ. Small network alone: {100 * lt.mean():.2f} %, {little['uJ']:.1f} uJ.",
         f"Weights: {big['params']:,} for the big network alone or bit-plane, {big['params'] + little['params']:,} for two networks "
         f"({(big['params'] + little['params']) / big['params']:.2f}x).", "",
         "| Allowed loss (validation) | Two networks: threshold | escalated | accuracy | uJ | against INT8, 95 % interval | Bit-plane: accuracy | uJ |",
         "|---|---|---|---|---|---|---|---|"]
    for r in rows:
        s = f"| {r['target_drop_pp']:.2f} pp | "
        if "uJ" in r:
            v = r["vs_int8"]
            s += (f"{r['threshold']} | {100 * r['escalated']:.1f} % | {100 * r['test']:.2f} % | {r['uJ']:.1f} | "
                  f"{v['diff_pp']:+.2f} pp [{v['ci95_pp'][0]:+.2f}, {v['ci95_pp'][1]:+.2f}] | ")
        else:
            s += "not reached | | | | | "
        b = r.get("bitplane")
        L.append(s + (f"{100 * b['test']:.2f} % | {b['uJ']:.1f} |" if b else "not reached | |"))
    L += ["", f"**Verdict: {verdict}.**", ""]
    open(a.out + ".md", "w", encoding="utf-8", newline="\n").write("\n".join(L))
    print("\n" + "\n".join(L))


if __name__ == "__main__":
    main()
