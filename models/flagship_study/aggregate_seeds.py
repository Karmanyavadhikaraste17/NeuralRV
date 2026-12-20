#!/usr/bin/env python3
"""
Aggregate multi-seed flagship_study results (results_<arch>.json, results_<arch>_s1.json, ...)
into multi-seed mean +/- std / 95% CI and distribution-shift summary.
"""
import json
import math
import os
import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
OUT_JSON = os.path.join(HERE, "multiseed_summary.json")
OUT_MD = os.path.join(HERE, "MULTISEED_SUMMARY.md")


def load_arch(arch, seeds=(0, 1, 2)):
    out = []
    for s in seeds:
        fn = f"results_{arch}.json" if s == 0 else f"results_{arch}_s{s}.json"
        p = os.path.join(HERE, fn)
        if os.path.exists(p):
            out.append((s, json.load(open(p))))
    return out


def best_at(points, target):
    ok = [p for p in points if p[1] >= target - 1e-12]
    return min(ok, key=lambda p: p[0]) if ok else None


def iso_points(R, split="hard", en="sky130"):
    s = R["static"]
    a8 = s["INT8"]["acc"][split]
    E8 = s["INT8"]["E"][en]
    methods = {
        "(ii) static INT4": [(s["INT4"]["E"][en], s["INT4"]["acc"][split])],
        "(iii) static mixed (oracle on split)": [(m["E"][en], m["acc"][split]) for m in R["mixed"]]
        + [(E8, a8), (s["INT4"]["E"][en], s["INT4"]["acc"][split])],
        "(lit) INT4-model -> INT8-model": [(r["E"], r["acc"]) for r in R["two_model"][split][en]],
    }
    for key in ("bp_ptq/no_first", "bp_aware/no_first", "bp_aware/all"):
        sw = R["cascade"][key][split]["sweep"][en]
        methods[f"(iv) {key} full"] = [(r["E_full"], r["acc"]) for r in sw]
        methods[f"(v) {key} reuse"] = [(r["E_reuse"], r["acc"]) for r in sw]
        methods[f"(v+) {key} delta"] = [(r["E_delta"], r["acc"]) for r in sw]
    res = {}
    for tname, off in (("eq", 0.0), ("m025", 0.0025)):
        tgt = a8 - off
        res[tname] = {}
        for m, pts in methods.items():
            b = best_at(pts, tgt)
            res[tname][m] = None if b is None else (b[0] / E8)
    return a8, res


def summarize(vals):
    v = [x for x in vals if x is not None]
    n = len(v)
    if n == 0:
        return dict(n=0, n_tot=len(vals))
    arr = np.asarray(v, dtype=np.float64)
    sd = float(arr.std(ddof=1)) if n > 1 else 0.0
    ci = 1.96 * sd / math.sqrt(n) if n > 1 else 0.0
    return dict(n=n, n_tot=len(vals), mean=float(arr.mean()), sd=sd, ci95=ci,
                min=float(arr.min()), max=float(arr.max()), vals=[float(x) for x in v])


def main():
    summary = {}
    md = ["# Multi-Seed & Distribution-Shift Summary (CWRU Flagship Study)\n"]
    for arch in ("base", "small"):
        runs = load_arch(arch)
        if not runs:
            continue
        md.append(f"## Architecture `{arch}` (n_seeds={len(runs)})\n")
        a8_hard = [r["static"]["INT8"]["acc"]["hard"] for _, r in runs]
        a4_hard = [r["static"]["INT4"]["acc"]["hard"] for _, r in runs]
        a8_noisy = [r["static"]["INT8"]["acc"]["noisy"] for _, r in runs]
        a4_noisy = [r["static"]["INT4"]["acc"]["noisy"] for _, r in runs]
        md.append(
            f"- noisy: INT8 `{np.mean(a8_noisy)*100:.2f}% +/- {np.std(a8_noisy, ddof=1)*100:.2f}pp`, "
            f"INT4 `{np.mean(a4_noisy)*100:.2f}% +/- {np.std(a4_noisy, ddof=1)*100:.2f}pp`"
        )
        md.append(
            f"- hard: INT8 `{np.mean(a8_hard)*100:.2f}% +/- {np.std(a8_hard, ddof=1)*100:.2f}pp`, "
            f"INT4 `{np.mean(a4_hard)*100:.2f}% +/- {np.std(a4_hard, ddof=1)*100:.2f}pp`\n"
        )
        iso_by_seed = [iso_points(r)[1] for _, r in runs]
        methods = list(iso_by_seed[0]["eq"].keys())
        iso_sum = {}
        md.append("| method (hard SKY130) | =INT8 (reach / mean +/- sd) | INT8-0.25pp (reach / mean +/- sd) |")
        md.append("|---|---|---|")
        for m in methods:
            s_eq = summarize([x["eq"][m] for x in iso_by_seed])
            s_25 = summarize([x["m025"][m] for x in iso_by_seed])
            iso_sum[m] = dict(eq=s_eq, m025=s_25)
            f_eq = f"{s_eq['n']}/{s_eq['n_tot']}: {s_eq['mean']:.3f}+/-{s_eq['sd']:.3f}" if s_eq["n"] else f"0/{s_eq['n_tot']}"
            f_25 = f"{s_25['n']}/{s_25['n_tot']}: {s_25['mean']:.3f}+/-{s_25['sd']:.3f}" if s_25["n"] else f"0/{s_25['n_tot']}"
            md.append(f"| {m} | {f_eq} | {f_25} |")

        # Distribution shift summary (val_noisy_acc selection -> evaluated on hard)
        ds_picks = {}
        for vkey in ("val_acc", "val_noisy_acc"):
            for eps in ("eq_int8", "m025"):
                sel = [r["dist_shift"][vkey][eps] for _, r in runs if "dist_shift" in r]
                if sel:
                    ds_picks[f"{vkey}/{eps}"] = dict(
                        picked=[x["int4"] for x in sel],
                        hard_acc=summarize([x["hard_acc"] for x in sel]),
                        E_rel=summarize([x["E_rel"] for x in sel]),
                        drop_vs_int8_pp=summarize([(x["hard_acc"] - r["static"]["INT8"]["acc"]["hard"]) * 100
                                                   for x, (_, r) in zip(sel, runs)]),
                    )
        # Cascade fixed thresholds (bp_ptq/no_first and bp_aware/no_first) on hard across seeds
        casc_hard = {}
        for key in ("bp_ptq/no_first", "bp_aware/no_first"):
            E8_list = [r["static"]["INT8"]["E"]["sky130"] for _, r in runs]
            for thr in (8, 16, 24, 32):
                rows = [next(x for x in r["cascade"][key]["hard"]["sweep"]["sky130"] if x["thr"] == thr) for _, r in runs]
                erels = [row["E_reuse"] / e8 for row, e8 in zip(rows, E8_list)]
                drops = [(row["acc"] - r["static"]["INT8"]["acc"]["hard"]) * 100 for row, (_, r) in zip(rows, runs)]
                escs = [row["esc_rate"] * 100 for row in rows]
                casc_hard[f"{key}@thr={thr}"] = dict(
                    hard_acc=summarize([row["acc"] for row in rows]),
                    E_rel=summarize(erels),
                    drop_vs_int8_pp=summarize(drops),
                    esc_pct=summarize(escs),
                )
        md.append("\n### Distribution shift (`val_noisy_acc` / `val_acc` -> `hard`)\n")
        md.append("| policy (selected before shift) | hard acc (mean +/- sd) | vs INT8 (pp) | energy rel. INT8 |")
        md.append("|---|---|---|---|")
        for k, v in ds_picks.items():
            md.append(f"| static {k} ({v['picked']}) | {v['hard_acc']['mean']*100:.2f}+/-{v['hard_acc']['sd']*100:.2f}% | "
                      f"{v['drop_vs_int8_pp']['mean']:+.2f}pp | {v['E_rel']['mean']:.3f}x |")
        for k, v in casc_hard.items():
            md.append(f"| {k} (esc {v['esc_pct']['mean']:.1f}%) | {v['hard_acc']['mean']*100:.2f}+/-{v['hard_acc']['sd']*100:.2f}% | "
                      f"{v['drop_vs_int8_pp']['mean']:+.2f}pp | {v['E_rel']['mean']:.3f}x |")
        md.append("")
        summary[arch] = dict(
            n_seeds=len(runs),
            int8_noisy=summarize(a8_noisy),
            int4_noisy=summarize(a4_noisy),
            int8_hard=summarize(a8_hard),
            int4_hard=summarize(a4_hard),
            iso_hard_sky130=iso_sum,
            dist_shift_static=ds_picks,
            cascade_hard=casc_hard,
        )
    with open(OUT_JSON, "w") as f:
        json.dump(summary, f, indent=2)
    with open(OUT_MD, "w") as f:
        f.write("\n".join(md) + "\n")
    print(f"Wrote {OUT_MD} and {OUT_JSON}")


if __name__ == "__main__":
    main()
