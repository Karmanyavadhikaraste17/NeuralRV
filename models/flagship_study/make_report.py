#!/usr/bin/env python3
"""results_<arch>.json -> RESULTS.md tables (numbers only; the discussion text is in RESULTS_TEXT below)."""
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
SPLITS = ("clean", "noisy", "hard")


def pct(x):
    return f"{x * 100:.2f}%"


def uj(x):
    return f"{x / 1e6:.2f}"


def best_at(points, target):
    """min energy among (E, acc) with acc >= target"""
    ok = [p for p in points if p[1] >= target - 1e-12]
    return min(ok, key=lambda p: p[0]) if ok else None


def iso_table(R, split, en):
    s = R["static"]
    a8 = s["INT8"]["acc"][split]
    E8 = s["INT8"]["E"][en]
    targets = [("= static INT8", a8), ("INT8 - 0.25 pp", a8 - 0.0025), ("INT8 - 1 pp", a8 - 0.01)]
    methods = {
        "(i) static INT8": [(E8, a8)],
        "(ii) static INT4": [(s["INT4"]["E"][en], s["INT4"]["acc"][split])],
        "(iii) static mixed (greedy + QAT)": [(m["E"][en], m["acc"][split]) for m in R["mixed"]]
        + [(E8, a8), (s["INT4"]["E"][en], s["INT4"]["acc"][split])],
        "(lit) INT4-model -> INT8-model": [(r["E"], r["acc"]) for r in R["two_model"][split][en]],
    }
    for key in ("bp_ptq/no_first", "bp_aware/no_first", "bp_aware/all"):
        sw = R["cascade"][key][split]["sweep"][en]
        methods[f"(iv) {key} full recompute"] = [(r["E_full"], r["acc"]) for r in sw]
        methods[f"(v) {key} reuse (C impl.)"] = [(r["E_reuse"], r["acc"]) for r in sw]
        methods[f"(v+) {key} delta-reuse bound"] = [(r["E_delta"], r["acc"]) for r in sw]
    L = ["| method | " + " | ".join(f"target {n} ({pct(t)})" for n, t in targets) + " |",
         "|---|" + "---|" * len(targets)]
    for m, pts in methods.items():
        cells = []
        for _, t in targets:
            b = best_at(pts, t)
            cells.append("not reached" if b is None else f"{b[0] / E8:.3f}x ({pct(b[1])})")
        L.append(f"| {m} | " + " | ".join(cells) + " |")
    return "\n".join(L)


def arch_section(R):
    arch = R["arch"]
    s = R["static"]
    L = [f"## Architecture `{arch}`: {R['total_macs']} MACs / inference, layer MACs {R['layer_macs']}\n",
         f"Float (BN-folded) accuracy: " + ", ".join(f"{k} {pct(v)}" for k, v in R["float_acc"].items()) + "\n",
         "### Static operating points (bit-exact int8 golden model)\n",
         "| model | INT4 layers | val acc | clean | noisy | hard | uJ/inf SKY130 | uJ/inf 45nm-sys | MAC-equiv. ratio |",
         "|---|---|---|---|---|---|---|---|---|"]
    E8m = s["INT8"]["E"]["macs"]
    for nm in ("INT8", "INT4"):
        v = s[nm]
        L.append(f"| static {nm} (QAT) | {'all' if nm == 'INT4' else '-'} | - | " +
                 " | ".join(pct(v["acc"][k]) for k in SPLITS) +
                 f" | {uj(v['E']['sky130'])} | {v['E']['45nm'] / 1e3:.0f} nJ | {v['E']['macs'] / E8m:.3f} |")
    for m in R["mixed"]:
        L.append(f"| mixed (greedy+QAT) | {m['int4'] or '-'} | {pct(m['val_acc'])} | " +
                 " | ".join(pct(m["acc"][k]) for k in SPLITS) +
                 f" | {uj(m['E']['sky130'])} | {m['E']['45nm'] / 1e3:.0f} nJ | {m['E']['macs'] / E8m:.3f} |")
    L.append(f"\nStatic INT8 on the INT8-only baseline core (13.54 pJ/MAC): {uj(s['INT8']['E']['sky130_baseline_core'])} uJ.\n")
    L.append("Greedy path (validation accuracy of the PTQ probe that chose each step): " +
             " -> ".join(f"{p['int4'] or '[]'} {pct(p['val_ptq'])}" for p in R["greedy_path"]) + "\n")
    L.append("### Bit-plane cascades: cheap pass vs exact INT8 pass\n")
    L.append("| weights / bit-plane layers | split | cheap-pass acc | INT8 (escalated) acc | reuse store | mean delta density of later bp-layer inputs |")
    L.append("|---|---|---|---|---|---|")
    for key, v in R["cascade"].items():
        for k in SPLITS:
            c = v[k]
            dd = ", ".join(f"op{a}: {b * 100:.0f}%" for a, b in c["delta_density"].items())
            L.append(f"| {key} | {k} | {pct(c['acc_cheap'])} | {pct(c['acc_full'])} | {c['store_bytes']} B | {dd} |")
    for split in ("noisy", "hard", "clean"):
        L.append(f"\n### Iso-accuracy energy, {split} test (energy relative to static INT8; SKY130 per-MAC estimate)\n")
        L.append(iso_table(R, split, "sky130"))
        L.append(f"\nSame with pure MAC counts (W4 MAC = 1/2):\n")
        L.append(iso_table(R, split, "macs"))
    for key in ("bp_ptq/no_first", "bp_aware/no_first"):
        L.append(sweep_tables(R, key))
    L.append("\n### Energy-level policy (EXIT / ESCALATE / ACCEPT_CHEAP / SKIP)\n")
    L.append("f_low = share of inferences arriving while energy_level < min_level (ACCEPT_CHEAP), f_skip = share below "
             "skip_level (SKIP). acc(answered) excludes skipped events, acc(all) counts them as misses.\n")
    L.append("| model | split | threshold | esc. rate (high energy) | f_low | f_skip | acc (answered) | acc (all events) | mean uJ |")
    L.append("|---|---|---|---|---|---|---|---|---|")
    for p in R["policy"]:
        if p["f_low"] in (0.0, 0.5, 1.0) and (p["f_skip"] == 0 or p["f_low"] == 0.0):
            L.append(f"| {p['model']} | {p['split']} | {p['thr']} | {p['esc_rate'] * 100:.1f}% | {p['f_low']:.2f} | "
                     f"{p['f_skip']:.2f} | {pct(p['acc_answered'])} | {pct(p['acc_all_events'])} | {p['E_uJ']:.2f} |")
    L.append(f"\nPlots: `pareto_{R['arch']}_<split>_<sky130|macs>.png`, `policy_{R['arch']}.png`.\n")
    return "\n".join(L)


def sweep_tables(R, key):
    s = R["static"]
    L = []
    L.append(f"\n### Threshold sweep, `{key}`, noisy test (SKY130 uJ/inference; static INT8 = {uj(s['INT8']['E']['sky130'])})\n")
    L.append("| threshold | escalation rate | accuracy | (iv) full recompute | (v) reuse | (v+) delta bound |")
    L.append("|---|---|---|---|---|---|")
    for r in R["cascade"][key]["noisy"]["sweep"]["sky130"]:
        if r["thr"] in (0, 1, 2, 4, 6, 8, 12, 16, 24, 32, 64, 1 << 20):
            L.append(f"| {r['thr'] if r['thr'] < 1 << 20 else 'inf'} | {r['esc_rate'] * 100:.1f}% | {pct(r['acc'])} | "
                     f"{uj(r['E_full'])} | {uj(r['E_reuse'])} | {uj(r['E_delta'])} |")
    for split in ("noisy", "hard"):
        eb = R["cascade"][key][split].get("esc_by_snr")
        if eb:
            L.append(f"\nEscalation rate by SNR ({split}, `{key}`, threshold 8): " + "; ".join(
                f"{b['snr']} dB: {b['esc'] * 100:.0f}% (cheap {pct(b['acc_cheap'])}, INT8 {pct(b['acc_full'])})"
                for b in eb["8"] if True))
    return "\n".join(L)


def main():
    arches = sys.argv[1:] or ["base", "small"]
    parts = [open(os.path.join(HERE, "RESULTS_TEXT.md")).read()]
    for a in arches:
        p = os.path.join(HERE, f"results_{a}.json")
        if os.path.exists(p):
            parts.append(arch_section(json.load(open(p))))
    with open(os.path.join(HERE, "RESULTS.md"), "w") as f:
        f.write("\n\n".join(parts) + "\n")
    print("wrote RESULTS.md")


if __name__ == "__main__":
    main()
