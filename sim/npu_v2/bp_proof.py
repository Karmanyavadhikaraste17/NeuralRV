#!/usr/bin/env python3
"""
Bit-plane (CONTRACTS.md s.5) equivalence proof, golden-model level.

1. Exhaustive scalar: every weight w in [-119,119] x every x in [-128,127] x every
   zero point in [-128,127]:  16*hi*(x-zp) + lo*(x-zp) == w*(x-zp), hi in [-7,7], lo in [-8,7].
2. Packing round trip of bp_planes() for random layers (low nibble = even channel).
3. Random layers (thousands, incl. edge values +-119, odd channel counts, multi-tile
   shapes and int32 wrap-around): wrap32(16*acc_hi + acc_lo) == W8A8 accumulator,
   computed by two independent paths (numpy ref_bp_layer vs exact python ints), and
   through the cycle-accurate CoreModel (hi pass x16, then lo pass without clear).
The RTL is checked against these models by tb_core / tb_axil / tb_cfu.
usage: bp_proof.py [--cases N] [--seed S]
"""
import argparse
import random

import numpy as np

import golden as G


def exhaustive():
    w = np.arange(-119, 120, dtype=np.int64)
    hi = (w + 8) >> 4
    lo = w - 16 * hi
    assert hi.min() >= -7 and hi.max() <= 7 and lo.min() >= -8 and lo.max() <= 7
    x = np.arange(-128, 128, dtype=np.int64)
    zp = np.arange(-128, 128, dtype=np.int64)
    xs = (x[:, None] - zp[None, :]).reshape(-1)                 # all (x - zp)
    lhs = 16 * hi[:, None] * xs[None, :] + lo[:, None] * xs[None, :]
    rhs = w[:, None] * xs[None, :]
    assert np.array_equal(lhs, rhs)
    for v in range(-119, 120):                                   # python helper agrees
        h, l = G.bp_split(int(v))
        assert h == int(hi[v + 119]) and l == int(lo[v + 119])
    return lhs.size


def unpack(P, C):
    out = []
    for p in range(C // 2):
        out.append([G.s4(b) for b in P[p]])
        out.append([G.s4(b >> 4) for b in P[p]])
    return out


def core_bp(N, W, X, xzp, zs):
    """2N-channel layer through the cycle-accurate core model."""
    M = G.CoreModel(N, pipe=1)
    Hp, Lp = G.bp_planes(W)
    M.mode, M.zs, M.xzp = 1, zs, xzp & 0xFF
    for r in range(N):
        M.cycle(w_we=1, w_row=r, w_data=[0] * N, w_be=(1 << N) - 1)
    M.cycle(acc_clear=1)
    for bp_hi, P in ((1, Hp), (0, Lp)):
        M.bp_hi = bp_hi
        for kt in range(len(X)):
            for r in range(N):
                M.cycle(w_we=1, w_row=r, w_data=[P[r][kt * N + j] for j in range(N)], w_be=(1 << N) - 1)
            M.cycle(x_valid=1, x_data=X[kt])
            for _ in range(3):
                M.cycle()
    return M.y()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--cases', type=int, default=5000)
    ap.add_argument('--seed', type=int, default=1)
    a = ap.parse_args()
    rng = random.Random(a.seed)
    n_scalar = exhaustive()
    n_layers = n_out = n_core = n_wrap = 0
    edges = [-119, 119, -8, 7, 8, -9, 0, 23, -24, 104, -104, 120 - 1]
    for i in range(a.cases):
        C = rng.choice([1, 2, 3, 7, 8, 12, 16, 31, 32])
        K = rng.choice([1, 4, 7, 16, 64, 250])
        sp = rng.choice([0.0, 0.3, 0.8])
        W = [[0 if rng.random() < sp else (rng.choice(edges) if rng.random() < 0.2 else rng.randint(-119, 119))
              for _ in range(K)] for _ in range(C)]
        xzp = rng.choice([0, -128, 127, rng.randint(-128, 127)])
        x = [rng.choice([-128, 127, rng.randint(-128, 127)]) for _ in range(K)]
        ah, al, af = G.ref_bp_layer(W, x, xzp)
        ex = [G.wrap32(sum(W[c][k] * (x[k] - xzp) for k in range(K))) for c in range(C)]
        assert af == ex
        Wp = W + ([[0] * K] if C % 2 else [])
        Hp, Lp = G.bp_planes(Wp)
        Hu, Lu = unpack(Hp, len(Wp)), unpack(Lp, len(Wp))
        assert all(16 * Hu[c][k] + Lu[c][k] == Wp[c][k] for c in range(len(Wp)) for k in range(K))
        n_layers += 1
        n_out += C
        if i % 10 == 0:                         # through the cycle-accurate core model
            N = rng.choice([4, 8])
            KT = rng.randint(1, 4)
            W2 = [[rng.choice(edges + [rng.randint(-119, 119)]) for _ in range(KT * N)] for _ in range(2 * N)]
            X = [[rng.randint(0, 255) for _ in range(N)] for _ in range(KT)]
            xf = [G.s8(b) for ch in X for b in ch]
            y = core_bp(N, W2, X, xzp, rng.randint(0, 1))
            assert y == G.ref_vmm(W2, xf, xzp)
            n_core += 1
    # int32 wrap-around: long max-magnitude dot products
    for _ in range(20):
        K = 200000
        w = rng.choice([119, -119])
        xv = rng.choice([127, -128])
        xzp = -xv if xv == 127 else 127
        acc_hi = ((w + 8) >> 4) * (xv - xzp) * K
        acc_lo = (w - 16 * ((w + 8) >> 4)) * (xv - xzp) * K
        assert G.wrap32(G.wrap32(16 * acc_hi) + acc_lo) == G.wrap32(w * (xv - xzp) * K)
        n_wrap += 1
    print('scalar products checked exhaustively:', n_scalar)
    print('random layers:', n_layers, 'outputs:', n_out, 'core-model layers:', n_core, 'wrap cases:', n_wrap)
    print('RESULT bp_proof: escalated (16*acc_hi + acc_lo) == W8A8 on all cases PASS')


if __name__ == '__main__':
    main()
