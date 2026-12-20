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
# header: op[3:0] row[7:4] mode[8] zs[9] xzp[17:10] be[25:18] bp_hi[26] cnt_off[27]


def gen_core(out, count, rng, N, baseline=False, wrap_test=True, pipe=1, bp_eps=None):
    M = G.CoreModel(N, adaptive=not baseline, pipe=pipe)
    lines = []
    nchk = [0]
    stats = dict(bp_cases=0, bp_eq_checks=0, w8_eq_checks=0)

    def emit(op, row=0, payload=0, be=0xFF):
        hdr = (op & 0xF) | ((row & 0xF) << 4) | ((M.mode & 1) << 8) | ((M.zs & 1) << 9) | \
              ((M.xzp & 0xFF) << 10) | ((be & 0xFF) << 18) | ((M.bp_hi & 1) << 26) | \
              ((0 if M.cnt_en else 1) << 27)
        lines.append(h(hdr, 32) + h(payload, PAYW))

    def pack_bytes(bs):
        v = 0
        for j, b in enumerate(bs):
            v |= (b & 0xFF) << (8 * j)
        return v

    def do_cfg(mode, zs, ren, xzp, bp_hi=0, cnt_en=None):
        M.mode, M.zs, M.row_en, M.xzp, M.bp_hi = mode, zs, ren, xzp & 0xFF, bp_hi
        if cnt_en is not None:
            M.cnt_en = cnt_en
        emit(OP_CFG, 0, ren)
        M.cycle()

    def do_w(r, bs, full=False):
        be = (1 << N) - 1 if (full or rng.random() < 0.8) else rng.randint(0, (1 << N) - 1)
        emit(OP_W, r, pack_bytes(bs), be)
        M.cycle(w_we=1, w_row=r, w_data=bs, w_be=be)

    def do_x(bs):
        emit(OP_X, 0, pack_bytes(bs))
        M.cycle(x_valid=1, x_data=bs)

    def do_nop():
        emit(OP_NOP)
        M.cycle()

    def do_clr():
        emit(OP_CLR)
        M.cycle(acc_clear=1)

    def do_cclr():
        emit(OP_CCLR)
        M.cycle(cnt_clear=1)

    def do_chky(expect=None):
        y = M.y()
        if expect is not None:       # independent reference must agree with the model
            for c, e in expect.items():
                assert (y[c] & M32) == (e & M32), ('model/ref mismatch', c, y[c], e)
        v = 0
        for c, val in enumerate(y):
            v |= (val & M32) << (32 * c)
        emit(OP_CHKY, 0, v)
        M.cycle()
        nchk[0] += 1

    def do_chkc():
        c = M.cnt
        v = c['cycles'] | (c['macs'] << 32) | (c['gzero'] << 64) | (c['grow'] << 96) | (c['modesw'] << 128)
        emit(OP_CHKC, 0, v)
        M.cycle()
        nchk[0] += 1

    def drain():
        for _ in range(2 + pipe):
            do_nop()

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

    def rand_bp_w(sp):
        r = rng.random()
        if r < sp:
            return 0
        if r < sp + 0.15:
            return rng.choice([-119, 119, -8, 7, 8, -9, 23, -24, 104, -104])   # plane edges
        return rng.randint(-119, 119)

    def bp_case(ep):
        """Bit-plane hi pass + lo pass (no clear) must equal the INT8 layer exactly;
        then the SAME layer is run in W8A8 mode on the RTL (N channels at a time)."""
        zs = rng.randint(0, 1)
        xzp = rng.choice([0, -128, 127, rng.randint(-128, 127)])
        sp = rng.choice([0.0, 0.0, 0.3, 0.6, 0.9])
        full = (1 << N) - 1
        ren = full if rng.random() < 0.8 else rng.randint(1, full)
        KT = rng.randint(1, 6)
        K = KT * N
        W = [[rand_bp_w(sp) for _ in range(K)] for _ in range(2 * N)]
        X = [rand_x(sp, xzp) for _ in range(KT)]
        xflat = [G.s8(b) for ch in X for b in ch]
        Hp, Lp = G.bp_planes(W)
        ah, al, afull = G.ref_bp_layer(W, xflat, G.s8(xzp & 0xFF))
        on = [c for c in range(2 * N) if (ren >> (c // 2)) & 1]
        # cheap (hi-plane) pass
        do_cfg(1, zs, ren, xzp, bp_hi=1)
        do_clr()
        for kt in range(KT):
            for r in range(N):
                if (ren >> r) & 1:
                    do_w(r, [Hp[r][kt * N + j] for j in range(N)], full=True)
            do_x(X[kt])
        drain()
        do_chky({c: G.wrap32(16 * ah[c]) for c in on})
        # escalation (lo-plane) pass, accumulators NOT cleared
        do_cfg(1, zs, ren, xzp, bp_hi=0)
        for kt in range(KT):
            for r in range(N):
                if (ren >> r) & 1:
                    do_w(r, [Lp[r][kt * N + j] for j in range(N)], full=True)
            do_x(X[kt])
        drain()
        do_chky({c: afull[c] for c in on})
        ref8 = G.ref_vmm(W, xflat, G.s8(xzp & 0xFF))
        assert all(afull[c] == ref8[c] for c in range(2 * N))
        stats['bp_cases'] += 1
        stats['bp_eq_checks'] += len(on)
        # the same layer through the plain W8A8 datapath
        if rng.random() < 0.5:
            for half in range(2):
                do_cfg(0, zs, full, xzp)
                do_clr()
                for kt in range(KT):
                    for r in range(N):
                        do_w(r, [W[half * N + r][kt * N + j] & 0xFF for j in range(N)], full=True)
                    do_x(X[kt])
                drain()
                do_chky({r: ref8[half * N + r] for r in range(N)})
                stats['w8_eq_checks'] += N

    # warm-up: write every weight lane once (DP_RESET=0 -> weights have no reset)
    for rr in range(N):
        do_w(rr, [0] * N, full=True)
    do_cclr()
    for ep in range(count):
        if not baseline and bp_eps and rng.random() < bp_eps:
            bp_case(ep)
            continue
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
        bp_hi = int(rng.random() < 0.3)            # x16 scaling (ignored unless W4 mode)
        cnt_en = int(rng.random() < 0.85)
        do_cfg(mode, zs, ren, xzp, bp_hi=bp_hi, cnt_en=cnt_en)
        do_clr()
        KT = rng.randint(1, 8)
        for kt in range(KT):
            rows = list(range(N))
            if rng.random() < 0.3:
                rng.shuffle(rows)
            for rr in rows:
                if rng.random() < 0.85 or ep == 0:
                    do_w(rr, rand_w(sp, mode), full=(ep == 0))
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
        if pipe:
            do_nop()
        do_chky()
        if rng.random() < 0.3:
            do_chkc()
        if rng.random() < 0.05:
            do_cclr()
    do_cfg(M.mode, M.zs, M.row_en, G.s8(M.xzp), bp_hi=0, cnt_en=1)
    do_chkc()
    if wrap_test:
        # accumulator wrap-around: max-magnitude products for ~17k cycles
        do_cfg(0, 0, (1 << N) - 1, -128)
        do_clr()
        for rr in range(N):
            do_w(rr, [0x80 if (rr % 2) else 0x7F] * N, full=True)
        for _ in range(17000 * 4 // N + 1):
            do_x([0x7F] * N)
        drain()
        do_chky()
        do_chkc()
    emit(OP_END)
    with open(os.path.join(out, 'core_vec.hex'), 'w') as f:
        f.write('\n'.join(lines) + '\n')
    return nchk[0], len(lines), stats


def gen_core_workload(out, N, rng, mode=0, zs=0, ren=None, sp_x=0.0, sp_w=0.0, tiles=256,
                      baseline=False, xzp=-128, chk_cnt=True, pipe=1, bp_hi=0, wgen=None):
    """Sequencer-like stream (load enabled rows, push x, repeat) for the
    switching-activity (VCD) study. Same command format as gen_core.
    wgen(rng) -> byte, optional custom weight-byte generator."""
    M = G.CoreModel(N, adaptive=not baseline, pipe=pipe)
    M.bp_hi = bp_hi
    ren = (1 << N) - 1 if ren is None else ren
    lines = []

    def emit(op, row=0, payload=0, be=0xFF):
        hdr = (op & 0xF) | ((row & 0xF) << 4) | ((mode & 1) << 8) | ((zs & 1) << 9) | ((xzp & 0xFF) << 10) | \
              ((be & 0xFF) << 18) | ((bp_hi & 1) << 26)
        lines.append(h(hdr, 32) + h(payload, PAYW))

    M.mode, M.zs, M.row_en, M.xzp = mode, zs, ren, xzp & 0xFF
    emit(OP_CFG, payload=ren); M.cycle()
    # warm-up: define every weight lane (non-reset weight registers)
    for r in range(N):
        emit(OP_W, r, 0, (1 << N) - 1)
        M.cycle(w_we=1, w_row=r, w_data=[0] * N, w_be=(1 << N) - 1)
    emit(OP_CCLR); M.cycle(cnt_clear=1)
    for t in range(tiles):
        xs = [(xzp if rng.random() < sp_x else rng.randint(-128, 127)) & 0xFF for _ in range(N)]
        be = sum(1 << j for j in range(N) if not (zs and xs[j] == (xzp & 0xFF)))
        for r in range(N):
            if not (ren >> r) & 1:
                continue
            if wgen is not None:
                bs = [wgen(rng) & 0xFF for _ in range(N)]
            elif mode:
                bs = [G.pack_w4(0 if rng.random() < sp_w else rng.randint(-7, 7),
                                0 if rng.random() < sp_w else rng.randint(-7, 7)) for _ in range(N)]
            else:
                bs = [(0 if rng.random() < sp_w else rng.randint(-127, 127)) & 0xFF for _ in range(N)]
            emit(OP_W, r, sum(b << (8 * j) for j, b in enumerate(bs)), be)
            M.cycle(w_we=1, w_row=r, w_data=bs, w_be=be)
        emit(OP_X, payload=sum(b << (8 * j) for j, b in enumerate(xs))); M.cycle(x_valid=1, x_data=xs)
    for _ in range(2 + pipe):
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
    ap.add_argument('--pipe', type=int, default=1)
    ap.add_argument('--bp', type=float, default=0.0, help='fraction of bit-plane episodes (core)')
    a = ap.parse_args()
    rng = random.Random(a.seed)
    os.makedirs(a.out, exist_ok=True)
    if a.kind == 'requant':
        print('requant vectors:', gen_requant(a.out, a.count, rng))
    elif a.kind == 'conf':
        print('confidence decisions:', gen_conf(a.out, a.count, rng))
    elif a.kind == 'core':
        nchk, nl, st = gen_core(a.out, a.count, rng, a.n, a.baseline, pipe=a.pipe, bp_eps=a.bp)
        print('core checks:', nchk, 'commands:', nl, 'bp:', st)
    else:
        raise SystemExit('unknown kind')


if __name__ == '__main__':
    main()
