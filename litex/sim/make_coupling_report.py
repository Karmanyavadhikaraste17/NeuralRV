#!/usr/bin/env python3
"""
make_coupling_report.py -- coupling_results.csv -> markdown tables + crossover plot (PNG).

    python3 make_coupling_report.py coupling_results.csv [--png ../coupling_crossover.png]
        [--md ../coupling_tables.md]
"""
import os
import csv
import sys
import argparse
from collections import OrderedDict, defaultdict

HERE = os.path.dirname(os.path.abspath(__file__))
TIGHTS = ["TIGHT", "TIGHT_BUF"]
LOOSES = ["LOOSE_PIO", "LOOSE_RES", "LOOSE_DMA"]
ALL = ["SW"] + TIGHTS + LOOSES + ["HYBRID"]
# per-model layer multiplicity (KWS: the 4 pointwise layers are all 64x64 x125 -> L2 stands for 4;
# depthwise layers are CPU-only in nrv_nn and identical for every coupling, so not included)
MODELS = OrderedDict([
    ("DHT MLP (16-16-2)", [("DHT_L0_fc16x16", 1), ("DHT_L1_fc2x16", 1)]),
    ("Vibration 1-D CNN", [("VIB_L0_conv16x15", 1), ("VIB_L2_conv16x80", 1), ("VIB_L4_conv32x80", 1),
                           ("VIB_L6_conv32x96", 1), ("VIB_L8_fc4x32", 1)]),
    ("KWS DS-CNN (conv + 4 pointwise + FC)", [("KWS_L0_conv64x40", 1), ("KWS_L2_conv64x64", 4),
                                             ("KWS_L10_fc12x64", 1)]),
])


def load(path):
    t = defaultdict(OrderedDict)
    meta = {}
    for r in csv.DictReader(open(path)):
        t[r["workload"]][r["method"]] = r
        meta[r["workload"]] = (int(r["rows"]), int(r["cols"]), int(r["calls"]))
    return t, meta


def cyc(t, w, m):
    r = t[w].get(m)
    return int(r["cycles"]) if r else None


def best(t, w, ms):
    c = [(cyc(t, w, m), m) for m in ms if cyc(t, w, m) is not None]
    return min(c) if c else (None, None)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("csv")
    ap.add_argument("--png", default=os.path.join(HERE, "..", "coupling_crossover.png"))
    ap.add_argument("--md", default=os.path.join(HERE, "..", "coupling_tables.md"))
    a = ap.parse_args()
    t, meta = load(a.csv)
    cs_path = os.path.splitext(a.csv)[0] + "_codesize.csv"
    out = []
    P = out.append
    wls = [w for w in t if "_bp_" not in w]

    P("### Table 1 - cycles per layer (whole layer = all calls; bit-exact vs SW: "
      + ("all PASS" if all(r["check"] == "PASS" for w in t for r in t[w].values()) else "**FAILURES**") + ")\n")
    P("| workload | rows x cols x calls | MACs | " + " | ".join(ALL) + " | winner | hybrid picked |")
    P("|---|---|---:|" + "---:|" * len(ALL) + "---|---|")
    for w in wls:
        r_, c_, n_ = meta[w]
        cells = []
        bc, bm = best(t, w, ALL[:-1])
        for m in ALL:
            v = cyc(t, w, m)
            s = "-" if v is None else f"{v:,}"
            if m == bm:
                s = f"**{s}**"
            cells.append(s)
        pick = t[w].get("HYBRID", {}).get("choice", "")
        P(f"| {w} | {r_}x{c_}x{n_} | {r_*c_*n_:,} | " + " | ".join(cells) + f" | {bm} | {pick} |")

    P("\n### Table 2 - speed-up vs SW and the loose/tight crossover\n")
    P("| workload | weights/call | W re-used | best tight (x SW) | best loose (x SW) | loose/tight cycle ratio | hybrid vs best single |")
    P("|---|---:|---|---|---|---:|---:|")
    pts = []
    for w in wls:
        r_, c_, n_ = meta[w]
        sw = cyc(t, w, "SW")
        tc, tm = best(t, w, TIGHTS)
        lc, lm = best(t, w, LOOSES)
        bc, _ = best(t, w, ALL[:-1])
        hy = cyc(t, w, "HYBRID")
        ratio = lc / tc
        pts.append((w, r_ * c_, n_ > 1, tc, lc, sw, hy))
        P(f"| {w} | {r_*c_:,} | {'yes (x%d)' % n_ if n_ > 1 else 'no'} | {tm} {sw/tc:.2f}x | {lm} {sw/lc:.2f}x | "
          f"{ratio:.2f} ({'loose wins' if ratio < 1 else 'tight wins'}) | {hy/bc:.3f} |")

    P("\n### Table 3 - per-model totals (sum over the accelerated layers)\n")
    P("| model | SW | all TIGHT (best tight per layer) | all LOOSE (best loose per layer) | HYBRID (measured) | oracle (best per layer) | HYBRID vs all-tight | HYBRID vs all-loose |")
    P("|---|---:|---:|---:|---:|---:|---:|---:|")
    for name, layers in MODELS.items():
        if not all(w in t for w, _ in layers):
            continue
        sw = sum(cyc(t, w, "SW") * k for w, k in layers)
        tt = sum(best(t, w, TIGHTS)[0] * k for w, k in layers)
        ll = sum(best(t, w, LOOSES)[0] * k for w, k in layers)
        hy = sum(cyc(t, w, "HYBRID") * k for w, k in layers)
        orc = sum(best(t, w, ALL[:-1])[0] * k for w, k in layers)
        P(f"| {name} | {sw:,} | {tt:,} ({sw/tt:.2f}x) | {ll:,} ({sw/ll:.2f}x) | **{hy:,} ({sw/hy:.2f}x)** | {orc:,} | "
          f"{tt/hy:.2f}x faster | {ll/hy:.2f}x faster |")

    bp = [w for w in t if "_bp_" in w]
    if bp:
        P("\n### Table 4 - bit-plane hook (CONTRACTS.md 5): cheap pass (hi plane) and escalation (hi+lo)\n")
        P("| workload | SW | TIGHT (CFU MAC4_W4) | LOOSE_PIO | LOOSE_RES (VMM W4A8) | check |")
        P("|---|---:|---:|---:|---:|---|")
        for w in bp:
            ok = all(r["check"] == "PASS" for r in t[w].values())
            vals = [cyc(t, w, m) for m in ["SW", "TIGHT", "LOOSE_PIO", "LOOSE_RES"]]
            P(f"| {w} | " + " | ".join("-" if v is None else f"{v:,}" for v in vals) + f" | {'PASS' if ok else 'FAIL'} |")

    P("\n### Table 5 - instructions retired (minstret) and code size\n")
    P("| workload | SW instret | TIGHT instret | LOOSE_RES instret | LOOSE_DMA instret | IPC SW / TIGHT / LOOSE_DMA |")
    P("|---|---:|---:|---:|---:|---|")
    for w in wls:
        ins = {m: int(t[w][m]["instret"]) for m in ["SW", "TIGHT", "LOOSE_RES", "LOOSE_DMA"] if m in t[w]}
        ipc = " / ".join(f"{ins[m]/cyc(t, w, m):.2f}" for m in ["SW", "TIGHT", "LOOSE_DMA"] if m in ins)
        P(f"| {w} | {ins.get('SW', 0):,} | {ins.get('TIGHT', 0):,} | {ins.get('LOOSE_RES', 0):,} | {ins.get('LOOSE_DMA', 0):,} | {ipc} |")
    if os.path.exists(cs_path):
        P("\nBackend code size (`.text` bytes, -O2, from `nm -S` of the benchmark ELF):\n")
        P("| backend | bytes |")
        P("|---|---:|")
        for r in csv.DictReader(open(cs_path)):
            P(f"| {r['backend']} | {r['text_bytes']} |")
    open(a.md, "w").write("\n".join(out) + "\n")
    print("\n".join(out))

    # ---- crossover plot ---------------------------------------------------------------
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    BLUE, ORANGE, AQUA = "#257de0", "#f47230", "#00b894"
    TXT, TXT2, GRID = "#191919", "#666666", "#e6e6e6"
    fig, (ax1, ax2) = plt.subplots(1, 2, figsize=(13, 5.6), gridspec_kw=dict(width_ratios=[1.35, 1]))
    names = [p[0] for p in pts]
    y = range(len(pts))
    h = 0.26
    ax1.barh([i - h for i in y], [p[5] / p[3] for p in pts], h - 0.03, color=BLUE, label="tight (CFU, best)")
    ax1.barh([i for i in y], [p[5] / p[4] for p in pts], h - 0.03, color=ORANGE, label="loose (bus VMM, best)")
    ax1.barh([i + h for i in y], [p[5] / p[6] for p in pts], h - 0.03, color=AQUA, label="hybrid policy")
    ax1.set_yticks(list(y))
    ax1.set_yticklabels(names, fontsize=8, color=TXT)
    ax1.invert_yaxis()
    ax1.axvline(1, color=TXT2, lw=1, ls="--")
    ax1.set_xlabel("speed-up vs software (x)", color=TXT)
    ax1.set_title("Same npu_v2 datapath, two couplings", color=TXT, fontsize=11, loc="left", pad=34)
    ax1.grid(axis="x", color=GRID)
    ax1.set_axisbelow(True)
    ax1.legend(frameon=False, fontsize=8, loc="lower left", bbox_to_anchor=(0, 1.0), ncol=3, borderaxespad=0.2)
    for s in ["top", "right"]:
        ax1.spines[s].set_visible(False)
    for reuse, col, lab, mk in [(False, BLUE, "W used once (FC / GEMV)", "o"),
                                (True, ORANGE, "W re-used across calls (conv)", "s")]:
        xs = [p[1] for p in pts if p[2] == reuse]
        ys = [p[3] / p[4] for p in pts if p[2] == reuse]
        ax2.scatter(xs, ys, s=64, color=col, marker=mk, label=lab, edgecolor="white", linewidth=2, zorder=3)
        for p in pts:
            if p[2] == reuse:
                lab_ = p[0].split("_")[0] + "_" + p[0].split("_")[1] if "_" in p[0] else p[0]
                off = {"VIB_L4": (-44, -2), "VIB_L6": (6, -10), "KWS_L0": (6, -10), "MV16x64": (-20, 8)}.get(lab_, (5, 3))
                ax2.annotate(lab_, (p[1], p[3] / p[4]), fontsize=7, color=TXT2, xytext=off,
                             textcoords="offset points")
    ax2.axhline(1, color=TXT2, lw=1, ls="--")
    ax2.text(0.98, 0.47, "above the line: loose wins\nbelow: tight wins", transform=ax2.transAxes,
             ha="right", fontsize=8, color=TXT2)
    ax2.set_xscale("log")
    ax2.set_xlabel("weights per matvec call (rows x cols, log)", color=TXT)
    ax2.set_ylabel("tight cycles / loose cycles", color=TXT)
    ax2.set_title("Crossover", color=TXT, fontsize=11, loc="left", pad=30)
    ax2.grid(color=GRID)
    ax2.set_axisbelow(True)
    ax2.legend(frameon=False, fontsize=8, loc="lower right")
    for s in ["top", "right"]:
        ax2.spines[s].set_visible(False)
    fig.text(0.01, 0.01, "VexRiscv full+cfu + LiteX, Verilator cycle-accurate; best tight = min(TIGHT, TIGHT_BUF), "
             "best loose = min(PIO, RES, DMA). Source: litex/sim/coupling_results.csv", fontsize=7, color=TXT2)
    fig.tight_layout(rect=(0, 0.03, 1, 1))
    fig.savefig(a.png, dpi=140)
    print("wrote", a.png, a.md)


if __name__ == "__main__":
    main()
