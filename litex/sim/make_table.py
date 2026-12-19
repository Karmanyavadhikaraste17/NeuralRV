#!/usr/bin/env python3
"""results.csv -> markdown tables (cycles, speed-up vs SW, instret, IPC, MAC/cycle)."""
import csv
import sys
from collections import OrderedDict

MACS = {"MV16x64": 16 * 64, "MV64x64": 64 * 64, "MV256x256": 256 * 256, "MLP16-16-2": 16 * 16 + 2 * 16}

rows = list(csv.DictReader(open(sys.argv[1] if len(sys.argv) > 1 else "results.csv")))
by = OrderedDict()
for r in rows:
    by.setdefault((r["config"], r["workload"]), OrderedDict())[r["method"]] = r

for cfg in OrderedDict.fromkeys(r["config"] for r in rows):
    print(f"\n#### config `{cfg}`\n")
    print("| workload | method | cycles | speed-up vs SW (-O2) | speed-up vs SW_U4 | instret | IPC | MAC/cycle | check |")
    print("|---|---|---:|---:|---:|---:|---:|---:|---|")
    for (c, wl), ms in by.items():
        if c != cfg:
            continue
        sw = int(ms["SW"]["cycles"])
        swu = int(ms["SW_U4"]["cycles"]) if "SW_U4" in ms else None
        for m, r in ms.items():
            cy, ins = int(r["cycles"]), int(r["instret"])
            print(f"| {wl} | {m} | {cy} | {sw / cy:.2f}x | {(swu / cy) if swu else 0:.2f}x | {ins} | {ins / cy:.2f} | {MACS[wl] / cy:.3f} | {r['check']} |")
