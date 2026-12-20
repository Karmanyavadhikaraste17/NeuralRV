# SPDX-License-Identifier: Apache-2.0
"""
cocotb test for tt_um_neuralrv_vmm (Tiny Tapeout template style).

Every job is checked bit-exactly against nrv_golden.TTModel:
ACC[0..2N-1], OUT8, margin, top-1 index/value, top-2, budget, decision pins
and (adaptive build) the activity / decision counters. Also checks the on-chip
BENCH generator used for silicon energy measurements and (v2.1) bit-plane jobs:
hi pass x16, EXIT / ESCALATE / ACCEPT_CHEAP / SKIP decisions from the margin
and the energy level (register or ELVL pins), and the escalation lo pass on the
kept partial sums, whose ACC / OUT8 / margin must equal an independent W8A8
reference bit for bit (and, for C <= N, a W8A8 job run on the same chip).

Environment:
  NRV_BASELINE=1   expect the INT8-only baseline build (ADAPTIVE=0)
  NRV_JOBS=<n>     number of random jobs (default 40)
  NRV_SEED=<n>     python RNG seed
"""
import os
import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles

from nrv_golden import (TTModel, pack_w4, s8, wrap32, requant, bp_split,
                        EXIT, ESCALATE, ACCEPT, SKIP)

N = 4
NC = 2 * N
BASELINE = os.environ.get("NRV_BASELINE", "0") == "1"
JOBS = int(os.environ.get("NRV_JOBS", "40"))
BP_JOBS = int(os.environ.get("NRV_BP_JOBS", "40"))
SEED = int(os.environ.get("NRV_SEED", "1"))


class Host:
    """Bit-banged byte interface (what the RP2040 on the TT demo board does)."""

    def __init__(self, dut):
        self.dut = dut
        self.uio = 0

    async def _set_uio(self, v):
        self.uio = v
        self.dut.uio_in.value = v

    async def wr(self, b):
        self.dut.ui_in.value = b & 0xFF
        await self._set_uio(self.uio | 1)
        await ClockCycles(self.dut.clk, 2)
        await self._set_uio(self.uio & ~1)
        await ClockCycles(self.dut.clk, 2)

    async def cmd(self, op, payload=()):
        await self.wr(op)
        for b in payload:
            await self.wr(b)

    async def cmd32(self, op, v):
        v &= 0xFFFFFFFF
        await self.cmd(op, [(v >> (8 * i)) & 0xFF for i in range(4)])

    async def read(self, addr, n):
        await self.cmd(0x01, [addr])
        await ClockCycles(self.dut.clk, 2)
        out = []
        for i in range(n):
            out.append(int(self.dut.uo_out.value))
            await self._set_uio(self.uio | 2)
            await ClockCycles(self.dut.clk, 2)
            await self._set_uio(self.uio & ~2)
            await ClockCycles(self.dut.clk, 3)
        return out

    async def read32(self, addr, n=1):
        b = await self.read(addr, 4 * n)
        return [int.from_bytes(bytes(b[4 * i:4 * i + 4]), "little") for i in range(n)]

    async def wait_idle(self):
        for _ in range(10000):
            await ClockCycles(self.dut.clk, 1)
            if not (int(self.dut.uio_out.value) >> 4) & 1:
                return
        raise AssertionError("BUSY stuck")


async def reset(dut):
    clock = Clock(dut.clk, 20, unit="ns")       # 50 MHz
    cocotb.start_soon(clock.start())
    dut.ena.value = 1
    dut.ui_in.value = 0
    dut.uio_in.value = 0
    dut.rst_n.value = 0
    await ClockCycles(dut.clk, 10)
    dut.rst_n.value = 1
    await ClockCycles(dut.clk, 5)


async def check_all(dut, h, m, tag):
    errs = 0
    y = m.y()
    acc = await h.read32(0x00, NC)
    for c in range(NC):
        if acc[c] != (y[c] & 0xFFFFFFFF):
            dut._log.error(f"{tag} ACC[{c}] got {acc[c]:#x} exp {y[c] & 0xFFFFFFFF:#x}")
            errs += 1
    o8 = await h.read(0x20, NC)
    for c in range(m.nout):
        if o8[c] != m.out8[c]:
            dut._log.error(f"{tag} OUT8[{c}] got {o8[c]} exp {m.out8[c]}")
            errs += 1
    st, dec = await h.read(0x28, 2)
    margin, idx, t1, t2, bud = await h.read32(0x2C, 5)
    d = m.dec
    exp = dict(margin=d['margin'], idx=d['idx'], top1=d['top1'], top2=d['top2'], budget=m.budget)
    got = dict(margin=margin, idx=idx & 0xFFFF, top1=t1, top2=t2, budget=bud)
    for k in exp:
        if exp[k] != got[k]:
            dut._log.error(f"{tag} {k} got {got[k]:#x} exp {exp[k]:#x}")
            errs += 1
    if ((st >> 2) & 1) != d['exit'] or ((st >> 3) & 1) != d['escalate'] or not (st >> 1) & 1 \
            or ((st >> 7) & 1) != int(m.phase != 0):
        dut._log.error(f"{tag} STATUS {st:#x} exp exit={d['exit']} esc={d['escalate']} done=1")
        errs += 1
    if dec != m.dec_word():
        dut._log.error(f"{tag} DECISION {dec:#x} exp {m.dec_word():#x}")
        errs += 1
    pins = int(dut.uio_out.value)
    pe, pz = m.pins()
    if ((pins >> 6) & 1) != pe or ((pins >> 7) & 1) != pz:
        dut._log.error(f"{tag} pins {pins:#x} exp exit={pe} esc={pz}")
        errs += 1
    errs += await check_cnt(dut, h, m, tag)
    return errs


async def check_cnt(dut, h, m, tag):
    errs = 0
    lops, lops_lo, dw, lv, sk = await h.read32(0x40, 5)
    c = m.cnt
    exp_dw = c['d_exit'] | c['d_esc'] << 8 | c['d_acc'] << 16 | c['d_skip'] << 24
    got = dict(lops=lops, lops_lo=lops_lo, dec=dw, lvl=lv, skip=sk)
    exp = dict(lops=c['lops'], lops_lo=c['lops_lo'], dec=exp_dw,
               lvl=(m.lvl_used << 16) | m.e_level, skip=m.skip_level)
    if BASELINE:
        exp.update(lops=0, lops_lo=0, dec=0)
    for k in exp:
        if exp[k] != got[k]:
            dut._log.error(f"{tag} CNT {k} got {got[k]:#x} exp {exp[k]:#x}")
            errs += 1
    return errs


@cocotb.test()
async def test_neuralrv_vmm(dut):
    await reset(dut)
    h = Host(dut)
    rng = random.Random(SEED)
    m = TTModel(N=N, adaptive=not BASELINE)
    errs = 0

    ident = await h.read(0x54, 8)
    assert bytes(ident[:4]) == b"NRVT", ident
    feat = (0b00100 if BASELINE else 0b10111)   # {COUNTERS, DP_RESET, PIPE_RECOMB, BP, ADAPTIVE}
    assert ident[4:] == [NC, N, feat, 0x21], ident

    checks = 0
    for job in range(JOBS):
        mode = rng.randint(0, 1)
        zs = rng.randint(0, 1)
        csrc = rng.randint(0, 1)
        esc = rng.randint(0, 1)
        ren = rng.randint(1, (1 << N) - 1) if rng.random() < 0.4 else (1 << N) - 1
        xzp = rng.choice([0, 0, rng.randint(0, 255), 0x80, 0x7F])
        nout = rng.randint(1, NC)
        kt = rng.randint(1, 6)
        sp_x = rng.choice([0.0, 0.5, 0.8])
        sp_w = rng.choice([0.0, 0.3])

        await h.cmd(0x07); m.cnt_clear()
        await h.cmd(0x02, [mode | zs << 1 | csrc << 2 | esc << 3])
        m.set_mode(mode); m.zs, m.csrc, m.esc_en = zs, csrc, esc
        await h.cmd(0x03, [ren]); m.row_en = ren
        await h.cmd(0x04, [xzp]); m.xzp = xzp
        await h.cmd(0x05, [nout]); m.nout = nout
        # requant parameters
        if job % 3 == 0 or job < 2:
            bias = rng.choice([0, rng.randint(-5000, 5000), rng.randint(-2**31, 2**31 - 1)])
            m0 = rng.choice([1 << 30, rng.randint(1 << 28, 2**31 - 1), -2**31])
            shift = rng.randint(-20, 4)
            yzp = rng.randint(-128, 127)
            amin, amax = sorted([rng.randint(-128, 127), rng.randint(-128, 127)])
            if rng.random() < 0.5:
                amin, amax = -128, 127
            await h.cmd32(0x40, bias); await h.cmd32(0x41, m0)
            await h.cmd(0x42, [shift & 0x3F]); await h.cmd(0x43, [yzp & 0xFF])
            await h.cmd(0x44, [amin & 0xFF]); await h.cmd(0x45, [amax & 0xFF])
            m.bias, m.m0, m.shift, m.yzp, m.amin, m.amax = bias, m0, shift, yzp, amin, amax
        if job % 4 == 0:
            thr = rng.choice([0, rng.randint(0, 40), rng.randint(0, 2**20)])
            bud = rng.randint(0, 20)
            mn = rng.randint(0, 10)
            cost = rng.randint(0, 5)
            for a, v in enumerate([thr, bud, mn, cost]):
                await h.cmd32(0x30 + a, v)
            m.thr, m.budget, m.min_level, m.esc_cost = thr, bud, mn, cost

        await h.cmd(0x06); m.clear_acc()
        for _ in range(kt):
            for r in range(N):
                if mode and not BASELINE:
                    row = [pack_w4(0 if rng.random() < sp_w else rng.randint(-8, 7),
                                   0 if rng.random() < sp_w else rng.randint(-8, 7))
                           for _ in range(N)]
                else:
                    row = [0 if rng.random() < sp_w else rng.randint(0, 255) for _ in range(N)]
                await h.cmd(0x10 + r, row)
                m.w[r] = row
            x = [xzp if rng.random() < sp_x else rng.randint(0, 255) for _ in range(N)]
            await h.cmd(0x20, x)
            m.xpush(x)
        await h.wait_idle()
        await h.cmd(0x08); m.post()
        await h.wait_idle()
        e = await check_all(dut, h, m, f"job{job}")
        errs += e
        checks += 1
    dut._log.info(f"{checks} random jobs checked, errors={errs}")

    # ---- BENCH (on-chip PRNG activations, stationary weights) -------------
    for mode, zs, spars, cnt in [(0, 0, 0, 37), (0, 1, 128, 50), (1, 1, 205, 64), (1, 0, 0, 5)]:
        await h.cmd(0x07); m.cnt_clear()
        await h.cmd(0x02, [mode | zs << 1]); m.set_mode(mode); m.zs, m.csrc, m.esc_en = zs, 0, 0
        await h.cmd(0x03, [0xF]); m.row_en = 0xF
        await h.cmd(0x05, [NC]); m.nout = NC
        await h.cmd(0x0A, [spars]); m.spars = spars
        seed = rng.randint(1, 2**32 - 1)
        await h.cmd32(0x0B, seed); m.prng = seed
        await h.cmd(0x06); m.clear_acc()
        for r in range(N):
            row = [rng.randint(0, 255) for _ in range(N)]
            await h.cmd(0x10 + r, row); m.w[r] = row
        await h.cmd(0x09, [cnt & 0xFF, cnt >> 8]); m.bench(cnt)
        await h.wait_idle()
        await h.cmd(0x08); m.post()
        await h.wait_idle()
        errs += await check_all(dut, h, m, f"bench{mode}{zs}{spars}")
    errs += await bp_jobs(dut, h, m, rng)
    assert errs == 0, f"{errs} mismatches"


def ref_w8a8(W, X, xzp):
    """independent INT8 reference: acc[c] = sum_k W[c][k] * (x[k] - zp)."""
    return [wrap32(sum(w * (s8(x) - s8(xzp)) for w, x in zip(row, X))) for row in W]


async def bp_jobs(dut, h, m, rng):
    """v2.1 bit-plane jobs with partial-sum-reuse escalation."""
    errs = 0
    n_dec = {EXIT: 0, ESCALATE: 0, ACCEPT: 0, SKIP: 0}
    n_exact = n_w8 = 0
    for job in range(0 if BASELINE else BP_JOBS):
        tag = f"bp{job}"
        C = rng.randint(1, NC)
        kt = rng.randint(1, 5)
        K = kt * N
        xzp = rng.choice([0, 0, rng.randint(0, 255), 0x80])
        zs = rng.randint(0, 1)
        csrc = rng.randint(0, 1)
        dist = rng.choice(["uniform", "edge", "small"])
        sp_x = rng.choice([0.0, 0.5])

        def wv():
            if dist == "edge":
                return rng.choice([-119, 119, -8, 8, 7, -9, 0, rng.randint(-119, 119)])
            if dist == "small":
                return rng.randint(-12, 12)
            return rng.randint(-119, 119)
        W = [[wv() for _ in range(K)] for _ in range(C)]
        X = [xzp if rng.random() < sp_x else rng.randint(0, 255) for _ in range(K)]
        HI = [[bp_split(w)[0] for w in row] for row in W]
        LO = [[bp_split(w)[1] for w in row] for row in W]

        def plane_rows(P, kt_i):
            rows = []
            for r in range(N):
                row = []
                for j in range(N):
                    k = kt_i * N + j
                    e = P[2 * r][k] if 2 * r < C else 0
                    o = P[2 * r + 1][k] if 2 * r + 1 < C else 0
                    row.append(pack_w4(e, o))
                rows.append(row)
            return rows

        # configuration
        await h.cmd(0x02, [zs << 1 | csrc << 2]); m.set_mode(0); m.zs, m.csrc, m.esc_en = zs, csrc, 0
        await h.cmd(0x03, [0xF]); m.row_en = 0xF
        await h.cmd(0x04, [xzp]); m.xzp = xzp
        await h.cmd(0x05, [C]); m.nout = C
        if job % 2 == 0:
            bias = rng.choice([0, rng.randint(-3000, 3000)])
            m0 = rng.randint(1 << 29, 2**31 - 1)
            shift = rng.randint(-14, -6)
            await h.cmd32(0x40, bias); await h.cmd32(0x41, m0); await h.cmd(0x42, [shift & 0x3F])
            await h.cmd(0x43, [0]); await h.cmd(0x44, [0x80]); await h.cmd(0x45, [0x7F])
            m.bias, m.m0, m.shift, m.yzp, m.amin, m.amax = bias, m0, shift, 0, -128, 127
        thr = rng.choice([0, rng.randint(1, 30), rng.randint(1, 3000), 2**31])
        mn = rng.choice([0, 2, 300, 1000])
        await h.cmd32(0x30, thr); m.thr = thr
        await h.cmd32(0x32, mn); m.min_level = mn
        full, auto, skip_en, lsrc = (rng.random() < 0.2, rng.randint(0, 1),
                                     rng.randint(0, 1), rng.random() < 0.3)
        await h.cmd(0x0C, [int(full) | auto << 1 | skip_en << 2 | int(lsrc) << 3])
        m.bp_full, m.bp_auto, m.bp_skip_en, m.bp_lvl_src = int(full), auto, skip_en, int(lsrc)
        lvl = rng.choice([0, 50, 150, 500, 2000])
        skl = rng.choice([0, 100, 200])
        await h.cmd(0x0D, [lvl & 0xFF, lvl >> 8]); m.e_level = lvl
        await h.cmd(0x0E, [skl & 0xFF, skl >> 8]); m.skip_level = skl
        elvl = rng.randint(0, 3)
        await h._set_uio((h.uio & ~0xC) | (elvl << 2)); m.elvl = elvl
        if lsrc:   # small levels make sense for the 2-bit pins
            await h.cmd32(0x32, 2); m.min_level = 2
            await h.cmd(0x0E, [1, 0]); m.skip_level = 1
        await ClockCycles(dut.clk, 3)

        # cheap pass (hi plane, x16)
        await h.cmd(0x0F); m.bp_start()
        if m.phase == 3:          # SKIP
            n_dec[SKIP] += 1
            errs += await check_cnt(dut, h, m, tag)
            st, dec = await h.read(0x28, 2)
            if dec != m.dec_word():
                dut._log.error(f"{tag} SKIP DECISION {dec:#x} exp {m.dec_word():#x}"); errs += 1
            continue
        for t in range(kt):
            for r, row in enumerate(plane_rows(HI, t)):
                await h.cmd(0x10 + r, row); m.w[r] = row
            xc = X[t * N:(t + 1) * N]
            await h.cmd(0x20, xc); m.xpush(xc)
        await h.wait_idle()
        await h.cmd(0x08); m.post()
        await h.wait_idle()
        errs += await check_all(dut, h, m, tag + "hi")
        d = m.dcode
        n_dec[d] += 1
        if d != ESCALATE:
            continue
        # escalation: lo plane on top of the kept partial sums
        for t in range(kt):
            for r, row in enumerate(plane_rows(LO, t)):
                await h.cmd(0x10 + r, row); m.w[r] = row
            xc = X[t * N:(t + 1) * N]
            await h.cmd(0x20, xc); m.xpush(xc)
        await h.wait_idle()
        await h.cmd(0x08); m.post()
        await h.wait_idle()
        errs += await check_all(dut, h, m, tag + "lo")
        # independent W8A8 reference (no bit-plane arithmetic involved)
        ref = ref_w8a8(W, X, xzp)
        acc = await h.read32(0x00, NC)
        o8 = await h.read(0x20, NC)
        for c in range(C):
            q = requant(ref[c], m.bias, m.m0, m.shift, m.yzp, m.amin, m.amax) & 0xFF
            if acc[c] != (ref[c] & 0xFFFFFFFF) or o8[c] != q:
                dut._log.error(f"{tag} escalated ch{c}: acc {acc[c]:#x} vs W8A8 {ref[c] & 0xFFFFFFFF:#x}")
                errs += 1
        n_exact += C
        # C <= N: the same layer as a plain W8A8 job on the chip must agree
        if C <= N:
            await h.cmd(0x02, [zs << 1 | csrc << 2]); m.set_mode(0)
            await h.cmd(0x05, [C]); m.nout = C
            await h.cmd(0x06); m.clear_acc()
            for t in range(kt):
                for r in range(N):
                    row = [(W[r][t * N + j] & 0xFF) if r < C else 0 for j in range(N)]
                    await h.cmd(0x10 + r, row); m.w[r] = row
                xc = X[t * N:(t + 1) * N]
                await h.cmd(0x20, xc); m.xpush(xc)
            await h.wait_idle()
            await h.cmd(0x08); m.post()
            await h.wait_idle()
            errs += await check_all(dut, h, m, tag + "w8")
            acc2 = await h.read32(0x00, C)
            if acc2 != acc[:C]:
                dut._log.error(f"{tag} W8A8 job {acc2} != BP escalated {acc[:C]}"); errs += 1
            n_w8 += 1
    dut._log.info(f"BP jobs: decisions {n_dec}, {n_exact} escalated outputs == W8A8 reference, "
                  f"{n_w8} re-run as W8A8 jobs, errors={errs}")
    if not BASELINE:
        assert n_dec[ESCALATE] > 0 and n_dec[EXIT] > 0, n_dec

    # BP + BENCH: hi BENCH, lo BENCH with the same seed == W8A8 BENCH (BP_FULL)
    if not BASELINE:
        Wb = [[rng.randint(-119, 119) for _ in range(N)] for _ in range(N)]
        seed = rng.randint(1, 2**32 - 1)
        cnt = 40
        await h.cmd(0x02, [0]); m.set_mode(0); m.zs = m.csrc = 0
        await h.cmd(0x05, [N]); m.nout = N
        await h.cmd(0x0A, [0]); m.spars = 0
        await h.cmd(0x06); m.clear_acc()
        for r in range(N):
            row = [w & 0xFF for w in Wb[r]]
            await h.cmd(0x10 + r, row); m.w[r] = row
        await h.cmd32(0x0B, seed); m.prng = seed
        await h.cmd(0x09, [cnt, 0]); m.bench(cnt)
        await h.wait_idle()
        ref = await h.read32(0x00, N)
        await h.cmd(0x0C, [1]); m.bp_full = 1; m.bp_auto = m.bp_skip_en = m.bp_lvl_src = 0
        await h.cmd(0x05, [NC]); m.nout = NC
        await h.cmd(0x0F); m.bp_start()
        for P in (0, 1):
            for r in range(N):
                row = [pack_w4(bp_split(Wb[2 * r][j])[P] if 2 * r < N else 0,
                               bp_split(Wb[2 * r + 1][j])[P] if 2 * r + 1 < N else 0)
                       for j in range(N)]
                await h.cmd(0x10 + r, row); m.w[r] = row
            await h.cmd32(0x0B, seed); m.prng = seed
            await h.cmd(0x09, [cnt, 0]); m.bench(cnt)
            await h.wait_idle()
            await h.cmd(0x08); m.post()
            await h.wait_idle()
        errs += await check_all(dut, h, m, "bpbench")
        acc = await h.read32(0x00, NC)
        if acc[0:N] != ref[0:N]:
            dut._log.error(f"bpbench: BP {acc} vs W8A8 BENCH {ref}"); errs += 1
        dut._log.info(f"BP BENCH escalated == W8A8 BENCH: {errs == 0}")
    return errs
