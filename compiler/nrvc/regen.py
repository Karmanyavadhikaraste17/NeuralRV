"""Re-generate C from a saved <name>.qgraph.pkl (same integers, current codegen / kernel API).

    python -m nrvc.regen models/vibration/build/vibnet_ee/vibnet_ee.qgraph.pkl [--name N] [-o DIR]

Used after a kernel-API change (e.g. wave 3: folded bias + backend hooks) so that firmware test
vectors generated from the old graph stay valid: the quantized graph is unchanged, only the C text is.
"""
import argparse
import os
import pickle

from . import planner, codegen


def regen(pkl, out_dir=None, name=None, banner="regenerated from qgraph"):
    with open(pkl, "rb") as f:
        Q = pickle.load(f)
    if not hasattr(Q, "cascade"):
        Q.cascade = None
    name = name or os.path.basename(pkl).replace(".qgraph.pkl", "")
    out_dir = out_dir or os.path.dirname(os.path.abspath(pkl))
    pl = planner.plan(Q)
    hdr, src = codegen.generate(Q, pl, name=name, banner=banner)
    with open(os.path.join(out_dir, f"{name}.h"), "w") as f:
        f.write(hdr)
    with open(os.path.join(out_dir, f"{name}.c"), "w") as f:
        f.write(src)
    return Q, pl


def main(argv=None):
    ap = argparse.ArgumentParser()
    ap.add_argument("pkl")
    ap.add_argument("-o", "--out")
    ap.add_argument("--name")
    a = ap.parse_args(argv)
    Q, pl = regen(a.pkl, a.out, a.name)
    print(f"[nrvc.regen] {a.pkl}: {len(Q.ops)} ops, arena {pl['arena']} B")


if __name__ == "__main__":
    main()
