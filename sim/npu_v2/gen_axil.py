#!/usr/bin/env python3
"""
Scenario generator + functional golden model for nrv_vmm_axil.

Produces axil_vec.hex: one AXI-Lite transaction per line
   op(4) | strb(4) | addr(24) | data(32) | mask(32)
   op 0 = write, 1 = read & compare under mask, 2 = poll until (rd & mask) == data,
   op 3 = end, 4 = idle `data` cycles, 5 = drive energy_level_in = data[15:0]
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
R_ELVL, R_SKIPL, R_DECISION, R_FEAT = 0x1C, 0x1D, 0x1E, 0x1F
R_KCYC, R_CCYC, R_MACS, R_GZ, R_GR, R_MS, R_WRD, R_XRD, R_TSK, R_ESC, R_DEC = range(0x20, 0x2B)
R_MHI, R_MLO, R_BESC, R_BEXIT, R_BACC, R_BSKIP = range(0x2B, 0x31)
CTRL_BP, CTRL_BPFULL, CTRL_SKIPEN, CTRL_LVLSRC, CTRL_CNTOFF = 1 << 9, 1 << 10, 1 << 11, 1 << 12, 1 << 13
CTRL_RMASK = 0x3EFE
T_ACC, T_OUT8, T_BIAS, T_M0, T_SHIFT = 0x40, 0x60, 0x80, 0xA0, 0xC0


class AxilModel:
    def __init__(self, N, wbytes=1024, xbytes=1024, maxout=16, pipe=1, counters=1, dp_reset=0):
        self.N, self.NC = N, 2 * N
        self.PD = max(2 * N, maxout)
        self.pipe, self.counters, self.dp_reset = pipe, counters, dp_reset
        self.wdepth, self.xdepth = wbytes // N, xbytes // N
        self.memwin = max(1024, wbytes, xbytes)
        self.wmem = [[0] * N for _ in range(self.wdepth)]
        self.xmem = [[0] * N for _ in range(self.xdepth)]
        self.core = G.CoreModel(N, pipe=pipe)
        self.conf = G.Confidence()
        self.r = dict(rowen_a=(1 << N) - 1, rowen_b=(1 << N) - 1, kt=0, wbase_a=0, wbase_b=0,
                      xbase=0, nout_a=N, nout_b=N, poff_a=0, poff_b=0, xzp=0, yzp=0,
                      amin=-128, amax=127, energy=0, skiplvl=0)
        self.ctrl = 0
        PD = self.PD
        self.bias = [0] * PD
        self.m0 = [0x40000000] * PD
        self.shift = [0] * PD
        self.out8 = [0] * PD
        self.accram = [0] * PD
        self.k = dict(wreads=0, xreads=0, tskip=0, escal=0, dec=0, mhi=0, mlo=0,
                      besc=0, bexit=0, bacc=0, bskip=0)
        self.dec = dict(margin=0, idx=0, top1=0, top2=0, exit=0, escalate=0)
        self.st_done = self.st_esc = self.pass_b = 0
        self.last_bp = self.bp_lo = 0
        self.dec_code, self.dec_valid = 0, 0
        self.cur_mode = 0
        self.push_buf = []
        self.port = 0

    def cnt_on(self):
        return not (self.ctrl & CTRL_CNTOFF)

    def kinc(self, name, v=1):
        if self.cnt_on():
            self.k[name] = (self.k[name] + v) & M32

    def lvl(self):
        return self.port & 0xFFFF if self.ctrl & CTRL_LVLSRC else self.r['energy']

    # ---------------------------------------------------------------- writes
    def write(self, idx, val):
        val &= M32
        r = self.r
        sx8 = lambda v: G.s8(v)
        if idx == R_CTRL:
            if val & (1 << 8):
                for k in self.k: self.k[k] = 0
                self.core.cycle(cnt_clear=1)
            self.ctrl = val & CTRL_RMASK
            self.core.cnt_en = int(self.cnt_on())
            if val & 1:
                self.run()
            else:
                self.core.cycle()                  # idle cycle (mode-switch sampling)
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
        elif idx == R_POFF_A: r['poff_a'] = val & (self.PD - 1)
        elif idx == R_POFF_B: r['poff_b'] = val & (self.PD - 1)
        elif idx == R_ELVL: r['energy'] = val & 0xFFFF
        elif idx == R_SKIPL: r['skiplvl'] = val & 0xFFFF
        elif R_THR <= idx <= R_COST: self.conf.cfg(idx - R_THR, val)
        elif idx in (R_PUSH, R_PUSHL):
            self.push_buf.append(G.wrap32(val))
            if idx == R_PUSHL:
                self.decide(self.push_buf, True)
                self.push_buf = []
        elif T_BIAS <= idx < T_BIAS + self.PD: self.bias[idx - T_BIAS] = G.wrap32(val)
        elif T_M0 <= idx < T_M0 + self.PD: self.m0[idx - T_M0] = G.wrap32(val)
        elif T_SHIFT <= idx < T_SHIFT + self.PD:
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
        self.kinc('dec')
        if d['escalate']: self.kinc('escal')
        return d

    def set_mode(self, m):
        self.cur_mode = m
        self.core.mode = m
        self.core.cycle()                    # mode-switch counter samples here

    def mac_pass(self, wbase, rowen, plane=None):
        """KT chunks through the core (no post-processing). plane: 'hi'/'lo' for BP counters."""
        N, c, r = self.N, self.core, self.r
        c.zs = (self.ctrl >> 3) & 1
        c.row_en = rowen
        c.xzp = r['xzp'] & 0xFF
        for kt in range(r['kt']):
            xw = self.xmem[(r['xbase'] + kt) % self.xdepth]
            self.kinc('xreads')
            allz = all(b == (r['xzp'] & 0xFF) for b in xw)
            if (c.zs and allz) or rowen == 0:
                self.kinc('tskip')
                continue
            be = sum(1 << j for j in range(N) if not (c.zs and xw[j] == (r['xzp'] & 0xFF)))
            for row in range(N):
                if (rowen >> row) & 1:
                    self.kinc('wreads')
                    c.cycle(w_we=1, w_row=row, w_be=be,
                            w_data=self.wmem[((wbase + (kt << (N.bit_length() - 1)) + row) & 0xFFFF) % self.wdepth])
            c.cycle(x_valid=1, x_data=xw)
            if plane == 'hi': self.kinc('mhi', 2 * c.last_lane_ops)
            if plane == 'lo': self.kinc('mlo', 2 * c.last_lane_ops)
            for _ in range(2 + self.pipe):
                c.cycle()

    def one_pass(self, wbase, rowen, nout, poff):
        r = self.r
        self.mac_pass(wbase, rowen)
        if not (self.ctrl >> 7) & 1 or nout == 0:
            return None
        y = self.core.y()
        vals = []
        for ch in range(nout):
            p = (ch + poff) % self.NC
            q = G.requant(y[ch], self.bias[p], self.m0[p], self.shift[p], r['yzp'], r['amin'], r['amax'])
            self.out8[ch] = q
            vals.append(y[ch] if (self.ctrl >> 5) & 1 else q)
        return self.decide(vals, not self.pass_b)

    def run(self):
        if self.ctrl & CTRL_BP:
            return self.run_bp()
        r, NC = self.r, self.NC
        self.last_bp = 0
        self.bp_lo = 0
        self.core.bp_hi = 0
        self.pass_b = 0
        self.st_esc = 0
        self.set_mode((self.ctrl >> 2) & 1)
        if (self.ctrl >> 1) & 1:
            self.core.cycle(acc_clear=1)
        d = self.one_pass(r['wbase_a'], r['rowen_a'], min(r['nout_a'], NC), r['poff_a'] % NC)
        if d is not None and d['escalate'] and (self.ctrl >> 4) & 1:
            self.pass_b = 1
            self.st_esc = 1
            self.set_mode(0)
            self.core.cycle(acc_clear=1)
            self.one_pass(r['wbase_b'], r['rowen_b'], min(r['nout_b'], NC), r['poff_b'] % NC)
        self.st_done = 1

    # ---------------------------------------------------------------- bit-plane job
    def tiles(self, C):
        NC = self.NC
        out = []
        t = 0
        while t * NC < C:
            nt = min(NC, C - t * NC)
            out.append((t, nt, (1 << ((nt + 1) // 2)) - 1))
            t += 1
        return out

    def bp_post(self, t, nt, add_ram, vals):
        r, NC = self.r, self.NC
        y = self.core.y()
        for p in range(nt):
            g = t * NC + p
            acc = G.wrap32(y[p] + (self.accram[g] if add_ram else 0))
            self.accram[g] = acc
            pi = (g + r['poff_a']) % self.PD
            q = G.requant(acc, self.bias[pi], self.m0[pi], self.shift[pi], r['yzp'], r['amin'], r['amax'])
            self.out8[g] = q
            vals.append(acc if (self.ctrl >> 5) & 1 else q)

    def run_bp(self):
        r, N, NC = self.r, self.N, self.NC
        C = min(r['nout_a'], self.PD)
        self.last_bp, self.bp_lo, self.pass_b, self.st_esc = 1, 0, 0, 0
        self.set_mode(1)
        self.core.bp_hi = 1
        self.dec_valid = 0
        if C == 0:
            self.st_done = 1
            return
        if (self.ctrl & CTRL_SKIPEN) and self.lvl() < r['skiplvl']:
            self.dec_code, self.dec_valid = G.DEC_SKIP, 1
            self.kinc('bskip')
            self.st_done = 1
            return
        multi = C > NC
        tstride = (r['kt'] << (N.bit_length() - 1))
        vals = []
        for (t, nt, rm) in self.tiles(C):
            self.core.cycle(acc_clear=1)
            self.mac_pass((r['wbase_a'] + t * tstride) & 0xFFFF, rm, 'hi')
            self.bp_post(t, nt, False, vals)
        d = self.decide(vals, False)
        code = G.bp_policy(d['exit'], self.lvl(), self.conf.min_level,
                           auto_esc=bool((self.ctrl >> 4) & 1), force=bool(self.ctrl & CTRL_BPFULL))
        self.dec_code, self.dec_valid = code, 1
        self.kinc({G.DEC_EXIT: 'bexit', G.DEC_ESCALATE: 'besc', G.DEC_ACCEPT: 'bacc'}[code])
        if code == G.DEC_ESCALATE:
            self.bp_lo = 1
            self.st_esc = 1
            self.core.bp_hi = 0
            vals = []
            for (t, nt, rm) in self.tiles(C):
                if multi:
                    self.core.cycle(acc_clear=1)
                self.mac_pass((r['wbase_b'] + t * tstride) & 0xFFFF, rm, 'lo')
                self.bp_post(t, nt, multi, vals)
            self.decide(vals, False)
        self.st_done = 1

    # ---------------------------------------------------------------- reads
    def read(self, idx):
        r, c, k, d = self.r, self.core, self.k, self.dec
        if idx == R_ID: return 0x4E525632
        if idx == R_INFO: return (self.N << 24) | ((self.wdepth & 0xFFF) << 12) | (self.xdepth & 0xFFF)
        if idx == R_CTRL: return self.ctrl & CTRL_RMASK
        if idx == R_STATUS:
            return (self.st_done << 1) | (d['exit'] << 2) | (d['escalate'] << 3) | (self.st_esc << 4) | \
                   (self.cur_mode << 5) | (self.pass_b << 6) | (self.last_bp << 7) | \
                   ((self.last_bp & self.bp_lo) << 8)
        if idx == R_DECISION: return (self.lvl() << 16) | (self.dec_valid << 8) | self.dec_code
        if idx == R_FEAT:
            return (0x21 << 24) | (self.PD << 16) | (self.dp_reset << 3) | (self.counters << 2) | \
                   (self.pipe << 1) | 1
        cnt = lambda v: v if self.counters else 0
        simple = {R_ROWEN_A: r['rowen_a'], R_KT: r['kt'], R_WBASE_A: r['wbase_a'], R_WBASE_B: r['wbase_b'],
                  R_XBASE: r['xbase'], R_NOUT_A: r['nout_a'], R_NOUT_B: r['nout_b'], R_ROWEN_B: r['rowen_b'],
                  R_XZP: r['xzp'], R_YZP: r['yzp'], R_AMIN: r['amin'], R_AMAX: r['amax'],
                  R_POFF_A: r['poff_a'], R_POFF_B: r['poff_b'], R_ELVL: r['energy'], R_SKIPL: r['skiplvl'],
                  R_THR: self.conf.threshold, R_BUD: self.conf.budget, R_MINL: self.conf.min_level,
                  R_COST: self.conf.esc_cost, R_MARGIN: d['margin'], R_T1IDX: d['idx'],
                  R_T1: d.get('top1', 0), R_T2: d.get('top2', 0),
                  R_CCYC: cnt(c.cnt['cycles']), R_MACS: cnt(c.cnt['macs']), R_GZ: cnt(c.cnt['gzero']),
                  R_GR: cnt(c.cnt['grow']), R_MS: cnt(c.cnt['modesw']), R_WRD: cnt(k['wreads']),
                  R_XRD: cnt(k['xreads']), R_TSK: cnt(k['tskip']), R_ESC: cnt(k['escal']), R_DEC: cnt(k['dec']),
                  R_MHI: cnt(k['mhi']), R_MLO: cnt(k['mlo']), R_BESC: cnt(k['besc']), R_BEXIT: cnt(k['bexit']),
                  R_BACC: cnt(k['bacc']), R_BSKIP: cnt(k['bskip'])}
        if idx in simple: return simple[idx] & M32
        if T_ACC <= idx < T_ACC + 32:
            ch = idx - T_ACC
            if self.last_bp:
                return self.accram[ch] & M32 if ch < self.PD else 0
            return c.y()[ch] & M32 if ch < self.NC else 0
        if T_OUT8 <= idx < T_OUT8 + self.PD: return self.out8[idx - T_OUT8] & M32
        if T_BIAS <= idx < T_BIAS + self.PD: return self.bias[idx - T_BIAS] & M32
        if T_M0 <= idx < T_M0 + self.PD: return self.m0[idx - T_M0] & M32
        if T_SHIFT <= idx < T_SHIFT + self.PD: return self.shift[idx - T_SHIFT] & M32
        return 0


class Scenario:
    def __init__(self, N, rng, maxout=16, pipe=1, counters=1, port=True, bp_frac=0.0, dp_reset=0, wbytes=1024):
        self.N, self.rng = N, rng
        self.m = AxilModel(N, wbytes=wbytes, maxout=maxout, pipe=pipe, counters=counters, dp_reset=dp_reset)
        self.port, self.bp_frac = port, bp_frac
        self.lines = []
        self.nchecks = 0
        self.cov = dict(escalated_jobs=0, exit_jobs=0, w4_jobs=0, tile_skips=0, post_jobs=0,
                        bp_jobs=0, bp_multi_tile=0, bp_exit=0, bp_escalate=0, bp_accept=0, bp_skip=0,
                        bp_esc_multi=0, bp_eq_outputs=0, bp_vs_w8a8_jobs=0)

    def emit(self, op, addr=0, data=0, mask=0, strb=0xF):
        self.lines.append('%01x%01x%06x%08x%08x' % (op, strb, addr & 0xFFFFFF, data & M32, mask & M32))

    def wr(self, idx, val):
        self.emit(0, 4 * idx, val)
        self.m.write(idx, val)

    def rd(self, idx, mask=M32):
        self.emit(1, 4 * idx, self.m.read(idx), mask)
        self.nchecks += 1

    def wmem(self, which, word, data_bytes, full=False):
        N = self.N
        base = self.m.memwin * (1 if which == 'w' else 2)
        for s in range(N // 4):
            v = sum((data_bytes[4 * s + b] & 0xFF) << (8 * b) for b in range(4))
            strb = 0xF
            if not full and self.rng.random() < 0.05:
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
        if rng.random() < 0.1:
            ctrl |= CTRL_CNTOFF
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
                    R_WRD, R_XRD, R_TSK, R_ESC, R_DEC, R_CTRL, R_MHI, R_MLO, R_DECISION, R_FEAT):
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


    # ------------------------------------------------------------ bit-plane job
    def rand_bpw(self, sp):
        rng = self.rng
        r = rng.random()
        if r < sp:
            return 0
        if r < sp + 0.15:
            return rng.choice([-119, 119, -8, 7, 8, -9, 23, -24, 104, -104])
        return rng.randint(-119, 119)

    def bp_job(self, jn):
        rng, N, NC, m = self.rng, self.N, 2 * self.N, self.m
        PD = m.PD
        r = rng.random()
        if r < 0.15:
            C = rng.randint(1, N)
        elif r < 0.3:
            C = rng.randint(1, NC)
        elif r < 0.7 and PD > NC:
            C = rng.randint(NC + 1, PD)
        elif r < 0.85:
            C = PD
        else:
            C = rng.randint(1, PD)
        T = (C + NC - 1) // NC
        ktmax = max(1, min(5, m.wdepth // (2 * T * N)))
        KT = rng.randint(1, ktmax)
        K = KT * N
        zs = rng.randint(0, 1)
        src = int(rng.random() < 0.3)
        sp = rng.choice([0.0, 0.0, 0.3, 0.6])
        xzp = rng.choice([0, -128, rng.randint(-128, 127)])
        # layer (padded to T*2N channels; padding channels are random garbage)
        W = [[self.rand_bpw(sp) for _ in range(K)] for _ in range(T * NC)]
        X = []
        for kt in range(KT):
            xw = [(xzp if rng.random() < sp else rng.randint(-128, 127)) & 0xFF for _ in range(N)]
            if rng.random() < 0.08:
                xw = [xzp & 0xFF] * N
            X.append(xw)
        Hp, Lp = G.bp_planes(W)
        planes = T * KT * N
        wbase_a = rng.randrange(0, m.wdepth - 2 * planes + 1)
        wbase_b = wbase_a + planes + rng.randrange(0, m.wdepth - wbase_a - 2 * planes + 1)
        xbase = rng.randrange(0, m.xdepth - KT + 1)
        for kt in range(KT):
            self.wmem('x', xbase + kt, X[kt], True)
        for t in range(T):
            for kt in range(KT):
                for row in range(N):
                    pr = t * N + row
                    self.wmem('w', wbase_a + (t * KT + kt) * N + row, [Hp[pr][kt * N + j] for j in range(N)], True)
                    self.wmem('w', wbase_b + (t * KT + kt) * N + row, [Lp[pr][kt * N + j] for j in range(N)], True)
        poff = 0 if rng.random() < 0.7 else rng.randrange(PD)
        for c in range(PD):
            if rng.random() < 0.4 or jn < 2:
                self.wr(T_BIAS + c, rng.randint(-5000, 5000))
                self.wr(T_M0 + c, rng.randint(1 << 30, (1 << 31) - 1))
                self.wr(T_SHIFT + c, rng.choice([rng.randint(-14, -4), rng.randint(-20, 0)]) & 0x3F)
        # policy setup: mix of exits / escalations / accepts / skips
        thr = rng.choice([0, 1, 3, 10, 40, 200, 1 << 20, 1 << 30])
        minl = rng.choice([0, 100, 500, 1000])
        lvl = rng.choice([0, 50, 300, 800, 2000, 0xFFFF])
        skipl = rng.choice([0, 0, 60, 400])
        lvlsrc = int(self.port and rng.random() < 0.4)
        regs = [(R_KT, KT), (R_WBASE_A, wbase_a), (R_WBASE_B, wbase_b), (R_XBASE, xbase), (R_NOUT_A, C),
                (R_XZP, xzp & 0xFF), (R_YZP, rng.randint(-20, 20) & 0xFF), (R_POFF_A, poff),
                (R_AMIN, 0x80), (R_AMAX, 0x7F), (R_THR, thr), (R_MINL, minl),
                (R_ELVL, lvl if not lvlsrc else rng.randint(0, 0xFFFF)), (R_SKIPL, skipl)]
        rng.shuffle(regs)
        for idx, v in regs:
            self.wr(idx, v)
        if lvlsrc:
            self.emit(5, 0, lvl, 0)
            m.port = lvl
        auto = int(rng.random() < 0.8)
        full = int(rng.random() < (0.6 if C <= N else 0.15))
        skipen = int(rng.random() < 0.4)
        ctrl = 1 | CTRL_BP | (zs << 3) | (auto << 4) | (src << 5) | (rng.randint(0, 1) << 6) | \
            (full and CTRL_BPFULL) | (skipen and CTRL_SKIPEN) | (lvlsrc and CTRL_LVLSRC) | \
            (CTRL_CNTOFF if rng.random() < 0.08 else 0) | (rng.randint(0, 1) << 1) | (rng.randint(0, 1) << 2)
        if rng.random() < 0.2:
            self.wr(R_CTRL, 1 << 8)
        self.wr(R_CTRL, ctrl)
        self.emit(2, 4 * R_STATUS, 0x2, 0x3)
        # independent reference: escalated BP results must be the exact INT8 layer
        xflat = [G.s8(b) for ch in X for b in ch]
        ref = G.ref_vmm([W[c] for c in range(C)], xflat, G.s8(xzp & 0xFF))
        ah, _, _ = G.ref_bp_layer([W[c] for c in range(C)], xflat, G.s8(xzp & 0xFF))
        code = m.dec_code if m.dec_valid else None
        if code == G.DEC_ESCALATE:
            assert m.accram[:C] == ref, 'model != independent INT8 reference'
            self.cov['bp_eq_outputs'] += C
            self.cov['bp_escalate'] += 1
            self.cov['bp_esc_multi'] += int(T > 1)
        elif code in (G.DEC_EXIT, G.DEC_ACCEPT):
            assert m.accram[:C] == [G.wrap32(16 * a) for a in ah], 'cheap pass != 16*acc_hi'
            self.cov['bp_exit' if code == G.DEC_EXIT else 'bp_accept'] += 1
        elif code == G.DEC_SKIP:
            self.cov['bp_skip'] += 1
        self.cov['bp_jobs'] += 1
        self.cov['bp_multi_tile'] += int(T > 1)
        self.rd(R_STATUS)
        self.rd(R_DECISION)
        for c in range(PD):
            self.rd(T_ACC + c)
        for c in range(PD):
            self.rd(T_OUT8 + c)
        for idx in (R_MARGIN, R_T1IDX, R_T1, R_T2, R_CCYC, R_MACS, R_GZ, R_GR, R_MS, R_WRD, R_XRD, R_TSK,
                    R_ESC, R_DEC, R_MHI, R_MLO, R_BESC, R_BEXIT, R_BACC, R_BSKIP, R_CTRL, R_BUD):
            self.rd(idx)
        self.wr(R_STATUS, 2)
        # same layer through the legacy W8A8 datapath (C <= N): must give the same ACC/OUT8
        if code == G.DEC_ESCALATE and C <= N and rng.random() < 0.6 and \
                wbase_b + planes + KT * N <= m.wdepth:
            w8base = wbase_b + planes
            for kt in range(KT):
                for row in range(N):
                    self.wmem('w', w8base + kt * N + row,
                              [(W[row][kt * N + j] if row < C else 0) & 0xFF for j in range(N)], True)
            bp_acc, bp_out = m.accram[:C], m.out8[:C]
            self.wr(R_WBASE_A, w8base)
            self.wr(R_ROWEN_A, (1 << N) - 1)
            self.wr(R_NOUT_A, C)
            self.wr(R_POFF_A, poff % NC)
            self.wr(R_CTRL, 1 | 2 | (zs << 3) | (1 << 7) | (src << 5))
            self.emit(2, 4 * R_STATUS, 0x2, 0x3)
            y = m.core.y()
            if C + poff <= NC:                # same parameter rows -> same OUT8
                assert m.out8[:C] == bp_out
            assert [y[c] for c in range(C)] == bp_acc, 'W8A8 legacy != BP escalated'
            for c in range(C):
                self.rd(T_ACC + c)
                self.rd(T_OUT8 + c)
            self.wr(R_STATUS, 2)
            self.cov['bp_vs_w8a8_jobs'] += 1

    def build(self, jobs):
        self.rd(R_ID)
        self.rd(R_INFO)
        self.rd(R_FEAT)
        for j in range(jobs):
            if self.bp_frac and self.rng.random() < self.bp_frac:
                self.bp_job(j)
            else:
                self.job(j)
        self.emit(3)
        return self.lines


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('out')
    ap.add_argument('--n', type=int, default=4)
    ap.add_argument('--seed', type=int, default=1)
    ap.add_argument('--jobs', type=int, default=100)
    ap.add_argument('--maxout', type=int, default=16)
    ap.add_argument('--pipe', type=int, default=1)
    ap.add_argument('--counters', type=int, default=1)
    ap.add_argument('--dp-reset', type=int, default=0)
    ap.add_argument('--bp', type=float, default=0.0, help='fraction of bit-plane jobs')
    ap.add_argument('--no-port', action='store_true', help='never use energy_level_in (AXI4 drop-in)')
    a = ap.parse_args()
    sc = Scenario(a.n, random.Random(a.seed), maxout=a.maxout, pipe=a.pipe, counters=a.counters,
                  port=not a.no_port, bp_frac=a.bp, dp_reset=a.dp_reset)
    lines = sc.build(a.jobs)
    os.makedirs(a.out, exist_ok=True)
    with open(os.path.join(a.out, 'axil_vec.hex'), 'w') as f:
        f.write('\n'.join(lines) + '\n')
    print('axil jobs:', a.jobs, 'read-checks:', sc.nchecks, 'transactions:', len(lines), 'coverage:', sc.cov)


if __name__ == '__main__':
    main()
