#!/usr/bin/env python3
"""Run the nrvc test-suite:  python compiler/tests/run_all.py [--with-models]

  test_qmath   C requant primitives vs numpy (200k cases)
  test_ops     op coverage, 5 random models x 200 inputs, host C (ref + emulated NPU) == golden
  test_bitplane  bit-plane cascade: split identity, escalate == INT8 golden, C == golden cascade
                 under EXIT/ESCALATE/ACCEPT_CHEAP/SKIP policies (weak C hooks + legacy-NPU backend)
  --with-models  also: models/kws_dscnn/build_test.py (random DS-CNN, 100 inputs + rv32 build)
                 models/dht_anomaly/train.py, models/vibration/train.py (train + full report)
"""
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))


def run(path):
    print(f"=== {os.path.relpath(path, ROOT)}")
    r = subprocess.run([sys.executable, path], cwd=os.path.dirname(path))
    return r.returncode == 0


def main():
    ok = run(os.path.join(HERE, "test_qmath.py"))
    ok &= run(os.path.join(HERE, "test_ops.py"))
    ok &= run(os.path.join(HERE, "test_bitplane.py"))
    if "--with-models" in sys.argv:
        for p in ("models/kws_dscnn/build_test.py", "models/dht_anomaly/train.py", "models/vibration/train.py"):
            ok &= run(os.path.join(ROOT, p))
    print("ALL TESTS PASSED" if ok else "FAILURES")
    return 0 if ok else 1


if __name__ == "__main__":
    raise SystemExit(main())
