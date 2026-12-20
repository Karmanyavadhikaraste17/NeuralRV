"""
Bit-exact golden model of tt_um_neuralrv_vmm (asic/src).

Self-contained copy of the arithmetic in sim/npu_v2/golden.py (requant per
CONTRACTS.md s.1, INT4 packing s.2, confidence s.3) plus a transaction-level
model of the Tiny Tapeout wrapper (commands, BENCH PRNG, activity counters,
v2.1 bit-plane jobs with partial-sum-reuse escalation, CONTRACTS.md s.5).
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


def bp_split(w):
    """CONTRACTS.md s.5: w in [-119, 119] -> (hi, lo), w == 16*hi + lo."""
    assert -119 <= w <= 119
    hi = (w + 8) >> 4
    lo = w - 16 * hi
    assert -7 <= hi <= 7 and -8 <= lo <= 7
    return hi, lo


EXIT, ESCALATE, ACCEPT, SKIP = 0, 1, 2, 3
PH_OFF, PH_HI, PH_LO, PH_DONE = 0, 1, 2, 3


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
        self.cnt = dict(lops=0, lops_lo=0, d_exit=0, d_esc=0, d_acc=0, d_skip=0)
        self.counters = adaptive
        # v2.1 bit-plane job state
        self.bp_full = self.bp_auto = self.bp_skip_en = self.bp_lvl_src = 0
        self.e_level = self.skip_level = 0
        self.elvl = 0            # uio_in[3:2]
        self.phase = PH_OFF
        self.dcode, self.dvalid, self.lvl_used = EXIT, 0, 0
        self.prng = 0x12345678
        self.spars = 0
        self.last_mode = 0

    # effective controls
    def eff(self):
        if self.adaptive:
            return (self.mode or self.phase != PH_OFF), self.zs, self.row_en
        return 0, 0, (1 << self.N) - 1

    def set_mode(self, mode):
        """CFG command: also ends a BP job."""
        self.mode = mode
        self.phase = PH_OFF

    # ---- v2.1 BP job -----------------------------------------------------
    def bp_start(self):
        if not self.adaptive:
            return
        lvl = self.elvl if self.bp_lvl_src else self.e_level
        self.lvl_used = lvl
        if self.bp_skip_en and lvl < self.skip_level:
            self.phase, self.dcode, self.dvalid = PH_DONE, SKIP, 1
            if self.counters:
                self.cnt['d_skip'] = (self.cnt['d_skip'] + 1) & 0xFF
        else:
            self.phase, self.dvalid = PH_HI, 0
            self.clear_acc()

    def push(self, x):
        """x: list of N unsigned bytes. one array pass."""
        N = self.N
        mode, zs, ren = self.eff()
        s16 = 16 if (self.adaptive and self.phase == PH_HI) else 1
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
            self.acc_e[r] = wrap32(self.acc_e[r] + s16 * se)
            if mode:
                self.acc_o[r] = wrap32(self.acc_o[r] + s16 * so)
        if not self.adaptive:
            issued = N * N
        if self.counters:
            self.cnt['lops'] = (self.cnt['lops'] + issued) & M32
            if self.phase == PH_LO:
                self.cnt['lops_lo'] = (self.cnt['lops_lo'] + issued) & M32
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

    def xpush(self, x):
        self.push(x)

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

    def dec_word(self):
        return (self.dvalid << 7) | (self.phase << 4) | self.dcode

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
        bp_on = self.adaptive and self.phase != PH_OFF
        esc = (not ex) and bool(self.esc_en) and (not bp_on) and (self.budget >= self.min_level)
        if esc:
            self.budget = self.budget - self.esc_cost if self.budget >= self.esc_cost else 0
        self.dec = dict(margin=margin, idx=i1, top1=t1 & M32, top2=t2 & M32,
                        exit=int(ex), escalate=int(esc))
        if bp_on and self.phase == PH_HI:
            if self.bp_full:
                d = ESCALATE
            elif ex:
                d = EXIT
            elif self.bp_auto and self.lvl_used >= self.min_level:
                d = ESCALATE
            else:
                d = ACCEPT
            self.dcode, self.dvalid = d, 1
            self.phase = PH_LO if d == ESCALATE else PH_DONE
            if self.counters:
                k = {EXIT: 'd_exit', ESCALATE: 'd_esc', ACCEPT: 'd_acc'}[d]
                self.cnt[k] = (self.cnt[k] + 1) & 0xFF
        elif bp_on and self.phase == PH_LO:
            self.phase = PH_DONE

    def pins(self):
        """(exit, escalate) decision pins uio_out[6], uio_out[7]."""
        if self.adaptive and self.phase != PH_OFF:
            return (int(self.dvalid and self.dcode == EXIT), int(self.dvalid and self.dcode == ESCALATE))
        return self.dec['exit'], self.dec['escalate']
