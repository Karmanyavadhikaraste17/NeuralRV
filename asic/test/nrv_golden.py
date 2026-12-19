"""
Bit-exact golden model of tt_um_neuralrv_vmm (asic/src).

Self-contained copy of the arithmetic in sim/npu_v2/golden.py (requant per
CONTRACTS.md s.1, INT4 packing s.2, confidence s.3) plus a transaction-level
model of the Tiny Tapeout wrapper (commands, BENCH PRNG, activity counters).
Pure Python integers, no floating point.
"""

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


def s6(v):
    v &= 0x3F
    return v - 64 if v & 0x20 else v


def srdhm(a, b):
    if a == INT32_MIN and b == INT32_MIN:
        return INT32_MAX
    ab = a * b
    nudge = (1 << 30) if ab >= 0 else (1 - (1 << 30))
    s = ab + nudge
    q = abs(s) >> 31
    q = q if s >= 0 else -q
    return wrap32(q)


def rdbpot(x, e):
    mask = (1 << e) - 1
    rem = x & mask
    thr = (mask >> 1) + (1 if x < 0 else 0)
    return (x >> e) + (1 if rem > thr else 0)


def requant(acc, bias, m0, shift, yzp, amin, amax):
    a = wrap32(acc + bias)
    ls, rs = max(shift, 0), max(-shift, 0)
    m = rdbpot(srdhm(wrap32(a << ls), wrap32(m0)), rs)
    v = yzp + m
    return min(max(v, amin), amax)


def pack_w4(w_even, w_odd):
    return ((w_odd & 0xF) << 4) | (w_even & 0xF)


def xorshift32(x):
    x ^= (x << 13) & M32
    x ^= x >> 17
    x ^= (x << 5) & M32
    return x & M32


class TTModel:
    """Transaction-level model of the TT top (N=4)."""

    def __init__(self, N=4, adaptive=True):
        self.N, self.NC, self.adaptive = N, 2 * N, adaptive
        self.w = [[0] * N for _ in range(N)]
        self.acc_e = [0] * N
        self.acc_o = [0] * N
        self.mode = self.zs = self.csrc = self.esc_en = 0
        self.row_en = (1 << N) - 1
        self.xzp = 0
        self.nout = self.NC
        self.bias, self.m0, self.shift = 0, 1 << 30, 0
        self.yzp, self.amin, self.amax = 0, -128, 127
        self.thr = self.budget = self.min_level = self.esc_cost = 0
        self.out8 = [0] * self.NC
        self.dec = dict(margin=0, idx=0, top1=0, top2=0, exit=0, escalate=0)
        self.cnt = dict(cycles=0, macs=0, gzero=0, grow=0, modesw=0)
        self.prng = 0x12345678
        self.spars = 0
        self.last_mode = 0

    # effective controls
    def eff(self):
        if self.adaptive:
            return self.mode, self.zs, self.row_en
        return 0, 0, (1 << self.N) - 1

    def set_mode(self, mode):
        if self.adaptive and mode != self.mode:
            self.cnt['modesw'] += 1
        self.mode = mode

    def push(self, x):
        """x: list of N unsigned bytes. one array pass."""
        N = self.N
        mode, zs, ren = self.eff()
        xs = [s8(v) - s8(self.xzp) for v in x]
        issued = 0
        for r in range(N):
            if not (ren >> r) & 1:
                continue
            se = so = 0
            for j in range(N):
                wb = self.w[r][j]
                go = (not zs) or (x[j] != (self.xzp & 0xFF) and wb != 0)
                if not go:
                    continue
                issued += 1
                if mode:
                    se += xs[j] * s4(wb)
                    so += xs[j] * s4(wb >> 4)
                else:
                    se += xs[j] * s8(wb)
            self.acc_e[r] = wrap32(self.acc_e[r] + se)
            if mode:
                self.acc_o[r] = wrap32(self.acc_o[r] + so)
        if self.adaptive:
            n_on = bin(ren).count('1') * N
            self.cnt['macs'] += issued
            self.cnt['gzero'] += n_on - issued
            self.cnt['grow'] += (N - bin(ren).count('1')) * N
        return issued

    def bench(self, count):
        for _ in range(count):
            p = self.prng
            prot = ((p >> 12) | (p << 20)) & M32
            x = []
            for j in range(self.N):
                zb = (prot >> (8 * j)) & 0xFF
                x.append(self.xzp & 0xFF if zb < self.spars else (p >> (8 * j)) & 0xFF)
            self.push(x)
            self.prng = xorshift32(p)
        if self.adaptive and count:
            self.cnt['cycles'] += count + 1

    def xpush(self, x):
        self.push(x)
        if self.adaptive:
            self.cnt['cycles'] += 2

    def y(self):
        mode, _, _ = self.eff()
        out = []
        for c in range(self.NC):
            if mode:
                out.append(self.acc_e[c // 2] if c % 2 == 0 else self.acc_o[c // 2])
            else:
                out.append(self.acc_e[c] if c < self.N else 0)
        return out

    def clear_acc(self):
        self.acc_e = [0] * self.N
        self.acc_o = [0] * self.N

    def cnt_clear(self):
        for k in self.cnt:
            self.cnt[k] = 0

    def post(self):
        y = self.y()
        q = [requant(y[c], self.bias, self.m0, self.shift, self.yzp, self.amin, self.amax)
             for c in range(self.nout)]
        for c in range(self.nout):
            self.out8[c] = q[c] & 0xFF
        vals = y[:self.nout] if self.csrc else q
        t1, i1, t2 = vals[0], 0, INT32_MIN
        for i, d in enumerate(vals[1:], start=1):
            if d > t1:
                t2, t1, i1 = t1, d, i
            elif d > t2:
                t2 = d
        margin = (t1 - t2) & M32
        ex = margin >= self.thr
        esc = (not ex) and bool(self.esc_en) and (self.budget >= self.min_level)
        if esc:
            self.budget = self.budget - self.esc_cost if self.budget >= self.esc_cost else 0
        self.dec = dict(margin=margin, idx=i1, top1=t1 & M32, top2=t2 & M32,
                        exit=int(ex), escalate=int(esc))
