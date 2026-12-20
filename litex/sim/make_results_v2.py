#!/usr/bin/env python3
"""
make_results_v2.py -- assemble litex/RESULTS_v2.md from the measured data:

  RESULTS_v2_head.md.in          question, platform, methods                (hand-written)
  coupling_tables.md             per-layer tables  (make_coupling_report.py from coupling_results.csv)
  cwru_results.csv / cwru_layers.csv  whole CWRU models (run_cwru.py)  -> tables + cwru_models.png
  RESULTS_v2_cwru.md.in          findings on the whole-model runs           (hand-written)
  RESULTS_v2_tail.md.in          crossover findings, caveats                (hand-written)
  RESULTS_v2_platform.md.in      what ran on the platform, resources        (hand-written)

    python3 make_results_v2.py
"""
import os
import csv
from collections import defaultdict

HERE = os.path.dirname(os.path.abspath(__file__))
LX = os.path.abspath(os.path.join(HERE, ".."))
METHODS = ["SW", "TIGHT", "TIGHT_BUF", "LOOSE_RES", "LOOSE_DMA", "HYBRID", "HYBRID_ST"]
MODEL_DESC = {
    "CWRU_S":    "vibnet_cwru_s (W8A8)",
    "CWRU_S_W4": "vibnet_cwru_s_w4 (packed int4 weights, `_bp` hook, low plane off)",
    "CWRU_S_BP": "vibnet_cwru_s_bp (bit-plane cheap pass + margin-gated escalation)",
}


def rd(p):
    return open(p).read() if os.path.exists(p) else ""


def f(n):
    return f"{n:,}"


def cwru_section():
    e2e_p = os.path.join(HERE, "cwru_results.csv")
    lay_p = os.path.join(HERE, "cwru_layers.csv")
    if not os.path.exists(e2e_p):
        return "_(run `sim/run_cwru.py` to produce the whole-model results)_\n"
    e2e = list(csv.DictReader(open(e2e_p)))
    lay = list(csv.DictReader(open(lay_p)))
    out = ["### Table 6 - whole CWRU models: one inference, end to end (mcycle/minstret around `*_run()`)", "",
           "Unmodified nrvc-generated C + `sw/nrv_nn`; only the backend hook differs. Sample 0 of "
           "`cwru_noisy64.npz`, weight caches invalidated before the run (cold weights, warm I$). "
           "**check** = int8 logits of 3 real test windows bit-exact vs the host golden "
           "(`sw/cwru_bench/gen_golden.py`). *hook* = cycles inside the backend hook (separate "
           "profiling run); *CPU rest* = im2col, requant, pooling, argmax (identical code for every coupling).", "",
           "| model | method | cycles | x SW | instret | hook cycles | CPU rest | hook share | check |",
           "|---|---|---:|---:|---:|---:|---:|---:|---|"]
    hook = defaultdict(int)
    for r in lay:
        hook[(r["model"], r["method"])] += int(r["hook_cycles"])
    sw = {r["model"]: int(r["cycles"]) for r in e2e if r["method"] == "SW"}
    best = {}
    for r in e2e:
        m, c = r["model"], int(r["cycles"])
        if m not in best or c < best[m][1]:
            best[m] = (r["method"], c)
    for r in e2e:
        m, me, c = r["model"], r["method"], int(r["cycles"])
        h = hook[(m, me)]
        rest = c - h
        b = "**" if best[m][0] == me else ""
        act = {"1": " (exit)", "2": " (escalated)", "3": " (cheap)"}.get(r["action"], "")
        out.append(f"| {m}{act} | {me} | {b}{f(c)}{b} | {sw[m] / c:.2f} | {f(int(r['instret']))} | {f(h)} | "
                   f"{f(rest)} | {100 * h / c:.0f}% | {r['check']} |")
    out += ["", "### Table 7 - CWRU per weight matrix: cycles inside the hook (whole layer = all calls)", ""]
    for model in dict.fromkeys(r["model"] for r in lay):
        rows = [r for r in lay if r["model"] == model]
        tags = list(dict.fromkeys(r["wtag"] for r in rows))
        meths = [m for m in METHODS if any(r["method"] == m for r in rows)]
        out += [f"**{MODEL_DESC.get(model, model)}**", "",
                "| matrix | rows x cols x calls | " + " | ".join(meths) + " | winner | hybrid picked |",
                "|---|---|" + "---:|" * len(meths) + "---|---|"]
        for t in tags:
            rr = {r["method"]: r for r in rows if r["wtag"] == t}
            any_r = next(iter(rr.values()))
            cyc = {m: int(rr[m]["hook_cycles"]) for m in meths if m in rr}
            single = {m: v for m, v in cyc.items() if not m.startswith("HYBRID")}
            win = min(single, key=single.get)
            cells = []
            for m in meths:
                v = cyc.get(m)
                cells.append("-" if v is None else (f"**{f(v)}**" if m == win else f(v)))
            hyb = rr.get("HYBRID", rr.get("HYBRID_ST", {})).get("choice", "")
            out.append(f"| {t} | {any_r['rows']}x{any_r['cols']}x{any_r['calls']} | " + " | ".join(cells) +
                       f" | {win} | {hyb} |")
        out.append("")
    out.append("![cwru](cwru_models.png)\n")
    plot_cwru(e2e, hook)
    return "\n".join(out) + "\n"


def plot_cwru(e2e, hook):
    try:
        import matplotlib
        matplotlib.use("Agg")
        import matplotlib.pyplot as plt
    except ImportError:
        return
    BLUE, ORANGE, GRAY = "#257de0", "#f47230", "#b8b8b8"
    TXT, TXT2, GRID = "#191919", "#666666", "#e6e6e6"
    models = list(dict.fromkeys(r["model"] for r in e2e))
    fig, axes = plt.subplots(1, len(models), figsize=(4.2 * len(models), 3.6), sharey=False)
    if len(models) == 1:
        axes = [axes]
    for ax, model in zip(axes, models):
        rs = [r for r in e2e if r["model"] == model]
        names = [r["method"] for r in rs]
        tot = [int(r["cycles"]) / 1e6 for r in rs]
        hk = [hook[(model, r["method"])] / 1e6 for r in rs]
        rest = [t - h for t, h in zip(tot, hk)]
        y = list(range(len(rs)))[::-1]
        ax.barh(y, rest, color=GRAY, height=0.62, label="CPU rest (im2col, requant, pooling)",
                edgecolor="white", linewidth=1)
        cols = [BLUE if n.startswith("TIGHT") else ORANGE if n.startswith("LOOSE") else TXT2 for n in names]
        ax.barh(y, hk, left=rest, color=cols, height=0.62, edgecolor="white", linewidth=1)
        for yi, t in zip(y, tot):
            ax.text(t + max(tot) * 0.02, yi, f"{t:.2f}", va="center", fontsize=7.5, color=TXT)
        ax.set_yticks(y)
        ax.set_yticklabels(names, fontsize=8, color=TXT)
        ax.set_xlim(0, max(tot) * 1.18)
        ax.set_title(MODEL_DESC.get(model, model).split(" (")[0], fontsize=10, color=TXT, loc="left")
        ax.set_xlabel("M cycles per inference", fontsize=8, color=TXT2)
        ax.grid(axis="x", color=GRID, linewidth=0.8)
        ax.set_axisbelow(True)
        for s in ("top", "right"):
            ax.spines[s].set_visible(False)
        ax.tick_params(colors=TXT2, labelsize=7.5)
    from matplotlib.patches import Patch
    fig.legend(handles=[Patch(color=GRAY, label="CPU rest (im2col, requant, pooling)"),
                        Patch(color=TXT2, label="hook: SW / hybrid"),
                        Patch(color=BLUE, label="hook: tight (CFU)"),
                        Patch(color=ORANGE, label="hook: loose (bus VMM)")],
               loc="upper center", ncol=4, frameon=False, fontsize=8, bbox_to_anchor=(0.5, 1.02))
    fig.text(0.01, 0.005, "Whole-model inference on nrv_soc (Verilator, cycle-accurate). Source: litex/sim/cwru_results.csv, cwru_layers.csv",
             fontsize=7, color=TXT2)
    fig.tight_layout(rect=(0, 0.03, 1, 0.92))
    fig.savefig(os.path.join(LX, "cwru_models.png"), dpi=150)


def main():
    parts = [rd(os.path.join(LX, "RESULTS_v2_head.md.in")),
             rd(os.path.join(LX, "coupling_tables.md")),
             "\n## 2b. Whole CWRU vibration models (the flagship workload)\n\n" + cwru_section(),
             rd(os.path.join(LX, "RESULTS_v2_cwru.md.in")),
             rd(os.path.join(LX, "RESULTS_v2_tail.md.in")),
             rd(os.path.join(LX, "RESULTS_v2_platform.md.in"))]
    txt = "\n".join(p.rstrip() + "\n" for p in parts if p)
    open(os.path.join(LX, "RESULTS_v2.md"), "w").write(
        "<!-- generated by litex/sim/make_results_v2.py from the *.md.in parts and the CSVs - edit those -->\n" + txt)
    print("wrote", os.path.join(LX, "RESULTS_v2.md"))


if __name__ == "__main__":
    main()
