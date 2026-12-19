#!/usr/bin/env python3
"""Count signal toggles (bit transitions) in a VCD file.
usage: toggle.py file.vcd [regex-of-signal-names-to-report]
Prints total toggles over all nets plus toggles of the nets matching the regex.
Initial x->value assignments are not counted."""
import re
import sys


def count(path, pat=None):
    rx = re.compile(pat) if pat else None
    ids = {}          # id -> (width, [names])
    scope = []
    val = {}
    tog = {}
    with open(path) as f:
        in_defs = True
        for line in f:
            if in_defs:
                t = line.split()
                if not t:
                    continue
                if t[0] == '$scope':
                    scope.append(t[2])
                elif t[0] == '$upscope':
                    scope.pop()
                elif t[0] == '$var':
                    w, code, name = int(t[2]), t[3], t[4]
                    ids.setdefault(code, [w, []])[1].append('.'.join(scope + [name]))
                elif t[0] == '$enddefinitions':
                    in_defs = False
                continue
            c = line[0]
            if c in '01xz':
                code, v = line[1:].strip(), c
            elif c == 'b':
                v, code = line[1:].split()
            else:
                continue
            old = val.get(code)
            if old is not None and not set(old + v) & set('xzXZ'):
                w = ids[code][0]
                a = int(old, 2) if old else 0
                b = int(v, 2) if v else 0
                tog[code] = tog.get(code, 0) + bin((a ^ b) & ((1 << w) - 1)).count('1')
            val[code] = v
    total = sum(tog.values())
    sel = 0
    if rx:
        for code, n in tog.items():
            if any(rx.search(nm) for nm in ids[code][1]):
                sel += n
    return total, sel


if __name__ == '__main__':
    t, s = count(sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else None)
    print('total_toggles', t, 'selected_toggles', s)
