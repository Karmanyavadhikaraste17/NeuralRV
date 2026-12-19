#!/usr/bin/env python3
"""Convert a yosys generic-gate `stat` report into cell count, flip-flop count and
NAND2 gate-equivalents (GE). GE weights are typical static-CMOS ratios
(NAND2 = 1): NOT 0.67, NAND/NOR 1.0, AND/OR/ANDNOT/ORNOT 1.33, XOR/XNOR 2.33,
MUX2 2.33, DFF w/ async reset 5.33, DFF w/ async reset + enable 6.33, latch 3.33.
These are an area PROXY only (no placement, wiring, or real library)."""
import re, sys, json
W = {'NOT': 0.67, 'NAND': 1.0, 'NOR': 1.0, 'AND': 1.33, 'OR': 1.33, 'ANDNOT': 1.33, 'ORNOT': 1.33,
     'XOR': 2.33, 'XNOR': 2.33, 'MUX': 2.33, 'BUF': 0.67}
cells = ff = 0; ge = 0.0; unknown = {}
for line in open(sys.argv[1]):
    m = re.match(r'\s+\$_(\w+?)_\s+(\d+)', line)
    if not m:
        m2 = re.match(r'\s+Number of cells:\s+(\d+)', line)
        continue
    t, n = m.group(1), int(m.group(2))
    cells += n
    if t.startswith(('DFF', 'SDFF', 'ALDFF', 'DFFE', 'SDFFE')):
        ff += n; ge += n * (6.33 if 'E' in t.split('_')[0][3:] or t.startswith('DFFE') else 5.33)
    elif t.startswith('DLATCH'):
        ff += n; ge += n * 3.33
    elif t in W:
        ge += n * W[t]
    else:
        unknown[t] = n
bb = [l.split()[0] for l in open(sys.argv[1]) if re.match(r'\s+nrv_\w+\s+\d+', l)]
r = dict(name=sys.argv[2], cells=cells, ffs=ff, ge=round(ge), unknown=unknown, blackboxes=bb)
print(json.dumps(r))
