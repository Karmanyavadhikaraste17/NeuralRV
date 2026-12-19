#!/usr/bin/env python3
"""C nrv_mbqm / requant vs numpy qmath on 200k random + edge-case (x, M0, shift) triples."""
import os
import subprocess
import sys
import tempfile
import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import harness  # noqa: E402
from nrvc import qmath  # noqa: E402

SRC = r"""
#include <stdio.h>
#ifdef _WIN32
#include <io.h>
#include <fcntl.h>
#endif
#include "nrv_nn.h"
int main(void) {
#ifdef _WIN32
    _setmode(_fileno(stdin), _O_BINARY);
    _setmode(_fileno(stdout), _O_BINARY);
#endif
    int32_t x, m; int s;
    while (fread(&x, 4, 1, stdin) == 1 && fread(&m, 4, 1, stdin) == 1 && fread(&s, 4, 1, stdin) == 1) {
        int32_t r = nrv_mbqm(x, m, s);
        int32_t a = nrv_srdhm(x, m);
        fwrite(&r, 4, 1, stdout); fwrite(&a, 4, 1, stdout);
    }
    return 0;
}
"""


def main():
    rng = np.random.default_rng(0)
    n = 200000
    x = rng.integers(-(1 << 31), 1 << 31, n, dtype=np.int64)
    x[: n // 4] = rng.integers(-(1 << 20), 1 << 20, n // 4)
    edges = [-(1 << 31), (1 << 31) - 1, 0, -1, 1, 1 << 30, -(1 << 30)]
    x[n // 4: n // 4 + len(edges)] = edges
    M0 = rng.integers(1 << 30, 1 << 31, n, dtype=np.int64)
    M0[: 10] = (1 << 31) - 1
    sh = rng.integers(-31, 1, n)
    sh[n // 2: n // 2 + 1000] = rng.integers(0, 3, 1000)
    # keep left-shift cases in range (contract: x<<ls wraps; ls==0 in practice)
    # srdhm INT32_MIN*INT32_MIN case is unreachable for M0>=2^30 but test srdhm separately below
    d = tempfile.mkdtemp()
    c = os.path.join(d, "t.c")
    open(c, "w").write(SRC)
    exe = os.path.join(d, "t")
    subprocess.run(["gcc", "-O2", "-std=c99", "-I", harness.NN, c, "-o", exe], check=True)
    inp = np.stack([x, M0, sh], 1).astype(np.int32).tobytes()
    out = np.frombuffer(subprocess.run([exe], input=inp, capture_output=True, check=True).stdout,
                        dtype=np.int32).reshape(-1, 2)
    ref_m = qmath.mbqm(x, M0, sh)
    ref_a = qmath.srdhm(x, M0)
    ok_m = int((out[:, 0] == ref_m).sum())
    ok_a = int((out[:, 1] == ref_a).sum())
    print(f"  mbqm  C vs numpy: {ok_m}/{n}")
    print(f"  srdhm C vs numpy: {ok_a}/{n}")
    assert qmath.srdhm(-(1 << 31), -(1 << 31)) == (1 << 31) - 1
    # quantize_multiplier round-trip
    worst = 0.0
    for m in rng.uniform(1e-6, 4.0, 2000):
        q, s = qmath.quantize_multiplier(m)
        assert (1 << 30) <= q < (1 << 31) and -31 <= s <= 30
        worst = max(worst, abs(q * 2.0 ** (s - 31) - m) / m)
    print(f"  quantize_multiplier worst rel err {worst:.2e}")
    ok = ok_m == n and ok_a == n
    print("PASS" if ok else "FAIL")
    return 0 if ok else 1


if __name__ == "__main__":
    raise SystemExit(main())
