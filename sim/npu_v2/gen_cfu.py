#!/usr/bin/env python3
"""
Command-stream generator + golden model for nrv_vmm_cfu (CFU-Playground style).
cfu_vec.hex line: fid(12, low 10 used) | in0(32) | in1(32) | exp(32) | mask(32)
"""
import argparse
import os
import random

import golden as G

M32 = 0xFFFFFFFF


def fid(f3, f7=0):
    return ((f7 & 0x7F) << 3) | (f3 & 7)


class CfuModel:
    def __init__(self, depth=256):
        self.acc0 = self.acc1 = 0
        self.xzp, self.yzp, self.amin, self.amax = 0, 0, -128, 127
        self.m0, self.shift, self.zs = 0x40000000, 0, 1
        self.wbuf = [0] * depth
        self.depth = depth
        self.wptr = 0
        self.k = [0] * 12         # macs, gz, cyc(unchecked), ms, cmds, dec, esc, mhi, exit, esc, acc, skip
        self.lvl, self.skipl = 0, 0
        self.last_w4 = 0
        self.conf = G.Confidence()
        self.cbuf = []
        self.dec = dict(margin=0, idx=0, exit=0, escalate=0, top1=0, top2=0)

    def mac(self, x, w, w4, clr, s16=0):
        slo = shi = nact = 0
        for j in range(4):
            xb, wb = (x >> (8 * j)) & 0xFF, (w >> (8 * j)) & 0xFF
            if self.zs and (xb == (self.xzp & 0xFF) or wb == 0):
                continue
            nact += 1
            xs = G.s8(xb) - G.s8(self.xzp)
            slo += xs * (G.s4(wb) if w4 else (wb & 0xF))
            shi += xs * G.s4(wb >> 4)
        a0 = 0 if clr else self.acc0
        a1 = 0 if (clr and w4) else self.acc1
        sc = 16 if s16 else 1
        self.acc0 = G.wrap32(a0 + (sc * slo if w4 else (shi << 4) + slo))
        if w4:
            self.acc1 = G.wrap32(a1 + sc * shi)
        self.k[0] += nact
        if s16:
            self.k[7] += nact
        self.k[1] += 4 - nact
        if w4 != self.last_w4:
            self.k[3] += 1
        self.last_w4 = w4
        return self.acc0

    def run(self, f3, f7, in0, in1):
        """returns (output, mask)"""
        out, mask = 0, M32
        if f3 in (0, 1, 2):
            if f3 == 2:
                w = self.wbuf[self.wptr]
                self.wptr = (self.wptr + 1) % self.depth
                w4 = (f7 >> 1) & 1
                s16 = w4 & ((f7 >> 2) & 1)
            else:
                w, w4 = in1, int(f3 == 1)
                s16 = int(f3 == 1) & ((f7 >> 1) & 1)
            out = self.mac(in0, w, w4, f7 & 1, s16)
        elif f3 == 3:
            if f7 == 0: self.wbuf[in0 % self.depth] = in1
            elif f7 == 1: self.wptr = in0 % self.depth
            elif f7 == 2: out = self.wbuf[in0 % self.depth]
            elif f7 == 3: out = self.wptr
        elif f3 == 4:
            if f7 == 0: out = self.acc0
            elif f7 == 1: out = self.acc1
            elif f7 == 2: self.acc0, self.acc1 = G.wrap32(in0), G.wrap32(in1)
            elif f7 == 3: self.xzp = G.s8(in0)
            elif f7 == 4: self.m0, self.shift = G.wrap32(in0), ((in1 & 0x3F) ^ 0x20) - 0x20
            elif f7 == 5: self.yzp, self.amin, self.amax = G.s8(in0), G.s8(in0 >> 8), G.s8(in0 >> 16)
            elif f7 == 6:
                sel = in0 & 0xF
                out = self.k[sel] if sel < 12 else 0
                if sel == 2: mask = 0                         # cycle count: timing dependent
            elif f7 == 7: self.k = [0] * 12
            elif f7 == 8: self.conf.cfg(in0 & 3, in1)
            elif f7 == 9:
                out = [self.conf.threshold, self.conf.budget, self.conf.min_level, self.conf.esc_cost][in0 & 3]
            elif f7 == 10: self.zs = in0 & 1
            elif f7 == 11: out = self.dec['top1']
            elif f7 == 12: out = self.dec['top2']
            elif f7 == 13:                       # returns the previous {skip, lvl}
                out = (self.skipl << 16) | self.lvl
                self.lvl, self.skipl = in0 & 0xFFFF, in1 & 0xFFFF
            elif f7 == 14:
                out = int(self.lvl < self.skipl)
                self.k[11] += out
            elif f7 == 15:
                out = G.bp_policy(self.dec['exit'], self.lvl, self.conf.min_level,
                                  auto_esc=bool(in0 & 2), force=bool(in0 & 1))
                self.k[8 + out] += 1
        elif f3 == 5:
            out = G.requant(G.wrap32(in0), G.wrap32(in1), self.m0, self.shift, self.yzp, self.amin, self.amax)
        elif f3 == 6:
            if f7 in (0, 1):
                self.cbuf.append(G.wrap32(in0))
                if f7 == 1:
                    self.dec = self.conf.decide(self.cbuf, True)
                    self.k[5] += 1
                    self.k[6] += self.dec['escalate']
                    self.cbuf = []
                    out = self.dec['margin']
            elif f7 == 2:
                out = (self.dec['exit'] << 31) | (self.dec['escalate'] << 30) | self.dec['idx']
        elif f3 == 7:
            out = 0x21000001 if f7 == 1 else 0x4E524346
        self.k[4] += 1
        if f3 == 4 and f7 == 7:
            self.k = [0] * 12
        self.k = [v & M32 for v in self.k]
        return out & M32, mask


def gen(out, count, rng):
    m = CfuModel()
    lines = []
    nmac = [0]

    def cmd(f3, f7=0, in0=0, in1=0):
        o, mask = m.run(f3, f7, in0 & M32, in1 & M32)
        lines.append('%03x%08x%08x%08x%08x' % (fid(f3, f7), in0 & M32, in1 & M32, o, mask))
        if f3 <= 2: nmac[0] += 1

    def rb(sp):
        return 0 if rng.random() < sp else rng.randint(0, 255)

    nbp = [0]

    def bp_seq():
        """bit-plane dot products: hi plane (S16, clear) then lo plane on top == INT8 dot."""
        we = [rng.choice([rng.randint(-119, 119), -119, 119, 0]) for _ in range(4)]
        wo = [rng.choice([rng.randint(-119, 119), -119, 119, 0]) for _ in range(4)]
        n = rng.randint(1, 4)
        xs = [sum(rng.randint(0, 255) << (8 * j) for j in range(4)) for _ in range(n)]
        hb = [G.pack_w4(*[G.bp_split(we[j])[0], G.bp_split(wo[j])[0]]) for j in range(4)]
        lb = [G.pack_w4(*[G.bp_split(we[j])[1], G.bp_split(wo[j])[1]]) for j in range(4)]
        hw = sum(b << (8 * j) for j, b in enumerate(hb))
        lw = sum(b << (8 * j) for j, b in enumerate(lb))
        for i, x in enumerate(xs):
            cmd(1, 2 | int(i == 0), x, hw)          # hi plane, x16
        for x in xs:
            cmd(1, 0, x, lw)                        # lo plane on top
        exp_e = exp_o = 0
        for x in xs:
            for j in range(4):
                xv = G.s8(x >> (8 * j)) - G.s8(m.xzp)
                exp_e += xv * we[j]; exp_o += xv * wo[j]
        assert m.acc0 == G.wrap32(exp_e) and m.acc1 == G.wrap32(exp_o), 'cfu BP != INT8 dot'
        cmd(4, 1)                                   # read acc1
        # same through the INT8 MAC
        for i, x in enumerate(xs):
            cmd(0, int(i == 0), x, sum((we[j] & 0xFF) << (8 * j) for j in range(4)))
        assert m.acc0 == G.wrap32(exp_e)
        nbp[0] += 1

    cmd(7)
    cmd(7, 1)
    for t in range(count):
        r = rng.random()
        if r < 0.08:
            bp_seq()
            continue
        if r < 0.11:
            cmd(4, 13, rng.choice([0, 50, 500, rng.randint(0, 0xFFFF)]), rng.choice([0, 100, 1000]))
            cmd(4, 14)
            cmd(4, 15, rng.randint(0, 3))
            continue
        r = rng.random()
        sp = rng.choice([0, 0.3, 0.6, 0.9])
        if r < 0.05:
            cmd(4, 3, rng.choice([0, 0x80, rng.randint(0, 255)]))
        elif r < 0.08:
            cmd(4, 10, rng.randint(0, 1))
        elif r < 0.30:
            x = sum(rb(sp) << (8 * j) for j in range(4))
            if rng.random() < sp: x = sum((m.xzp & 0xFF) << (8 * j) for j in range(4))
            cmd(0, int(rng.random() < 0.2), x, sum(rb(sp) << (8 * j) for j in range(4)))
        elif r < 0.45:
            x = sum(rb(sp) << (8 * j) for j in range(4))
            cmd(1, int(rng.random() < 0.2) | (2 if rng.random() < 0.3 else 0), x,
                sum(rb(sp) << (8 * j) for j in range(4)))
        elif r < 0.55:
            cmd(3, 0, rng.randrange(256), sum(rb(sp) << (8 * j) for j in range(4)))
        elif r < 0.57:
            cmd(3, 1, rng.randrange(256))
        elif r < 0.60:
            cmd(3, 2, rng.randrange(256))
        elif r < 0.70:
            cmd(2, rng.randint(0, 7), sum(rb(sp) << (8 * j) for j in range(4)))
        elif r < 0.75:
            cmd(4, rng.choice([0, 1, 9, 11, 12]), rng.randint(0, 3))
        elif r < 0.78:
            cmd(4, 2, rng.randint(G.INT32_MIN, G.INT32_MAX), rng.randint(G.INT32_MIN, G.INT32_MAX))
        elif r < 0.82:
            cmd(4, 4, rng.randint(1 << 30, (1 << 31) - 1), rng.randint(-20, 3))
        elif r < 0.84:
            lo = rng.randint(-128, 0)
            cmd(4, 5, (rng.randint(-20, 20) & 0xFF) | ((lo & 0xFF) << 8) | ((rng.randint(lo, 127) & 0xFF) << 16))
        elif r < 0.90:
            cmd(5, 0, rng.choice([rng.randint(-(1 << 20), 1 << 20), rng.randint(G.INT32_MIN, G.INT32_MAX)]),
                rng.randint(-5000, 5000))
        elif r < 0.95:
            n = rng.randint(1, 6)
            for i in range(n):
                cmd(6, 1 if i == n - 1 else 0, rng.randint(-100, 100))
            cmd(6, 2)
        elif r < 0.97:
            cmd(4, 8, rng.randint(0, 3), rng.choice([0, 3, 10, 50]))
        elif r < 0.99:
            cmd(4, 6, rng.randint(0, 15))
        else:
            cmd(4, 7)
    for s in range(12):
        cmd(4, 6, s)
    lines.append('fff' + '0' * 32)
    with open(os.path.join(out, 'cfu_vec.hex'), 'w') as f:
        f.write('\n'.join(lines) + '\n')
    return len(lines) - 1, nmac[0], nbp[0]


if __name__ == '__main__':
    ap = argparse.ArgumentParser()
    ap.add_argument('out')
    ap.add_argument('--seed', type=int, default=1)
    ap.add_argument('--count', type=int, default=5000)
    a = ap.parse_args()
    os.makedirs(a.out, exist_ok=True)
    n, nm, nb = gen(a.out, a.count, random.Random(a.seed))
    print('cfu commands:', n, 'mac commands:', nm, 'bit-plane sequences (== INT8 dot):', nb)
