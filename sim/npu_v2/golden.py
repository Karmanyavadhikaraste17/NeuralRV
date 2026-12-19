#!/usr/bin/env python3
"""
NeuralRV NPU v2 - bit-exact golden models (pure integer math).

* requant()            : CONTRACTS.md s.1 (SRDHM + RDBPOT + zp + clamp)
* Confidence           : CONTRACTS.md s.3 + energy-budget policy
* CoreModel            : cycle-accurate model of rtl/npu_v2/nrv_vmm_core.v
                         (incl. activity counters)
* pack_w4 / unpack     : CONTRACTS.md s.2 INT4 packing
Everything uses Python ints; int32 wrap is emulated explicitly.
"""
import numpy as np

INT32_MIN = -(1 << 31)
INT32_MAX = (1 << 31) - 1
M32 = 0xFFFFFFFF


def wrap32(v):
    v &= M32
    return v - (1 << 32) if v & 0x80000000 else v


def s8(v):
    v &= 0xFF
    return v - 256 if v & 0x80 else v


def s4(v):
    v &= 0xF
    return v - 16 if v & 0x8 else v


# --------------------------------------------------------------------------
# Requantization (CONTRACTS.md s.1)
# --------------------------------------------------------------------------
def srdhm(a, b):
    if a == INT32_MIN and b == INT32_MIN:
        return INT32_MAX
    ab = a * b
    nudge = (1 << 30) if ab >= 0 else (1 - (1 << 30))
    s = ab + nudge
    q = abs(s) >> 31          # C division truncates toward zero
    q = q if s >= 0 else -q
    return wrap32(q)


def rdbpot(x, e):
    mask = (1 << e) - 1
    rem = x & mask
    thr = (mask >> 1) + (1 if x < 0 else 0)
    return (x >> e) + (1 if rem > thr else 0)


def mbqm(x, m0, shift):
    ls = max(shift, 0)
    rs = max(-shift, 0)
    return rdbpot(srdhm(wrap32(x << ls), m0), rs)


def requant(acc, bias, m0, shift, yzp, amin, amax):
    a = wrap32(acc + bias)
    v = yzp + mbqm(a, wrap32(m0), shift)
    return min(max(v, amin), amax)


# --------------------------------------------------------------------------
# INT4 packing (CONTRACTS.md s.2): byte = (w_odd & 0xF) << 4 | (w_even & 0xF)
# --------------------------------------------------------------------------
def pack_w4(w_even, w_odd):
    return ((w_odd & 0xF) << 4) | (w_even & 0xF)


# --------------------------------------------------------------------------
# Confidence + policy
# --------------------------------------------------------------------------
class Confidence:
    def __init__(self):
        self.threshold = 0
        self.budget = 0
        self.min_level = 0
        self.esc_cost = 0

    def cfg(self, addr, val):
        val &= M32
        if addr == 0: self.threshold = val
        elif addr == 1: self.budget = val
        elif addr == 2: self.min_level = val
        else: self.esc_cost = val

    def decide(self, vals, esc_en=True):
        """vals: list of signed int32. returns dict (and updates budget)."""
        t1, i1, t2 = vals[0], 0, INT32_MIN
        for i, d in enumerate(vals[1:], start=1):
            if d > t1:
                t2, t1, i1 = t1, d, i
            elif d > t2:
                t2 = d
        margin = (t1 - t2) & M32
        ex = margin >= self.threshold
        esc = (not ex) and esc_en and (self.budget >= self.min_level)
        if esc:
            self.budget = self.budget - self.esc_cost if self.budget >= self.esc_cost else 0
        return dict(margin=margin, idx=i1, top1=t1, top2=t2, exit=int(ex),
                    escalate=int(esc), budget=self.budget)


# --------------------------------------------------------------------------
# Cycle-accurate core model
# --------------------------------------------------------------------------
class CoreModel:
    def __init__(self, N, adaptive=True):
        self.N = N
        self.adaptive = adaptive
        self.wreg = [[0] * N for _ in range(N)]     # unsigned bytes
        self.areg = [[0] * N for _ in range(N)]
        self.act = [[0] * N for _ in range(N)]
        self.acc_e = [0] * N
        self.acc_o = [0] * N
        self.v1 = 0
        self.mode1 = 0
        self.ren1 = 0
        self.mode_prev = 0
        self.cnt = dict(cycles=0, macs=0, gzero=0, grow=0, modesw=0)
        # quasi-static inputs
        self.mode = 0
        self.zs = 0
        self.row_en = (1 << N) - 1
        self.xzp = 0

    def eff(self):
        if self.adaptive:
            return self.mode, self.zs, self.row_en
        return 0, 0, (1 << self.N) - 1

    def y(self):
        N = self.N
        mode, _, _ = self.eff()
        out = []
        for c in range(2 * N):
            if mode:
                out.append(self.acc_e[c // 2] if c % 2 == 0 else self.acc_o[c // 2])
            else:
                out.append(self.acc_e[c] if c < N else 0)
        return out

    def cycle(self, w_we=0, w_row=0, w_data=None, x_valid=0, x_data=None,
              acc_clear=0, cnt_clear=0, w_be=None):
        N = self.N
        mode, zs, ren = self.eff()
        xs = [0] * N
        xnz = [0] * N
        if x_valid:
            for j in range(N):
                xs[j] = s8(x_data[j]) - s8(self.xzp)
                xnz[j] = int((x_data[j] & 0xFF) != (self.xzp & 0xFF))
        # lane_go (pre-edge weights)
        go = [[0] * N for _ in range(N)]
        if x_valid:
            for r in range(N):
                if (ren >> r) & 1:
                    for j in range(N):
                        if self.adaptive:
                            go[r][j] = int((not zs) or (xnz[j] and self.wreg[r][j] != 0))
                        else:
                            go[r][j] = 1
        # stage 1 accumulate (pre-edge state)
        new_e, new_o = list(self.acc_e), list(self.acc_o)
        if acc_clear:
            new_e = [0] * N
            new_o = [0] * N
        elif self.v1:
            for r in range(N):
                if not ((self.ren1 >> r) & 1):
                    continue
                slo = shi = 0
                for j in range(N):
                    if not self.act[r][j]:
                        continue
                    w = self.wreg[r][j]
                    a = self.areg[r][j]
                    if self.mode1:
                        slo += a * s4(w)
                        shi += a * s4(w >> 4)
                    else:
                        slo += a * (w & 0xF)
                        shi += a * s4(w >> 4)
                if self.mode1:
                    new_e[r] = wrap32(self.acc_e[r] + slo)
                    new_o[r] = wrap32(self.acc_o[r] + shi)
                else:
                    new_e[r] = wrap32(self.acc_e[r] + (shi << 4) + slo)
        # counters (pre-edge)
        busy = x_valid or self.v1
        if cnt_clear:
            for k in self.cnt: self.cnt[k] = 0
        else:
            if busy: self.cnt['cycles'] += 1
            if mode != self.mode_prev: self.cnt['modesw'] += 1
            if x_valid:
                ngo = sum(map(sum, go))
                roff = N - bin(ren).count('1')
                self.cnt['macs'] += ngo
                self.cnt['gzero'] += (N - roff) * N - ngo
                self.cnt['grow'] += roff * N
            for k in self.cnt: self.cnt[k] &= M32
        self.mode_prev = mode
        # register updates
        self.acc_e, self.acc_o = new_e, new_o
        if x_valid:
            for r in range(N):
                if (ren >> r) & 1:
                    for j in range(N):
                        self.act[r][j] = go[r][j]
                        if go[r][j]:
                            self.areg[r][j] = xs[j]
            self.mode1 = mode
            self.ren1 = ren
        self.v1 = int(bool(x_valid))
        if w_we:
            for j in range(N):
                if (not self.adaptive) or w_be is None or (w_be >> j) & 1:
                    self.wreg[w_row][j] = w_data[j] & 0xFF


def ref_vmm(W, x, xzp):
    """Plain reference: W [C x K] ints, x [K] ints -> int32-wrapped sums"""
    W = np.asarray(W, dtype=np.int64)
    xv = np.asarray(x, dtype=np.int64) - xzp
    return [wrap32(int(v)) for v in W @ xv]
