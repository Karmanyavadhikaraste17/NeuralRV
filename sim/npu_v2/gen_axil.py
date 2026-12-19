#!/usr/bin/env python3
"""
Scenario generator + functional golden model for nrv_vmm_axil.

Produces axil_vec.hex: one AXI-Lite transaction per line
   op(4) | strb(4) | addr(24) | data(32) | mask(32)
   op 0 = write, 1 = read & compare under mask, 2 = poll until (rd & mask) == data,
   op 3 = end, 4 = idle `data` cycles
The model (AxilModel) mirrors the sequencer semantics documented in
rtl/npu_v2/README.md and reuses golden.CoreModel for the array + counters.
"""
import argparse
import os
import random

import golden as G

M32 = 0xFFFFFFFF

# register word offsets (byte address = 4 * idx)
R_ID, R_INFO, R_CTRL, R_STATUS = 0x00, 0x01, 0x02, 0x03
R_ROWEN_A, R_KT, R_WBASE_A, R_WBASE_B, R_XBASE, R_NOUT_A = 0x04, 0x05, 0x06, 0x07, 0x08, 0x09
R_XZP, R_YZP, R_AMIN, R_AMAX, R_ROWEN_B, R_NOUT_B = 0x0A, 0x0B, 0x0C, 0x0D, 0x0E, 0x0F
R_THR, R_BUD, R_MINL, R_COST = 0x10, 0x11, 0x12, 0x13
R_MARGIN, R_T1IDX, R_T1, R_T2 = 0x14, 0x15, 0x16, 0x17
R_PUSH, R_PUSHL, R_POFF_A, R_POFF_B = 0x18, 0x19, 0x1A, 0x1B
R_KCYC, R_CCYC, R_MACS, R_GZ, R_GR, R_MS, R_WRD, R_XRD, R_TSK, R_ESC, R_DEC = range(0x20, 0x2B)
T_ACC, T_OUT8, T_BIAS, T_M0, T_SHIFT = 0x40, 0x60, 0x80, 0xA0, 0xC0


class AxilModel:
    def __init__(self, N, wbytes=1024, xbytes=1024):
        self.N, self.NC = N, 2 * N
        self.wdepth, self.xdepth = wbytes // N, xbytes // N
        self.memwin = max(1024, wbytes, xbytes)
        self.wmem = [[0] * N for _ in range(self.wdepth)]
        self.xmem = [[0] * N for _ in range(self.xdepth)]
        self.core = G.CoreModel(N)
        self.conf = G.Confidence()
        self.r = dict(rowen_a=(1 << N) - 1, rowen_b=(1 << N) - 1, kt=0, wbase_a=0, wbase_b=0,
                      xbase=0, nout_a=N, nout_b=N, poff_a=0, poff_b=0, xzp=0, yzp=0,
                      amin=-128, amax=127)
        self.ctrl = 0
        self.bias = [0] * self.NC
        self.m0 = [0x40000000] * self.NC
        self.shift = [0] * self.NC
        self.out8 = [0] * self.NC
        self.k = dict(wreads=0, xreads=0, tskip=0, escal=0, dec=0)
        self.dec = dict(margin=0, idx=0, top1=0, top2=0, exit=0, escalate=0)
        self.st_done = self.st_esc = self.pass_b = 0
        self.cur_mode = 0
        self.push_buf = []

    # ---------------------------------------------------------------- writes
    def write(self, idx, val):
        val &= M32
        r = self.r
        sx8 = lambda v: G.s8(v)
        if idx == R_CTRL:
            if val & (1 << 8):
                for k in self.k: self.k[k] = 0
                self.core.cycle(cnt_clear=1)
            self.ctrl = val & 0xFE
            if val & 1:
                self.run()
        elif idx == R_STATUS:
            if val & 2: self.st_done = 0
        elif idx == R_ROWEN_A: r['rowen_a'] = val & ((1 << self.N) - 1)
        elif idx == R_KT: r['kt'] = val & 0xFFFF
        elif idx == R_WBASE_A: r['wbase_a'] = val & 0xFFFF
        elif idx == R_WBASE_B: r['wbase_b'] = val & 0xFFFF
        elif idx == R_XBASE: r['xbase'] = val & 0xFFFF
        elif idx == R_NOUT_A: r['nout_a'] = val & 0x3F
        elif idx == R_NOUT_B: r['nout_b'] = val & 0x3F
        elif idx == R_XZP: r['xzp'] = sx8(val)
        elif idx == R_YZP: r['yzp'] = sx8(val)
        elif idx == R_AMIN: r['amin'] = sx8(val)
        elif idx == R_AMAX: r['amax'] = sx8(val)
        elif idx == R_ROWEN_B: r['rowen_b'] = val & ((1 << self.N) - 1)
        elif idx == R_POFF_A: r['poff_a'] = val & (self.NC - 1)
        elif idx == R_POFF_B: r['poff_b'] = val & (self.NC - 1)
        elif R_THR <= idx <= R_COST: self.conf.cfg(idx - R_THR, val)
        elif idx in (R_PUSH, R_PUSHL):
            self.push_buf.append(G.wrap32(val))
            if idx == R_PUSHL:
                self.decide(self.push_buf, True)
                self.push_buf = []
        elif T_BIAS <= idx < T_BIAS + self.NC: self.bias[idx - T_BIAS] = G.wrap32(val)
        elif T_M0 <= idx < T_M0 + self.NC: self.m0[idx - T_M0] = G.wrap32(val)
        elif T_SHIFT <= idx < T_SHIFT + self.NC:
            v = val & 0x3F
            self.shift[idx - T_SHIFT] = v - 64 if v & 0x20 else v

    def write_mem(self, which, word, sub, data, strb=0xF):
        mem = self.wmem if which == 'w' else self.xmem
        for b in range(4):
            if (strb >> b) & 1:
                mem[word][4 * sub + b] = (data >> (8 * b)) & 0xFF

    def read_mem(self, which, word, sub):
        mem = self.wmem if which == 'w' else self.xmem
        return sum(mem[word][4 * sub + b] << (8 * b) for b in range(4))

    # ---------------------------------------------------------------- sequencer
    def decide(self, vals, esc_en):
        d = self.conf.decide(vals, esc_en)
        self.dec = d
        self.k['dec'] += 1
        if d['escalate']: self.k['escal'] += 1
        return d

    def set_mode(self, m):
        self.cur_mode = m
        self.core.mode = m
        self.core.cycle()                    # mode-switch counter samples here

    def one_pass(self, wbase, rowen, nout, poff):
        N, c, r = self.N, self.core, self.r
        c.zs = (self.ctrl >> 3) & 1
        c.row_en = rowen
        c.xzp = r['xzp'] & 0xFF
        for kt in range(r['kt']):
            xw = self.xmem[(r['xbase'] + kt) % self.xdepth]
            self.k['xreads'] += 1
            allz = all(b == (r['xzp'] & 0xFF) for b in xw)
            if (c.zs and allz) or rowen == 0:
                self.k['tskip'] += 1
                continue
            be = sum(1 << j for j in range(N) if not (c.zs and xw[j] == (r['xzp'] & 0xFF)))
            for row in range(N):
                if (rowen >> row) & 1:
                    self.k['wreads'] += 1
                    c.cycle(w_we=1, w_row=row, w_be=be,
                            w_data=self.wmem[((wbase + (kt << (N.bit_length() - 1)) + row) & 0xFFFF) % self.wdepth])
            c.cycle(x_valid=1, x_data=xw)
            c.cycle()
            c.cycle()
        if not (self.ctrl >> 7) & 1 or nout == 0:
            return None
        y = c.y()
        vals = []
        for ch in range(nout):
            p = (ch + poff) % self.NC
            q = G.requant(y[ch], self.bias[p], self.m0[p], self.shift[p], r['yzp'], r['amin'], r['amax'])
            self.out8[ch] = q
            vals.append(y[ch] if (self.ctrl >> 5) & 1 else q)
        return self.decide(vals, not self.pass_b)

    def run(self):
        r, NC = self.r, self.NC
        self.pass_b = 0
        self.st_esc = 0
        self.set_mode((self.ctrl >> 2) & 1)
        if (self.ctrl >> 1) & 1:
            self.core.cycle(acc_clear=1)
        d = self.one_pass(r['wbase_a'], r['rowen_a'], min(r['nout_a'], NC), r['poff_a'])
        if d is not None and d['escalate'] and (self.ctrl >> 4) & 1:
            self.pass_b = 1
            self.st_esc = 1
            self.set_mode(0)
            self.core.cycle(acc_clear=1)
            self.one_pass(r['wbase_b'], r['rowen_b'], min(r['nout_b'], NC), r['poff_b'])
        self.st_done = 1

    # ---------------------------------------------------------------- reads
    def read(self, idx):
        r, c, k, d = self.r, self.core, self.k, self.dec
        if idx == R_ID: return 0x4E525632
        if idx == R_INFO: return (self.N << 24) | ((self.wdepth & 0xFFF) << 12) | (self.xdepth & 0xFFF)
        if idx == R_CTRL: return self.ctrl & 0xFE
        if idx == R_STATUS:
            return (self.st_done << 1) | (d['exit'] << 2) | (d['escalate'] << 3) | (self.st_esc << 4) | \
                   (self.cur_mode << 5) | (self.pass_b << 6)
        simple = {R_ROWEN_A: r['rowen_a'], R_KT: r['kt'], R_WBASE_A: r['wbase_a'], R_WBASE_B: r['wbase_b'],
                  R_XBASE: r['xbase'], R_NOUT_A: r['nout_a'], R_NOUT_B: r['nout_b'], R_ROWEN_B: r['rowen_b'],
                  R_XZP: r['xzp'], R_YZP: r['yzp'], R_AMIN: r['amin'], R_AMAX: r['amax'],
                  R_POFF_A: r['poff_a'], R_POFF_B: r['poff_b'],
                  R_THR: self.conf.threshold, R_BUD: self.conf.budget, R_MINL: self.conf.min_level,
                  R_COST: self.conf.esc_cost, R_MARGIN: d['margin'], R_T1IDX: d['idx'],
                  R_T1: d.get('top1', 0), R_T2: d.get('top2', 0),
                  R_CCYC: c.cnt['cycles'], R_MACS: c.cnt['macs'], R_GZ: c.cnt['gzero'], R_GR: c.cnt['grow'],
                  R_MS: c.cnt['modesw'], R_WRD: k['wreads'], R_XRD: k['xreads'], R_TSK: k['tskip'],
                  R_ESC: k['escal'], R_DEC: k['dec']}
        if idx in simple: return simple[idx] & M32
        if T_ACC <= idx < T_ACC + self.NC: return c.y()[idx - T_ACC] & M32
        if T_OUT8 <= idx < T_OUT8 + self.NC: return self.out8[idx - T_OUT8] & M32
        if T_BIAS <= idx < T_BIAS + self.NC: return self.bias[idx - T_BIAS] & M32
        if T_M0 <= idx < T_M0 + self.NC: return self.m0[idx - T_M0] & M32
        if T_SHIFT <= idx < T_SHIFT + self.NC: return self.shift[idx - T_SHIFT] & M32
        return 0


class Scenario:
    def __init__(self, N, rng):
        self.N, self.rng = N, rng
        self.m = AxilModel(N)
        self.lines = []
        self.nchecks = 0
        self.cov = dict(escalated_jobs=0, exit_jobs=0, w4_jobs=0, tile_skips=0, post_jobs=0)

    def emit(self, op, addr=0, data=0, mask=0, strb=0xF):
        self.lines.append('%01x%01x%06x%08x%08x' % (op, strb, addr & 0xFFFFFF, data & M32, mask & M32))

    def wr(self, idx, val):
        self.emit(0, 4 * idx, val)
        self.m.write(idx, val)

    def rd(self, idx, mask=M32):
        self.emit(1, 4 * idx, self.m.read(idx), mask)
        self.nchecks += 1

    def wmem(self, which, word, data_bytes):
        N = self.N
        base = self.m.memwin * (1 if which == 'w' else 2)
        for s in range(N // 4):
            v = sum((data_bytes[4 * s + b] & 0xFF) << (8 * b) for b in range(4))
            strb = 0xF
            if self.rng.random() < 0.05:
                strb = self.rng.randint(1, 15)
            self.emit(0, base + word * N + 4 * s, v, strb=strb)
            self.m.write_mem(which, word, s, v, strb)

    def rmem(self, which, word):
        N = self.N
        base = self.m.memwin * (1 if which == 'w' else 2)
        s = self.rng.randrange(N // 4)
        self.emit(1, base + word * N + 4 * s, self.m.read_mem(which, word, s), M32)
        self.nchecks += 1

    # one full random job
    def job(self, jn):
        rng, N, NC = self.rng, self.N, 2 * self.N
        m = self.m
        mode = rng.randint(0, 1)
        zs = rng.randint(0, 1)
        auto = int(rng.random() < 0.6)
        src = int(rng.random() < 0.3)
        post = int(rng.random() < 0.9)
        clear = int(rng.random() < 0.9)
        irqen = rng.randint(0, 1)
        KT = rng.randint(1, 6)
        sp = rng.choice([0.0, 0.3, 0.5, 0.8, 0.9])
        xzp = rng.choice([0, -128, rng.randint(-128, 127)])
        full = (1 << N) - 1
        rowen_a = rng.choice([full, full, (1 << (N // 2)) - 1, rng.randint(0, full)])
        rowen_b = rng.choice([full, full, rng.randint(1, full)])
        nout_a = rng.choice([NC if mode else N, rng.randint(1, NC), 0 if rng.random() < 0.05 else 1])
        nout_b = rng.choice([N, rng.randint(1, N)])
        wbase_a = rng.randrange(0, m.wdepth - KT * N + 1)
        wbase_b = rng.randrange(0, m.wdepth - KT * N + 1)
        xbase = rng.randrange(0, m.xdepth - KT + 1)
        # activations
        for kt in range(KT):
            xw = [(xzp if rng.random() < sp else rng.randint(-128, 127)) & 0xFF for _ in range(N)]
            if rng.random() < 0.1:
                xw = [xzp & 0xFF] * N                      # fully-zero chunk -> tile skip
            self.wmem('x', xbase + kt, xw)
        # weights pass A (mode-dependent format) and pass B (int8)
        for kt in range(KT):
            for r in range(N):
                if mode:
                    wa = [G.pack_w4(0 if rng.random() < sp else rng.randint(-8, 7),
                                    0 if rng.random() < sp else rng.randint(-8, 7)) for _ in range(N)]
                else:
                    wa = [0 if rng.random() < sp else rng.randint(-127, 127) & 0xFF for _ in range(N)]
                self.wmem('w', wbase_a + kt * N + r, wa)
        for kt in range(KT):
            for r in range(N):
                wb = [0 if rng.random() < sp else rng.randint(-127, 127) & 0xFF for _ in range(N)]
                self.wmem('w', wbase_b + kt * N + r, wb)
        if rng.random() < 0.5:
            self.rmem('w', wbase_a + rng.randrange(KT * N))
            self.rmem('x', xbase + rng.randrange(KT))
        # per-channel params
        for c in range(NC):
            if rng.random() < 0.5 or jn == 0:
                self.wr(T_BIAS + c, rng.randint(-5000, 5000))
                self.wr(T_M0 + c, rng.randint(1 << 30, (1 << 31) - 1))
                self.wr(T_SHIFT + c, rng.choice([rng.randint(-14, -4), rng.randint(-31, 2)]) & 0x3F)
        # config
        regs = [(R_ROWEN_A, rowen_a), (R_ROWEN_B, rowen_b), (R_KT, KT), (R_WBASE_A, wbase_a),
                (R_WBASE_B, wbase_b), (R_XBASE, xbase), (R_NOUT_A, nout_a), (R_NOUT_B, nout_b),
                (R_XZP, xzp & 0xFF), (R_YZP, rng.randint(-20, 20) & 0xFF),
                (R_POFF_A, 0 if rng.random() < 0.7 else rng.randrange(NC)),
                (R_POFF_B, N if rng.random() < 0.7 else rng.randrange(NC))]
        if rng.random() < 0.2:
            lo = rng.randint(-128, 0)
            regs += [(R_AMIN, lo & 0xFF), (R_AMAX, rng.randint(lo, 127) & 0xFF)]
        else:
            regs += [(R_AMIN, 0x80), (R_AMAX, 0x7F)]
        if rng.random() < 0.4 or jn == 0:
            regs += [(R_THR, rng.choice([0, 2, 5, 10, 30, 100, 1 << 20])),
                     (R_BUD, rng.choice([0, 5, 100, rng.randint(0, 50)])),
                     (R_MINL, rng.choice([0, 1, 10])), (R_COST, rng.choice([0, 1, 3, 10]))]
        rng.shuffle(regs)
        for idx, v in regs:
            self.wr(idx, v)
        if rng.random() < 0.3:
            for idx, _ in regs[:3]:
                self.rd(idx)
        if rng.random() < 0.2:
            self.wr(R_CTRL, 1 << 8)                       # clear counters
        tsk0 = m.k['tskip']
        ctrl = 1 | (clear << 1) | (mode << 2) | (zs << 3) | (auto << 4) | (src << 5) | (irqen << 6) | (post << 7)
        self.wr(R_CTRL, ctrl)
        self.emit(2, 4 * R_STATUS, 0x2, 0x3)              # poll: done=1, busy=0
        self.cov['escalated_jobs'] += m.st_esc
        self.cov['exit_jobs'] += int(post and nout_a > 0 and m.dec['exit'] == 1)
        self.cov['w4_jobs'] += mode
        self.cov['post_jobs'] += post
        self.cov['tile_skips'] += max(0, m.k['tskip'] - tsk0)
        # results
        self.rd(R_STATUS)
        for c in range(NC):
            self.rd(T_ACC + c)
        for c in range(NC):
            self.rd(T_OUT8 + c)
        for idx in (R_MARGIN, R_T1IDX, R_T1, R_T2, R_BUD, R_CCYC, R_MACS, R_GZ, R_GR, R_MS,
                    R_WRD, R_XRD, R_TSK, R_ESC, R_DEC, R_CTRL):
            self.rd(idx)
        self.wr(R_STATUS, 2)                              # W1C done
        self.rd(R_STATUS)
        # software-fed confidence path
        if rng.random() < 0.3:
            n = rng.randint(1, 10)
            for i in range(n):
                v = rng.choice([rng.randint(-200, 200), G.INT32_MIN, G.INT32_MAX]) & M32
                self.wr(R_PUSHL if i == n - 1 else R_PUSH, v)
            self.emit(4, 0, 2, 0)
            for idx in (R_MARGIN, R_T1IDX, R_T1, R_T2, R_BUD, R_DEC, R_STATUS):
                self.rd(idx)

    def build(self, jobs):
        self.rd(R_ID)
        self.rd(R_INFO)
        for j in range(jobs):
            self.job(j)
        self.emit(3)
        return self.lines


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('out')
    ap.add_argument('--n', type=int, default=4)
    ap.add_argument('--seed', type=int, default=1)
    ap.add_argument('--jobs', type=int, default=100)
    a = ap.parse_args()
    sc = Scenario(a.n, random.Random(a.seed))
    lines = sc.build(a.jobs)
    os.makedirs(a.out, exist_ok=True)
    with open(os.path.join(a.out, 'axil_vec.hex'), 'w') as f:
        f.write('\n'.join(lines) + '\n')
    print('axil jobs:', a.jobs, 'read-checks:', sc.nchecks, 'transactions:', len(lines), 'coverage:', sc.cov)


if __name__ == '__main__':
    main()
