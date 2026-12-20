#!/usr/bin/env python3
"""pJ/MAC table (v2.1 vs v2.0) and post-layout break-even escalation rates.

usage: energy_table.py <v2.1 power_vcd.json> <v2.0 adaptive power_vcd.json>
                       <v2.0 baseline power_vcd.json> [out.json]

MAC = one INT8-weight x INT8-activation product of the layer (a W4A8 / BP-plane
MAC counts as one MAC of its 4-bit weight; the BP escalated layer counts each
INT8 weight once, so its energy is E(hi window) + E(lo window) over the same MACs).
"""
import json, sys


def load(p):
    return {c["name"]: c for c in json.load(open(p))["cases"]}


def find(cases, *subs):
    for n, c in cases.items():
        if all(s in n for s in subs):
            return c
    return None


v21, v20, base = load(sys.argv[1]), load(sys.argv[2]), load(sys.argv[3])
out = {}
rows = []


def row(label, c21, c20):
    r = dict(workload=label)
    for tag, c in (("v21", c21), ("v20", c20)):
        if c:
            r[f"{tag}_mW"] = c["total_W"] * 1e3
            r[f"{tag}_pJ"] = c.get("pJ_per_MAC")
            r[f"{tag}_pJ_above_idle"] = c.get("pJ_per_MAC_above_idle")
    rows.append(r)
    return r


row("idle (clock running)", find(v21, "idle"), find(v20, "idle"))
for sp in ("0%", "50%", "80%"):
    row(f"W8A8 + zero-skip, {sp}", find(v21, "W8A8 + zero-skip", sp), find(v20, "W8A8 + zero-skip", sp))
row("W8A8 dense, zero-skip off", find(v21, "W8A8 dense"), find(v20, "W8A8 dense"))
for sp in ("0%", "50%", "80%"):
    row(f"W4A8 + zero-skip, {sp}", find(v21, "W4A8", sp), find(v20, "W4A8", sp))
row("W8A8 half width, 0%", find(v21, "half width"), find(v20, "half width"))
row("byte-serial job K=64 + POST", find(v21, "byte-serial"), find(v20, "byte-serial"))

bp = {}
for sp in ("0%", "50%"):
    hi = find(v21, "BP cheap", sp)
    lo = find(v21, "BP escalation", sp)
    if not (hi and lo):
        continue
    idle = find(v21, "idle")["total_W"]
    macs = hi["dense_macs"]
    e_hi = hi["energy_J"] / macs * 1e12
    e_lo = lo["energy_J"] / lo["dense_macs"] * 1e12
    a_hi = hi["pJ_per_MAC_above_idle"]
    a_lo = lo["pJ_per_MAC_above_idle"]
    rows.append(dict(workload=f"BP cheap pass (hi plane), {sp}", v21_mW=hi["total_W"] * 1e3,
                     v21_pJ=e_hi, v21_pJ_above_idle=a_hi))
    rows.append(dict(workload=f"BP escalation lo pass only, {sp}", v21_mW=lo["total_W"] * 1e3,
                     v21_pJ=e_lo, v21_pJ_above_idle=a_lo))
    rows.append(dict(workload=f"BP escalated layer (hi + lo), {sp}", v21_pJ=e_hi + e_lo,
                     v21_pJ_above_idle=a_hi + a_lo))
    w8 = find(v21, "W8A8 + zero-skip", sp)
    w4 = find(v21, "W4A8", sp)
    b0 = find(base, "baseline", "0%" if sp == "0%" else "50%")
    refs = {"v2.1 chip, W8A8 (same chip)": w8, "v2.0 INT8-only baseline chip, W8A8": b0}
    be = []
    for name, ref in refs.items():
        if not ref:
            continue
        for kind, k in (("chip", "pJ_per_MAC"), ("above idle", "pJ_per_MAC_above_idle")):
            eref = ref[k]
            ch, cl = (e_hi, e_lo) if kind == "chip" else (a_hi, a_lo)
            reuse = (eref - ch) / cl
            w4c = w4[k] if w4 else None
            w8c = w8[k] if w8 else None
            full = (eref - w4c) / w8c if (w4c and w8c) else None
            be.append(dict(reference=name, basis=kind, E_ref=eref, E_cheap=ch, E_esc_adds=cl,
                           p_star_reuse=reuse, E_W4A8=w4c, E_W8A8=w8c, p_star_full_recompute=full))
    bp[sp] = be
out["rows"] = rows
out["break_even"] = bp
if len(sys.argv) > 4:
    json.dump(out, open(sys.argv[4], "w"), indent=1)


def f(v, d=2):
    return "–" if v is None else f"{v:.{d}f}"


print("| workload @50 MHz, tt | v2.1 P [mW] | v2.1 pJ/MAC chip / above idle | v2.0 P [mW] | v2.0 pJ/MAC chip / above idle |")
print("|---|---|---|---|---|")
for r in rows:
    print(f"| {r['workload']} | {f(r.get('v21_mW'))} | {f(r.get('v21_pJ'))} / {f(r.get('v21_pJ_above_idle'))} "
          f"| {f(r.get('v20_mW'))} | {f(r.get('v20_pJ'))} / {f(r.get('v20_pJ_above_idle'))} |")
print()
print("| sparsity | reference | basis | E_ref | cheap | escalation adds | p* partial-sum reuse | p* full recompute (W4A8 then W8A8) |")
print("|---|---|---|---|---|---|---|---|")
for sp, be in bp.items():
    for b in be:
        print(f"| {sp} | {b['reference']} | {b['basis']} | {f(b['E_ref'])} | {f(b['E_cheap'])} | {f(b['E_esc_adds'])} "
              f"| **{f(b['p_star_reuse'])}** | {f(b['p_star_full_recompute'])} |")
