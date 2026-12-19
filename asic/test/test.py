# SPDX-License-Identifier: Apache-2.0
"""
cocotb test for tt_um_neuralrv_vmm (Tiny Tapeout template style).

Every job is checked bit-exactly against nrv_golden.TTModel:
ACC[0..2N-1], OUT8, margin, top-1 index/value, top-2, budget, decision pins
and (adaptive build) all activity counters. Also checks the on-chip BENCH
generator used for silicon energy measurements.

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

from nrv_golden import TTModel, pack_w4, s8

N = 4
NC = 2 * N
BASELINE = os.environ.get("NRV_BASELINE", "0") == "1"
JOBS = int(os.environ.get("NRV_JOBS", "40"))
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
    st = (await h.read(0x28, 1))[0]
    margin, idx, t1, t2, bud = await h.read32(0x2C, 5)
    d = m.dec
    exp = dict(margin=d['margin'], idx=d['idx'], top1=d['top1'], top2=d['top2'], budget=m.budget)
    got = dict(margin=margin, idx=idx & 0xFFFF, top1=t1, top2=t2, budget=bud)
    for k in exp:
        if exp[k] != got[k]:
            dut._log.error(f"{tag} {k} got {got[k]:#x} exp {exp[k]:#x}")
            errs += 1
    if ((st >> 2) & 1) != d['exit'] or ((st >> 3) & 1) != d['escalate'] or not (st >> 1) & 1:
        dut._log.error(f"{tag} STATUS {st:#x} exp exit={d['exit']} esc={d['escalate']} done=1")
        errs += 1
    pins = int(dut.uio_out.value)
    if ((pins >> 6) & 1) != d['exit'] or ((pins >> 7) & 1) != d['escalate']:
        dut._log.error(f"{tag} pins {pins:#x}")
        errs += 1
    cnt = await h.read32(0x40, 5)
    for k, v in zip(['cycles', 'macs', 'gzero', 'grow', 'modesw'], cnt):
        e = m.cnt[k] if not BASELINE else 0
        if v != e:
            dut._log.error(f"{tag} CNT {k} got {v} exp {e}")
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
    assert ident[4:] == [NC, N, 0 if BASELINE else 1, 0 if BASELINE else 1], ident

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
    assert errs == 0, f"{errs} mismatches"
