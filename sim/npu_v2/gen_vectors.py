#!/usr/bin/env python3
"""
Random + edge-case vector generator for the NPU v2 testbenches.

usage: gen_vectors.py <kind> <outdir> [--n N] [--seed S] [--count C] [--baseline]
kinds: requant | conf | core
All files are $readmemh-compatible (one hex word per line). The expected
results come from golden.py (exact integer math).
"""
import argparse
import os
import random

import golden as G

M32 = 0xFFFFFFFF


def h(v, bits):
    return format(v & ((1 << bits) - 1), '0%dx' % ((bits + 3) // 4))


# ---------------------------------------------------------------- requant
def gen_requant(out, count, rng):
    edge_acc = [G.INT32_MIN, G.INT32_MAX, 0, -1, 1, 1 << 30, -(1 << 30), 12345, -12345]
    lines = []
    for i in range(count):
        kind = rng.random()
        if kind < 0.25:
            acc = rng.choice(edge_acc)
            bias = rng.choice([0, 0, G.INT32_MIN, G.INT32_MAX, rng.randint(-1000, 1000)])
        elif kind < 0.6:
            acc = rng.randint(-(1 << 20), 1 << 20)
            bias = rng.randint(-(1 << 16), 1 << 16)
        else:
            acc = rng.randint(G.INT32_MIN, G.INT32_MAX)
            bias = rng.randint(G.INT32_MIN, G.INT32_MAX)
        r = rng.random()
        if r < 0.1:
            m0 = rng.choice([1 << 30, (1 << 31) - 1, G.INT32_MIN & M32])  # incl. out-of-contract INT32_MIN
        elif r < 0.15:
            m0 = rng.randint(0, M32)                                       # any int32 (robustness)
        else:
            m0 = rng.randint(1 << 30, (1 << 31) - 1)
        m0s = G.wrap32(m0)
        r = rng.random()
        if r < 0.15:
            shift = rng.choice([-31, -32, 30, 31, 0, -1, 1])
        elif r < 0.75:
            shift = rng.randint(-15, 0)
        else:
            shift = rng.randint(-31, 30)
        yzp = rng.randint(-128, 127)
        if rng.random() < 0.8:
            amin, amax = -128, 127
        else:
            amin = rng.randint(-128, 127)
            amax = rng.randint(amin, 127)
            if rng.random() < 0.1:
                amin, amax = amax, amin                       # degenerate (min > max)
        # bias add / shift special case: force INT32_MIN*INT32_MIN path
        if i % 97 == 0:
            acc, bias, m0s, shift = G.INT32_MIN, 0, G.INT32_MIN, 0
        exp = G.requant(acc, bias, m0s, shift, yzp, amin, amax)
        lines.append(h(acc, 32) + h(bias, 32) + h(m0s, 32) + h(shift, 8) + h(yzp, 8) +
                     h(amin, 8) + h(amax, 8) + h(exp, 8))
    lines.append('f' * 34)                                    # end sentinel
    with open(os.path.join(out, 'requant_vec.hex'), 'w') as f:
        f.write('\n'.join(lines) + '\n')
    return count


# ---------------------------------------------------------------- confidence
def gen_conf(out, count, rng):
    """line = op(4) | cfg_addr(4) | flags(8: last,esc_en) | data(32) |
              exp_margin(32) exp_idx(16) exp_t1(32) exp_t2(32) exp_flags(8: exit,esc) exp_budget(32)"""
    C = G.Confidence()
    lines = []
    ndec = 0

    def line(op, a, flags, data, em=0, ei=0, e1=0, e2=0, ef=0, eb=0):
        lines.append(h(op, 4) + h(a, 4) + h(flags, 8) + h(data, 32) + h(em, 32) + h(ei, 16) +
                     h(e1, 32) + h(e2, 32) + h(ef, 8) + h(eb, 32))

    for t in range(count):
        if rng.random() < 0.3 or t == 0:
            for a in range(4):
                if t == 0 or rng.random() < 0.5:
                    if a == 0:
                        v = rng.choice([0, 1, 5, 20, 100, 1000, rng.randint(0, 1 << 20), M32])
                    elif a == 1:
                        v = rng.choice([0, 3, 10, 100, rng.randint(0, 1000), M32])
                    elif a == 2:
                        v = rng.choice([0, 1, 5, rng.randint(0, 50)])
                    else:
                        v = rng.choice([0, 1, 2, 7, rng.randint(0, 20)])
                    C.cfg(a, v)
                    line(1, a, 0, v)
        n = rng.choice([1, 2, 2, 3, 4, 8, 10, 16, rng.randint(1, 40)])
        r = rng.random()
        if r < 0.2:
            vals = [rng.choice([G.INT32_MIN, G.INT32_MAX, 0, -1, 1]) for _ in range(n)]
        elif r < 0.4:
            vals = [rng.randint(-128, 127) for _ in range(n)]
        elif r < 0.6:
            base = rng.randint(-50, 50)
            vals = [base + rng.randint(-2, 2) for _ in range(n)]    # many ties
        else:
            vals = [rng.randint(G.INT32_MIN, G.INT32_MAX) for _ in range(n)]
        esc_en = int(rng.random() < 0.8)
        d = C.decide(vals, bool(esc_en))
        for i, v in enumerate(vals):
            last = int(i == n - 1)
            flags = (last << 0) | (esc_en << 1)
            if last:
                line(0, 0, flags, v, d['margin'], d['idx'], d['top1'], d['top2'],
                     d['exit'] | (d['escalate'] << 1), d['budget'])
            else:
                line(0, 0, flags, v)
        ndec += 1
    lines.append('f' * 50)                                    # end sentinel (op = F)
    with open(os.path.join(out, 'conf_vec.hex'), 'w') as f:
        f.write('\n'.join(lines) + '\n')
    return ndec


# ---------------------------------------------------------------- core
OP_NOP, OP_CFG, OP_W, OP_X, OP_CLR, OP_CCLR, OP_CHKY, OP_CHKC, OP_END = range(9)
PAYW = 512   # supports N <= 8


def gen_core(out, count, rng, N, baseline=False, wrap_test=True):
    M = G.CoreModel(N, adaptive=not baseline)
    lines = []
    nchk = [0]

    def emit(op, row=0, mode=0, zs=0, xzp=0, payload=0, be=0xFF):
        hdr = (op & 0xF) | ((row & 0xF) << 4) | ((mode & 1) << 8) | ((zs & 1) << 9) | ((xzp & 0xFF) << 10) | \
              ((be & 0xFF) << 18)
        lines.append(h(hdr, 32) + h(payload, PAYW))

    def pack_bytes(bs):
        v = 0
        for j, b in enumerate(bs):
            v |= (b & 0xFF) << (8 * j)
        return v

    def do_cfg(mode, zs, ren, xzp):
        M.mode, M.zs, M.row_en, M.xzp = mode, zs, ren, xzp & 0xFF
        emit(OP_CFG, 0, mode, zs, xzp, ren)
        M.cycle()

    def do_w(r, bs):
        be = (1 << N) - 1 if rng.random() < 0.8 else rng.randint(0, (1 << N) - 1)
        emit(OP_W, r, M.mode, M.zs, M.xzp, pack_bytes(bs), be)
        M.cycle(w_we=1, w_row=r, w_data=bs, w_be=be)

    def do_x(bs):
        emit(OP_X, 0, M.mode, M.zs, M.xzp, pack_bytes(bs))
        M.cycle(x_valid=1, x_data=bs)

    def do_nop():
        emit(OP_NOP, 0, M.mode, M.zs, M.xzp, 0)
        M.cycle()

    def do_clr():
        emit(OP_CLR, 0, M.mode, M.zs, M.xzp, 0)
        M.cycle(acc_clear=1)

    def do_cclr():
        emit(OP_CCLR, 0, M.mode, M.zs, M.xzp, 0)
        M.cycle(cnt_clear=1)

    def do_chky():
        y = M.y()
        v = 0
        for c, val in enumerate(y):
            v |= (val & M32) << (32 * c)
        emit(OP_CHKY, 0, M.mode, M.zs, M.xzp, v)
        M.cycle()
        nchk[0] += 1

    def do_chkc():
        c = M.cnt
        v = c['cycles'] | (c['macs'] << 32) | (c['gzero'] << 64) | (c['grow'] << 96) | (c['modesw'] << 128)
        emit(OP_CHKC, 0, M.mode, M.zs, M.xzp, v)
        M.cycle()
        nchk[0] += 1

    def rand_w(sp, mode):
        if mode:
            bs = []
            for _ in range(N):
                lo = 0 if rng.random() < sp else rng.randint(-8, 7)
                hi = 0 if rng.random() < sp else rng.randint(-8, 7)
                bs.append(G.pack_w4(lo, hi))
            return bs
        return [0 if rng.random() < sp else rng.choice([rng.randint(-127, 127), -128, 127, -127])
                for _ in range(N)]

    def rand_x(sp, xzp):
        return [(xzp if rng.random() < sp else rng.choice([rng.randint(-128, 127), -128, 127])) & 0xFF
                for _ in range(N)]

    do_cclr()
    for ep in range(count):
        mode = rng.randint(0, 1)
        zs = rng.randint(0, 1)
        r = rng.random()
        if r < 0.5:
            ren = (1 << N) - 1
        elif r < 0.7:
            ren = (1 << (N // 2)) - 1
        else:
            ren = rng.randint(0, (1 << N) - 1)
        xzp = rng.choice([0, -128, 127, rng.randint(-128, 127)])
        sp = rng.choice([0.0, 0.25, 0.5, 0.8, 0.9])
        do_cfg(mode, zs, ren, xzp)
        do_clr()
        KT = rng.randint(1, 8)
        for kt in range(KT):
            rows = list(range(N))
            if rng.random() < 0.3:
                rng.shuffle(rows)
            for rr in rows:
                if rng.random() < 0.85 or ep == 0:
                    do_w(rr, rand_w(sp, mode))
            if rng.random() < 0.2:
                do_nop()
            do_x(rand_x(sp, xzp))
            # occasionally reuse stationary weights for a 2nd activation chunk
            if rng.random() < 0.3:
                do_x(rand_x(sp, xzp))
            if rng.random() < 0.05:
                do_clr()       # clear while in flight (clear wins)
            if rng.random() < 0.05:
                do_chky()      # check mid-flight
        do_nop()
        do_chky()
        if rng.random() < 0.3:
            do_chkc()
        if rng.random() < 0.05:
            do_cclr()
    do_chkc()
    if wrap_test:
        # accumulator wrap-around: max-magnitude products for ~17k cycles
        do_cfg(0, 0, (1 << N) - 1, -128)
        do_clr()
        for rr in range(N):
            do_w(rr, [0x80 if (rr % 2) else 0x7F] * N)
        for _ in range(17000 * 4 // N + 1):
            do_x([0x7F] * N)
        do_nop()
        do_chky()
        do_chkc()
    emit(OP_END)
    with open(os.path.join(out, 'core_vec.hex'), 'w') as f:
        f.write('\n'.join(lines) + '\n')
    return nchk[0], len(lines)


def gen_core_workload(out, N, rng, mode=0, zs=0, ren=None, sp_x=0.0, sp_w=0.0, tiles=256,
                      baseline=False, xzp=-128, chk_cnt=True):
    """Sequencer-like stream (load enabled rows, push x, repeat) for the
    switching-activity (VCD) study. Same command format as gen_core."""
    M = G.CoreModel(N, adaptive=not baseline)
    ren = (1 << N) - 1 if ren is None else ren
    lines = []

    def emit(op, row=0, payload=0, be=0xFF):
        hdr = (op & 0xF) | ((row & 0xF) << 4) | ((mode & 1) << 8) | ((zs & 1) << 9) | ((xzp & 0xFF) << 10) | \
              ((be & 0xFF) << 18)
        lines.append(h(hdr, 32) + h(payload, PAYW))

    M.mode, M.zs, M.row_en, M.xzp = mode, zs, ren, xzp & 0xFF
    emit(OP_CFG, payload=ren); M.cycle()
    emit(OP_CCLR); M.cycle(cnt_clear=1)
    for t in range(tiles):
        xs = [(xzp if rng.random() < sp_x else rng.randint(-128, 127)) & 0xFF for _ in range(N)]
        be = sum(1 << j for j in range(N) if not (zs and xs[j] == (xzp & 0xFF)))
        for r in range(N):
            if not (ren >> r) & 1:
                continue
            if mode:
                bs = [G.pack_w4(0 if rng.random() < sp_w else rng.randint(-7, 7),
                                0 if rng.random() < sp_w else rng.randint(-7, 7)) for _ in range(N)]
            else:
                bs = [(0 if rng.random() < sp_w else rng.randint(-127, 127)) & 0xFF for _ in range(N)]
            emit(OP_W, r, sum(b << (8 * j) for j, b in enumerate(bs)), be)
            M.cycle(w_we=1, w_row=r, w_data=bs, w_be=be)
        emit(OP_X, payload=sum(b << (8 * j) for j, b in enumerate(xs))); M.cycle(x_valid=1, x_data=xs)
    emit(OP_NOP); M.cycle()
    emit(OP_NOP); M.cycle()
    y = M.y(); v = 0
    for c, val in enumerate(y):
        v |= (val & M32) << (32 * c)
    emit(OP_CHKY, payload=v); M.cycle()
    c = M.cnt
    if chk_cnt:
        emit(OP_CHKC, payload=c['cycles'] | (c['macs'] << 32) | (c['gzero'] << 64) | (c['grow'] << 96) |
             (c['modesw'] << 128))
    emit(OP_END)
    os.makedirs(out, exist_ok=True)
    with open(os.path.join(out, 'core_vec.hex'), 'w') as f:
        f.write('\n'.join(lines) + '\n')
    return dict(c)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('kind')
    ap.add_argument('out')
    ap.add_argument('--n', type=int, default=4)
    ap.add_argument('--seed', type=int, default=1)
    ap.add_argument('--count', type=int, default=1000)
    ap.add_argument('--baseline', action='store_true')
    a = ap.parse_args()
    rng = random.Random(a.seed)
    os.makedirs(a.out, exist_ok=True)
    if a.kind == 'requant':
        print('requant vectors:', gen_requant(a.out, a.count, rng))
    elif a.kind == 'conf':
        print('confidence decisions:', gen_conf(a.out, a.count, rng))
    elif a.kind == 'core':
        nchk, nl = gen_core(a.out, a.count, rng, a.n, a.baseline)
        print('core checks:', nchk, 'commands:', nl)
    else:
        raise SystemExit('unknown kind')


if __name__ == '__main__':
    main()
