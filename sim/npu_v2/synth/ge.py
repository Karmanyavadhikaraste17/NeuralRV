#!/usr/bin/env python3
"""Convert a yosys generic-gate `stat` report into cell count, flip-flop count and
NAND2 gate-equivalents (GE). GE weights are typical static-CMOS ratios
(NAND2 = 1): NOT 0.67, NAND/NOR 1.0, AND/OR/ANDNOT/ORNOT 1.33, XOR/XNOR 2.33,
MUX2 2.33, DFF w/ async reset 5.33, DFF w/ async reset + enable 6.33, latch 3.33.
v2.1: flip-flops WITHOUT reset are weighted 1 GE less (4.33 / 5.33 with enable),
the sky130_fd_sc_hd dfxtp_1 vs dfrtp_1 area difference (20.0 vs 25.0 um^2, NAND2 = 3.75 um^2).
Older rows had no reset-less flops, so their numbers are unchanged.
These are an area PROXY only (no placement, wiring, or real library)."""
import re, sys, json
W = {'NOT': 0.67, 'NAND': 1.0, 'NOR': 1.0, 'AND': 1.33, 'OR': 1.33, 'ANDNOT': 1.33, 'ORNOT': 1.33,
     'XOR': 2.33, 'XNOR': 2.33, 'MUX': 2.33, 'BUF': 0.67}
cells = ff = ffr = 0; ge = 0.0; unknown = {}
for line in open(sys.argv[1]):
    m = re.match(r'\s+\$_(\w+?)_\s+(\d+)', line)
    if not m:
        m2 = re.match(r'\s+Number of cells:\s+(\d+)', line)
        continue
    t, n = m.group(1), int(m.group(2))
    cells += n
    if t.startswith(('DFF', 'SDFF', 'ALDFF', 'DFFE', 'SDFFE')):
        parts = t.split('_')
        has_rst = t.startswith(('SDFF', 'ALDFF')) or (len(parts) > 1 and any(ch in '01' for ch in parts[1]))
        w = 6.33 if 'E' in parts[0][3:] or t.startswith('DFFE') else 5.33
        ff += n; ffr += n if has_rst else 0
        ge += n * (w if has_rst else w - 1.0)
    elif t.startswith('DLATCH'):
        ff += n; ge += n * 3.33
    elif t in W:
        ge += n * W[t]
    else:
        unknown[t] = n
bb = [l.split()[0] for l in open(sys.argv[1]) if re.match(r'\s+nrv_\w+\s+\d+', l)]
depth = None
if len(sys.argv) > 3:
    for l in open(sys.argv[3]):
        m = re.search(r'Longest topological path in \S+ \(length=(\d+)\)', l)
        if m:
            depth = int(m.group(1))
r = dict(name=sys.argv[2], cells=cells, ffs=ff, ffs_reset=ffr, ge=round(ge), logic_depth=depth,
         unknown=unknown, blackboxes=bb)
print(json.dumps(r))
