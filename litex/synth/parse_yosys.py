#!/usr/bin/env python3
"""Summarise yosys_compare.sh logs into a markdown table (generic estimates)."""
import os
import re
import sys

out, designs = sys.argv[1], sys.argv[2:]


def last_stat(path):
    """Return {cell_type: count} and memory bits from the LAST stat block of a log."""
    if not os.path.exists(path):
        return None, None
    txt = open(path, errors="replace").read()
    blocks = txt.split("Number of wires:")
    if len(blocks) < 2:
        return None, None
    blk = blocks[-1].split("\n\n")[0] if False else blocks[-1]
    cells = {}
    for m in re.finditer(r"^\s+(\$?[\w\$\\.]+)\s+(\d+)\s*$", blk, re.M):
        cells[m[1]] = cells.get(m[1], 0) + int(m[2])
    mb = re.findall(r"Number of memory bits:\s+(\d+)", blk)
    return cells, (int(mb[0]) if mb else 0)


def ltp(path):
    if not os.path.exists(path):
        return None
    m = re.findall(r"Longest topological path in \S+ \(length=(\d+)\)", open(path, errors="replace").read())
    return int(m[-1]) if m else None


def muls(path):
    if not os.path.exists(path):
        return "?"
    txt = open(path, errors="replace").read().split("Number of wires:")[-1]
    ms = re.findall(r"^\s+\$mul_(\d+)\s+(\d+)\s*$", txt, re.M)
    if not ms:
        n = re.findall(r"^\s+\$mul\s+(\d+)\s*$", txt, re.M)
        return n[0] if n else "0"
    return ", ".join(f"{c}x{w}b" for w, c in ms)


rows = []
for d in designs:
    c4e, _ = last_stat(os.path.join(out, f"{d}_c4e.log"))
    l4, mem = last_stat(os.path.join(out, f"{d}_depth.log"))
    le = c4e.get("cycloneive_lcell_comb", 0) if c4e else None
    ff = c4e.get("dffeas", 0) if c4e else None
    m9k = sum(v for k, v in (c4e or {}).items() if "ram" in k.lower() or "altsyncram" in k.lower()) if c4e else None
    lut = l4.get("$lut", 0) if l4 else None
    ff4 = sum(v for k, v in (l4 or {}).items() if "DFF" in k or "dff" in k) if l4 else None
    rows.append((d, le, ff, m9k, lut, ff4, (l4 or {}).get('$mem_v2', 0) if l4 else None, ltp(os.path.join(out, f"{d}_depth.log")), muls(os.path.join(out, f"{d}_mul.log"))))

print("| design | C4E LUT4 cells | C4E FFs | C4E RAM blocks | LUT4 cells (depth flow) | FFs (depth flow) | $mem cells kept | LUT4 logic depth (ltp) | multipliers (width) |")
print("|---|---|---|---|---|---|---|---|---|")
for r in rows:
    print("| " + " | ".join("n/a" if v is None else str(v) for v in r) + " |")
