#!/usr/bin/env python3
"""Export a class-balanced set of real Speech Commands test clips for the firmware demos.

    python models/kws_dscnn/export_testvec.py [--data-dir ~/speech_commands_v0.02] [--per-class 5]

Reads the MFCC feature cache written by run_kws_pc.py (features_full.npz, outside the
repo) and the normalisation (mu, sd) stored in pretrained/dscnn*_testvec64.npz, picks
--per-class clips of each of the 12 classes from the official test split (fixed seed)
and writes pretrained/dscnn{64,32}_testvec_balanced.npz (X, y, idx, mu, sd).
No retraining is needed; it takes a few seconds.
"""
import argparse
import os

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
PRE = os.path.join(HERE, "pretrained")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--data-dir", default=os.path.join(os.path.expanduser("~"), "speech_commands_v0.02"))
    ap.add_argument("--per-class", type=int, default=5)
    a = ap.parse_args()
    d = np.load(os.path.join(a.data_dir, "features_full.npz"))
    X, y = d["X_test"], d["y_test"]
    rng = np.random.default_rng(2026)
    idx = np.concatenate([np.sort(rng.choice(np.flatnonzero(y == c), a.per_class, replace=False))
                          for c in range(int(y.max()) + 1)])
    for tag in ("dscnn64", "dscnn32"):
        ref = np.load(os.path.join(PRE, f"{tag}_testvec64.npz"))
        mu, sd = float(ref["mu"]), float(ref["sd"])
        out = os.path.join(PRE, f"{tag}_testvec_balanced.npz")
        np.savez_compressed(out, X=((X[idx] - mu) / sd).astype(np.float32), y=y[idx], idx=idx, mu=mu, sd=sd)
        print(f"wrote {out}: {len(idx)} clips, {a.per_class} per class")


if __name__ == "__main__":
    main()
