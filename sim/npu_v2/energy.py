#!/usr/bin/env python3
"""
Activity-based energy ESTIMATE for the NPU v2 adaptive VMM.
v2.1: `energy.py --v21` runs the bit-plane study (static W8A8, static W4A8 with a
separate INT4 model, BP cheap pass, BP escalated with partial-sum reuse, cascade
break-even rates with the Horowitz-style model AND the post-layout SKY130 per-MAC
numbers, gate-level toggles v2.0 vs v2.1) -> build/energy_v21_report.md.

Two pieces of evidence, both produced from RTL simulation:

 (1) System level (nrv_vmm_axil, N=4): a fixed exit-layer workload is run on the
     RTL through tb_axil (Icarus). The activity counters (SRAM reads, lane-ops,
     gated lane-ops, tile skips, cycles) are READ BACK FROM THE RTL (and checked
     against the golden model), then multiplied by a per-operation energy table.
 (2) Core level (nrv_vmm_core, N=4): switching activity (VCD toggle counts)
     of the baseline vs adaptive core for the same data stream.

PER-OPERATION ENERGY MODEL (45 nm, 0.9 V) - ESTIMATES, NOT SIGN-OFF NUMBERS
  Sources: M. Horowitz, "Computing's energy problem (and what we can do about
  it)", ISSCC 2014: 8b int add 0.03 pJ, 32b int add 0.1 pJ, 8b int mult 0.2 pJ,
  32b int mult 3.1 pJ, 8 KB SRAM 64b read ~10 pJ.
  Derived / assumed here (clearly marked):
   * 1 KB SRAM, 32-bit access: 2.0 pJ  (8 KB/64b 10 pJ scaled by sqrt(capacity)
     and word width; assumption, sensitivity +-2x shown in RESULTS.md)
   * flip-flop write energy 5 fJ/bit (assumption)
   * a 9x4 multiplier ~ half of a 9x8 multiplier (partial-product count)
   * control/clock-tree overhead 0.3 pJ per busy cycle (assumption)
   * leakage is NOT modelled (it favours the fastest configuration)
"""
import os
import random
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import golden as G            # noqa: E402
import gen_axil as A          # noqa: E402
import gen_vectors as GV      # noqa: E402
import toggle                 # noqa: E402

RTL = os.path.join(os.path.dirname(os.path.dirname(HERE)), 'rtl', 'npu_v2')
BUILD = os.path.join(HERE, 'build', 'energy')

E = dict(
    MUL8=0.2, ADD8=0.03, ADD32=0.1, MUL32=3.1,
    SRAM32=2.0,          # assumption (see header)
    FF_BIT=0.005,        # assumption
    CTRL_CYCLE=0.3,      # assumption
)
E['LANE8'] = E['MUL8'] + E['ADD8'] + 9 * E['FF_BIT']                # 1 MAC
E['LANE4'] = 2 * (E['MUL8'] / 2) + 2 * E['ADD8'] + 9 * E['FF_BIT']   # 2 MACs
E['GATED'] = 0.0      # isolated lane: inputs frozen (zero-detect logic ignored)
E['WROW'] = 32 * E['FF_BIT']                                        # N=4 row load
E['RQ'] = E['MUL32'] + 3 * E['ADD32']
E['CONF'] = 2 * E['ADD32']

N = 4
K = 64
KT = K // N


# ---------------------------------------------------------------------------
# (1) system-level workload, run on RTL
# ---------------------------------------------------------------------------
class Workload(A.Scenario):
    """Fixed-structure jobs; every quantity is checked by tb_axil, counters that
    depend on timing are read with mask 0 (reported, not checked)."""

    def wmem(self, which, word, data_bytes):          # always full-word writes
        base = self.m.memwin * (1 if which == 'w' else 2)
        for s in range(N // 4):
            v = sum((data_bytes[4 * s + b] & 0xFF) << (8 * b) for b in range(4))
            self.emit(0, base + word * N + 4 * s, v)
            self.m.write_mem(which, word, s, v)

    def setup_data(self, sp, rng):
        m = self.m
        self.x = [[(-128 if rng.random() < sp else rng.randint(-127, 127)) & 0xFF for _ in range(N)]
                  for _ in range(KT)]
        for kt in range(KT):
            self.wmem('x', kt, self.x[kt])
        # weights: W8 table for 8 channels at WMEM words [0, 2*KT*N), W4 packed at [2*KT*N, 3*KT*N)
        W8 = [[rng.randint(-127, 127) for _ in range(K)] for _ in range(8)]
        W4 = [[max(-7, min(7, w // 16)) for w in row] for row in W8]
        self.W8, self.W4 = W8, W4
        base = 0
        for half in range(2):                       # channels 0-3, 4-7
            for kt in range(KT):
                for r in range(N):
                    self.wmem('w', base + kt * N + r,
                              [W8[4 * half + r][kt * N + j] & 0xFF for j in range(N)])
            base += KT * N
        self.w4base = base
        for kt in range(KT):
            for r in range(N):
                self.wmem('w', base + kt * N + r,
                          [G.pack_w4(W4[2 * r][kt * N + j], W4[2 * r + 1][kt * N + j]) for j in range(N)])
        for c in range(2 * N):
            self.wr(A.T_BIAS + c, 0)
            self.wr(A.T_M0 + c, 1 << 30)
            self.wr(A.T_SHIFT + c, (-10) & 0x3F)
        for idx, v in ((A.R_XZP, 0x80), (A.R_YZP, 0), (A.R_AMIN, 0x80), (A.R_AMAX, 0x7F), (A.R_XBASE, 0),
                       (A.R_KT, KT), (A.R_POFF_A, 0), (A.R_POFF_B, 0)):
            self.wr(idx, v)

    def job(self, mode, zs, rowen, wbase, nout, post=1, auto=0, tag=''):
        self.wr(A.R_CTRL, 1 << 8)                              # clear counters
        self.wr(A.R_ROWEN_A, rowen)
        self.wr(A.R_WBASE_A, wbase)
        self.wr(A.R_NOUT_A, nout)
        ctrl = 1 | (1 << 1) | (mode << 2) | (zs << 3) | (auto << 4) | (post << 7)
        self.wr(A.R_CTRL, ctrl)
        self.emit(2, 4 * A.R_STATUS, 0x2, 0x3)
        for idx in (A.R_MACS, A.R_GZ, A.R_GR, A.R_WRD, A.R_XRD, A.R_TSK, A.R_CCYC):
            self.rd(idx)
        self.emit(1, 4 * A.R_KCYC, 0, 0)                       # informational (cycles)
        for c in range(2 * N):
            self.rd(A.T_ACC + c)
        self.jobs.append(tag)


def run_rtl_workloads():
    os.makedirs(BUILD, exist_ok=True)
    results = {}
    for sp in (0.0, 0.5, 0.8):
        rng = random.Random(100 + int(sp * 10))
        sc = Workload(N, rng)
        sc.jobs = []
        sc.setup_data(sp, rng)
        # configs: (name, [(mode, zs, rowen, wbase, nout)...]) - one inference = 8 classes
        cfgs = [
            ('W8A8 dense (no zero-skip)', [(0, 0, 0xF, 0, 4), (0, 0, 0xF, KT * N, 4)]),
            ('W8A8 + zero-skip', [(0, 1, 0xF, 0, 4), (0, 1, 0xF, KT * N, 4)]),
            ('W8A8 half-width + zero-skip', [(0, 1, 0x3, 0, 2), (0, 1, 0xC, 0, 2),
                                             (0, 1, 0x3, KT * N, 2), (0, 1, 0xC, KT * N, 2)]),
            ('W4A8 + zero-skip', [(1, 1, 0xF, sc.w4base, 8)]),
        ]
        for name, jobs in cfgs:
            for j in jobs:
                sc.job(*j, tag=name)
        sc.emit(3)
        d = os.path.join(BUILD, 'sp%02d' % int(sp * 100))
        os.makedirs(d, exist_ok=True)
        with open(os.path.join(d, 'axil_vec.hex'), 'w') as f:
            f.write('\n'.join(sc.lines) + '\n')
        srcs = [os.path.join(HERE, 'tb', 'tb_axil.v')] + [os.path.join(RTL, f) for f in (
            'nrv_vmm_core.v', 'nrv_vmm_row.v', 'nrv_icg.v', 'nrv_requant.v', 'nrv_confidence.v',
            'nrv_sram_bw.v', 'nrv_vmm_axil.v')]
        subprocess.run(['iverilog', '-g2005', '-o', 'sim.vvp', '-s', 'tb_axil'] + srcs, cwd=d, check=True)
        out = subprocess.run(['vvp', '-n', 'sim.vvp'], cwd=d, capture_output=True, text=True).stdout
        if 'PASS' not in out:
            raise SystemExit('RTL energy workload FAILED:\n' + out[-2000:])
        cyc = [int(m.group(1)) for m in re.finditer(r'INFO read addr=000080 data=(\d+)', out)]
        # counters from the model == RTL (checked); aggregate per config
        per = {}
        # replay model to get per-job counters (the TB has verified they match RTL)
        rng = random.Random(100 + int(sp * 10))
        sc2 = Workload(N, rng)
        sc2.jobs = []
        sc2.setup_data(sp, rng)
        ji = 0
        for name, jobs in cfgs:
            agg = dict(wreads=0, xreads=0, tskip=0, macs=0, gzero=0, grow=0, cycles=0,
                       pushes=0, rows=0, outs=0, w4=0, lane4=0, lane8=0)
            for (mode, zs, rowen, wbase, nout) in jobs:
                sc2.job(mode, zs, rowen, wbase, nout, tag=name)
                m = sc2.m
                k, cc = m.k, m.core.cnt
                pushes = k['xreads'] - k['tskip']
                nrows = bin(rowen).count('1')
                agg['wreads'] += k['wreads']; agg['xreads'] += k['xreads']; agg['tskip'] += k['tskip']
                agg['macs'] += cc['macs']; agg['gzero'] += cc['gzero']; agg['grow'] += cc['grow']
                agg['pushes'] += pushes
                agg['accupd'] = agg.get('accupd', 0) + pushes * nrows * (2 if mode else 1)
                agg['rowloads'] = agg.get('rowloads', 0) + k['wreads']
                agg['outs'] += nout
                if mode: agg['lane4'] += cc['macs']
                else: agg['lane8'] += cc['macs']
                agg['cycles'] += cyc[ji]
                ji += 1
            per[name] = agg
        results[sp] = per
    return results


def energy_of(a, sram=E['SRAM32']):
    parts = dict(
        sram=(a['wreads'] + a['xreads'] + KT) * sram,      # + KT activation writes / inference
        datapath=a['lane8'] * E['LANE8'] + a['lane4'] * E['LANE4'] + a['gzero'] * E['GATED'],
        accum=a['accupd'] * E['ADD32'] + a['rowloads'] * E['WROW'],
        post=a['outs'] * (E['RQ'] + E['CONF']),
        ctrl=a['cycles'] * E['CTRL_CYCLE'],
    )
    parts['total'] = sum(parts.values())
    return parts


# ---------------------------------------------------------------------------
# (2) core-level switching activity (VCD)
# ---------------------------------------------------------------------------
def vcd_study(tiles=300):
    """Gate-level switching activity: the yosys generic-gate netlists of the
    baseline and adaptive cores (COUNTERS=0, N=4; produced by
    synth/run_synth.sh) are simulated with yosys simcells and every net of the
    DUT is dumped. Toggles of gate outputs are a technology-independent proxy for
    dynamic (data-dependent) power. Clock-pin/clock-tree power is NOT included."""
    syn = os.path.join(HERE, 'build', 'synth')
    nets = {False: os.path.join(syn, 'core_n4_adaptive.v'), True: os.path.join(syn, 'core_n4_baseline.v')}
    for v in nets.values():
        if not os.path.exists(v):
            print('(gate-level study skipped: run synth/run_synth.sh first; missing %s)' % v)
            return []
    simcells = None
    for cand in ('/usr/share/yosys/simcells.v', '/usr/local/share/yosys/simcells.v'):
        if os.path.exists(cand):
            simcells = cand
    try:
        dd = subprocess.run(['yosys-config', '--datdir'], capture_output=True, text=True).stdout.strip()
        if dd and os.path.exists(os.path.join(dd, 'simcells.v')):
            simcells = os.path.join(dd, 'simcells.v')
    except OSError:
        pass
    if simcells is None:
        print('(gate-level study skipped: yosys simcells.v not found)')
        return []
    rows = []
    cfgs = [('baseline W8A8 (ADAPTIVE=0)', dict(mode=0, zs=0), True, 1),
            ('adaptive W8A8, zero-skip off', dict(mode=0, zs=0), False, 1),
            ('adaptive W8A8, zero-skip on', dict(mode=0, zs=1), False, 1),
            ('adaptive W8A8 half-width, zs on', dict(mode=0, zs=1, ren=0x3), False, 0.5),
            ('adaptive W4A8, zero-skip on', dict(mode=1, zs=1), False, 2)]
    for sp in (0.0, 0.5, 0.8):
        for name, kw, base, macmul in cfgs:
            d = os.path.join(BUILD, 'gl_%02d_%s' % (int(sp * 100), re.sub(r'\W+', '_', name)))
            os.makedirs(d, exist_ok=True)
            cnt = GV.gen_core_workload(d, N, random.Random(7), sp_x=sp, tiles=tiles, baseline=base,
                                       chk_cnt=False, **kw)
            subprocess.run(['iverilog', '-g2005', '-DDUMP', '-DGATE', '-o', 'sim.vvp', '-s', 'tb_core',
                            os.path.join(HERE, 'tb', 'tb_core.v'), nets[base], simcells],
                           cwd=d, check=True, capture_output=True)
            out = subprocess.run(['vvp', '-n', 'sim.vvp'], cwd=d, capture_output=True, text=True).stdout
            ok = ' PASS' in out
            tot, _ = toggle.count(os.path.join(d, 'core.vcd'))
            macs = tiles * N * N * macmul
            rows.append(dict(sp=sp, name=name, ok=ok, total=tot, macs_useful=macs,
                             gated=cnt['gzero'] + cnt['grow'], issued=cnt['macs']))
            os.remove(os.path.join(d, 'core.vcd'))
    return rows


# ===========================================================================
# v2.1: bit-plane cascade (partial-sum reuse) vs full-recompute cascade
# ===========================================================================
SRCS21 = ['nrv_vmm_core.v', 'nrv_vmm_row.v', 'nrv_icg.v', 'nrv_requant.v', 'nrv_confidence.v',
          'nrv_sram_bw.v', 'nrv_vmm_axil.v']

# Post-layout SKY130 numbers (asic/README.md s.5): WHOLE-CHIP (TT slice) pJ per MAC at
# 50 MHz, tt corner, 0 % activation sparsity, array at full throughput (BENCH).
# One W4A8 MAC (4-bit weight x 8-bit activation) counts as 1 MAC.
PL = dict(base_w8=13.54, adapt_w8=16.85, adapt_w4=8.96)


class BPWork(A.Scenario):
    """One exit layer (K inputs, C outputs) stored three ways in WMEM:
    INT8 rows (legacy W8A8), a SEPARATE INT4 model (legacy W4A8) and the two
    bit-planes of the INT8 weights (v2.1 BP). Every job is run on the RTL by
    tb_axil and every counter is checked against the model."""

    def wmem(self, which, word, data_bytes, full=True):
        return A.Scenario.wmem(self, which, word, data_bytes, True)

    def setup(self, K, C, sp_x, wdist, rng):
        N, m = self.N, self.m
        KT = K // N
        self.K, self.C, self.KT = K, C, KT
        if wdist == 'laplace':
            W = [[max(-119, min(119, int(round(rng.expovariate(1 / 18.0)) * rng.choice([-1, 1]))))
                  for _ in range(K)] for _ in range(C)]
        else:
            W = [[rng.randint(-119, 119) for _ in range(K)] for _ in range(C)]
        self.W = W
        X = [[(-128 if rng.random() < sp_x else rng.randint(-127, 127)) & 0xFF for _ in range(N)]
             for _ in range(KT)]
        for kt in range(KT):
            self.wmem('x', kt, X[kt])
        base = 0
        self.w8base = []
        for g in range(C // N):                                   # INT8, N channels per job
            self.w8base.append(base)
            for kt in range(KT):
                for r in range(N):
                    self.wmem('w', base + kt * N + r, [W[g * N + r][kt * N + j] & 0xFF for j in range(N)])
            base += KT * N
        W4 = [[max(-7, min(7, int(round(w / 16.0)))) for w in row] for row in W]   # separate INT4 model
        self.w4base = []
        for g in range(C // (2 * N)):
            self.w4base.append(base)
            for kt in range(KT):
                for r in range(N):
                    self.wmem('w', base + kt * N + r,
                              [G.pack_w4(W4[g * 2 * N + 2 * r][kt * N + j], W4[g * 2 * N + 2 * r + 1][kt * N + j])
                               for j in range(N)])
            base += KT * N
        Hp, Lp = G.bp_planes(W)
        T = C // (2 * N)
        self.bp_hi_base = base
        for t in range(T):
            for kt in range(KT):
                for r in range(N):
                    self.wmem('w', base + (t * KT + kt) * N + r, [Hp[t * N + r][kt * N + j] for j in range(N)])
        base += T * KT * N
        self.bp_lo_base = base
        for t in range(T):
            for kt in range(KT):
                for r in range(N):
                    self.wmem('w', base + (t * KT + kt) * N + r, [Lp[t * N + r][kt * N + j] for j in range(N)])
        base += T * KT * N
        assert base <= m.wdepth, 'layer does not fit WMEM'
        for c in range(m.PD):
            self.wr(A.T_BIAS + c, 0)
            self.wr(A.T_M0 + c, 1 << 30)
            self.wr(A.T_SHIFT + c, (-10) & 0x3F)
        for idx, v in ((A.R_XZP, 0x80), (A.R_YZP, 0), (A.R_AMIN, 0x80), (A.R_AMAX, 0x7F), (A.R_XBASE, 0),
                       (A.R_KT, KT), (A.R_POFF_A, 0), (A.R_POFF_B, 0), (A.R_THR, 0), (A.R_MINL, 0)):
            self.wr(idx, v)

    def run_job(self, ctrl, tag, **regs):
        self.wr(A.R_CTRL, 1 << 8)
        for k, v in regs.items():
            self.wr(getattr(A, k), v)
        stats = dict(accupd=0, pushes=0, lane4=0, lane8=0)
        orig = self.m.core.cycle

        def cyc(**kw):
            r = orig(**kw)
            if kw.get('x_valid'):
                c = self.m.core
                rows = bin(c.row_en).count('1')
                stats['pushes'] += 1
                stats['accupd'] += rows * (2 if c.mode else 1)
                stats['lane4' if c.mode else 'lane8'] += c.last_lane_ops
            return r
        self.m.core.cycle = cyc
        self.wr(A.R_CTRL, ctrl)
        self.m.core.cycle = orig
        self.emit(2, 4 * A.R_STATUS, 0x2, 0x3)
        for idx in (A.R_MACS, A.R_GZ, A.R_WRD, A.R_XRD, A.R_TSK, A.R_CCYC, A.R_MHI, A.R_MLO, A.R_DECISION):
            self.rd(idx)
        self.emit(1, 4 * A.R_KCYC, 0, 0)                       # cycles: informational
        k = self.m.k
        a = dict(wreads=k['wreads'], xreads=k['xreads'], cycles_model=None, **stats)
        a['outs_post'] = sum(1 for _ in range(0))
        self.jobs.append((tag, a))
        return a


def energy21(a, outs, accram_w=0, accram_r=0, sram=None):
    sram = E['SRAM32'] if sram is None else sram
    parts = dict(
        sram=(a['wreads'] + a['xreads']) * sram,
        datapath=a['lane8'] * E['LANE8'] + a['lane4'] * E['LANE4'],
        accum=a['accupd'] * E['ADD32'] + a['wreads'] * E['WROW'],
        post=outs * (E['RQ'] + E['CONF']),
        accram=accram_w * 32 * E['FF_BIT'] + accram_r * E['ADD32'],
        ctrl=a['cycles'] * E['CTRL_CYCLE'],
    )
    parts['total'] = sum(parts.values())
    return parts


def bp_study(K=64, shapes=((4, 8), (4, 16)), wbytes=4096, sparsities=(0.0, 0.5), wdists=('uniform', 'laplace')):
    """Runs static W8A8 / static W4A8 / BP-cheap / BP-escalated on the RTL, returns energies."""
    out = []
    for (N, C) in shapes:
        for sp in sparsities:
            for wd in wdists:
                rng = random.Random(1000 + C + int(sp * 10) + len(wd))
                sc = BPWork(N, rng, maxout=max(16, C), wbytes=wbytes)
                sc.jobs = []
                sc.setup(K, C, sp, wd, rng)
                ZS = 1 << 3
                jobs = []
                for g, b in enumerate(sc.w8base):
                    jobs.append(('W8A8', dict(R_WBASE_A=b, R_ROWEN_A=(1 << N) - 1, R_NOUT_A=N),
                                 1 | 2 | ZS | (1 << 7), N))
                for b in sc.w4base:
                    jobs.append(('W4A8', dict(R_WBASE_A=b, R_ROWEN_A=(1 << N) - 1, R_NOUT_A=2 * N),
                                 1 | 2 | 4 | ZS | (1 << 7), 2 * N))
                bpregs = dict(R_WBASE_A=sc.bp_hi_base, R_WBASE_B=sc.bp_lo_base, R_NOUT_A=C)
                jobs.append(('BP cheap (EXIT)', bpregs, 1 | ZS | (1 << 9), C))
                jobs.append(('BP escalated', bpregs, 1 | ZS | (1 << 9) | (1 << 10), C))
                res = []
                for tag, regs, ctrl, outs in jobs:
                    a = sc.run_job(ctrl, tag, **regs)
                    res.append((tag, dict(a), outs))
                sc.emit(3)
                d = os.path.join(BUILD, 'v21_n%d_c%d_sp%02d_%s' % (N, C, int(sp * 100), wd))
                os.makedirs(d, exist_ok=True)
                with open(os.path.join(d, 'axil_vec.hex'), 'w') as f:
                    f.write('\n'.join(sc.lines) + '\n')
                srcs = [os.path.join(HERE, 'tb', 'tb_axil.v')] + [os.path.join(RTL, f) for f in SRCS21]
                subprocess.run(['iverilog', '-g2005', '-Ptb_axil.N=%d' % N, '-Ptb_axil.MAXOUT=%d' % max(16, C), '-Ptb_axil.WMEM_BYTES=%d' % wbytes,
                                '-o', 'sim.vvp', '-s', 'tb_axil'] + srcs, cwd=d, check=True)
                txt = subprocess.run(['vvp', '-n', 'sim.vvp'], cwd=d, capture_output=True, text=True).stdout
                if ' PASS' not in txt:
                    raise SystemExit('v2.1 RTL energy workload FAILED:\n' + txt[-2000:])
                cyc = [int(m.group(1)) for m in re.finditer(r'INFO read addr=000080 data=(\d+)', txt)]
                agg = {}
                for (tag, a, outs), cy in zip(res, cyc):
                    a['cycles'] = cy
                    T = (C + 2 * N - 1) // (2 * N)
                    esc = tag == 'BP escalated'
                    e = energy21(a, outs * (2 if esc else 1),
                                 accram_w=(C * (2 if esc else 1)) if tag.startswith('BP') else 0,
                                 accram_r=C if (esc and T > 1) else 0)
                    if tag not in agg:
                        agg[tag] = dict(e=dict((k, 0.0) for k in e), a=dict((k, 0) for k in a if a[k] is not None))
                    for k in e:
                        agg[tag]['e'][k] += e[k]
                    for k in agg[tag]['a']:
                        agg[tag]['a'][k] += a[k]
                out.append(dict(N=N, C=C, sp=sp, wd=wd, agg=agg))
    return out


def cascade_table(E8, E4, Ec, Ef):
    """E8 static W8A8, E4 static W4A8 (separate INT4 model), Ec BP cheap, Ef BP escalated."""
    rows = []
    for p in (0.0, 0.1, 0.2, 0.3, 0.5, 0.7, 0.9, 1.0):
        old = E4 + p * E8                  # full recompute
        new = Ec + p * (Ef - Ec)           # partial-sum reuse
        rows.append((p, old / E8, new / E8))
    be_old = (E8 - E4) / E8
    be_new = (E8 - Ec) / (Ef - Ec)
    return rows, be_old, be_new


def postlayout_table():
    lines = []
    lines.append('| static reference | E_ref [pJ/MAC] | cascade | cheap [pJ/MAC] | escalation adds [pJ/MAC] | break-even p* |')
    lines.append('|---|---|---|---|---|---|')
    res = {}
    for refname, ref in (('INT8-only baseline chip, W8A8', PL['base_w8']), ('adaptive chip, W8A8', PL['adapt_w8'])):
        for cname, cheap, extra in (('full recompute (W4A8 then W8A8 on adaptive chip)', PL['adapt_w4'], PL['adapt_w8']),
                                    ('partial-sum reuse (BP hi then BP lo)', PL['adapt_w4'], PL['adapt_w4'])):
            be = (ref - cheap) / extra
            res[(refname, cname)] = be
            lines.append('| %s | %.2f | %s | %.2f | %.2f | **%.2f** |' % (refname, ref, cname, cheap, extra, be))
    return lines, res


def gate_study_v21(tiles=200):
    """Gate-level toggles of v2.0 vs v2.1 cores (yosys generic netlists from synth/synth_v21.sh)."""
    syn = os.path.join(HERE, 'build', 'synth')
    old_tb = os.path.join(BUILD, 'tb_core_v20.v')
    root = os.path.dirname(os.path.dirname(HERE))
    with open(old_tb, 'w') as f:
        f.write(subprocess.run(['git', '-C', root, 'show', 'HEAD:sim/npu_v2/tb/tb_core.v'],
                               capture_output=True, text=True, check=True).stdout)
    simcells = None
    for cand in ('/usr/share/yosys/simcells.v', '/usr/local/share/yosys/simcells.v'):
        if os.path.exists(cand):
            simcells = cand
    try:
        dd = subprocess.run(['yosys-config', '--datdir'], capture_output=True, text=True).stdout.strip()
        if dd and os.path.exists(os.path.join(dd, 'simcells.v')):
            simcells = os.path.join(dd, 'simcells.v')
    except OSError:
        pass
    if simcells is None:
        print('(gate-level study skipped: simcells.v not found)')
        return []
    cores = [('v2.0 baseline (INT8-only)', 'v20_core_n4_baseline', True, 0, old_tb),
             ('v2.0 adaptive', 'v20_core_n4_adaptive', False, 0, old_tb),
             ('v2.1 baseline (pipe, no-reset dp)', 'v21_core_n4_baseline_p1r0', True, 1, None),
             ('v2.1 adaptive (pipe, no-reset dp)', 'v21_core_n4_adaptive_p1r0', False, 1, None)]
    wl = [('W8A8 zs on', dict(mode=0, zs=1), 1), ('W4A8 zs on', dict(mode=1, zs=1), 2),
          ('BP-hi (x16) zs on', dict(mode=1, zs=1, bp_hi=1), 2)]
    rows = []
    for sp in (0.0, 0.5):
        for cname, net, base, pipe, tb in cores:
            nf = os.path.join(syn, net + '.v')
            if not os.path.exists(nf):
                continue
            for wname, kw, macmul in wl:
                if base and wname != 'W8A8 zs on':
                    continue
                if tb is not None and 'BP' in wname:      # v2.0 core has no bp_hi port
                    continue
                d = os.path.join(BUILD, 'gl21_%02d_%s_%s' % (int(sp * 100), net, re.sub(r'\W+', '_', wname)))
                os.makedirs(d, exist_ok=True)
                kw2 = dict(kw)
                if base:
                    kw2['zs'] = 0
                GV.gen_core_workload(d, N, random.Random(7), sp_x=sp, tiles=tiles, baseline=base,
                                     chk_cnt=False, pipe=pipe, **kw2)
                tbf = tb or os.path.join(HERE, 'tb', 'tb_core.v')
                subprocess.run(['iverilog', '-g2005', '-DDUMP', '-DGATE', '-o', 'sim.vvp', '-s', 'tb_core', tbf,
                                nf, simcells], cwd=d, check=True, capture_output=True)
                txt = subprocess.run(['vvp', '-n', 'sim.vvp'], cwd=d, capture_output=True, text=True).stdout
                tot, _ = toggle.count(os.path.join(d, 'core.vcd'))
                os.remove(os.path.join(d, 'core.vcd'))
                rows.append(dict(sp=sp, core=cname, wl=wname, ok=' PASS' in txt, tog=tot,
                                 macs=tiles * N * N * macmul))
    return rows


def main21():
    os.makedirs(BUILD, exist_ok=True)
    L = []
    P = L.append
    P('# NPU v2.1 energy report (generated by energy.py --v21)\n')
    P('Per-op model constants (Horowitz ISSCC 2014 + stated assumptions, 45 nm, pJ): ' +
      ', '.join('%s=%.3f' % (k, v) for k, v in E.items()) + '\n')
    st = bp_study()
    P('## A. RTL-measured activity x per-op energy (one exit layer, K = 64)\n')
    P('| N | C | act. sp. | weights | configuration | cycles | SRAM rd | lane-ops | 4b MACs (BP) | '
      'E_sram | E_dp | E_acc | E_post | E_accram | E_ctrl | **E_total [pJ]** | vs W8A8 |')
    P('|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|')
    summ = []
    for r in st:
        ag = r['agg']
        E8 = ag['W8A8']['e']['total']
        for tag in ('W8A8', 'W4A8', 'BP cheap (EXIT)', 'BP escalated'):
            e, a = ag[tag]['e'], ag[tag]['a']
            P('| %d | %d | %d%% | %s | %s | %d | %d | %d | %s | %.1f | %.1f | %.1f | %.1f | %.1f | %.1f | **%.1f** | %.2fx |' % (
                r['N'], r['C'], r['sp'] * 100, r['wd'], tag, a['cycles'], a['wreads'] + a['xreads'],
                a['lane4'] + a['lane8'], '-' if not tag.startswith('BP') else str(2 * a['lane4']),
                e['sram'], e['datapath'], e['accum'], e['post'], e['accram'], e['ctrl'], e['total'],
                e['total'] / E8))
        rows, beo, ben = cascade_table(E8, ag['W4A8']['e']['total'], ag['BP cheap (EXIT)']['e']['total'],
                                       ag['BP escalated']['e']['total'])
        summ.append((r, rows, beo, ben))
    P('\n## B. Cascade energy vs escalation rate p (relative to static W8A8 on the same RTL)\n')
    P('old = E_W4A8 + p*E_W8A8 (separate INT4 model, full recompute, 1.5x weight storage); '
      'new = E_BPcheap + p*(E_BPesc - E_BPcheap) (partial-sum reuse, 1.0x storage)\n')
    P('| N | C | sp | weights | p=0 old/new | p=0.3 | p=0.5 | p=0.7 | p=1.0 | **p\\* old** | **p\\* new** |')
    P('|---|---|---|---|---|---|---|---|---|---|---|')
    for r, rows, beo, ben in summ:
        d = {p: (o, n) for p, o, n in rows}
        P('| %d | %d | %d%% | %s | %.2f / %.2f | %.2f / %.2f | %.2f / %.2f | %.2f / %.2f | %.2f / %.2f | **%.2f** | **%.2f** |' % (
            r['N'], r['C'], r['sp'] * 100, r['wd'], *d[0.0], *d[0.3], *d[0.5], *d[0.7], *d[1.0], beo, ben))
    P('\n## C. Post-layout SKY130 per-MAC numbers (asic/README.md s.5; WHOLE-CHIP TT slice, 50 MHz, tt, 0 % sparsity)\n')
    pl, plres = postlayout_table()
    L.extend(pl)
    rows = gate_study_v21()
    if rows:
        P('\n## D. Gate-level toggles per MAC (yosys generic netlists, N=4, unit-delay, clock tree excluded)\n')
        P('| act. sp. | core | workload | gate-sim | toggles | MACs | toggles/MAC | vs v2.0 baseline W8A8 |')
        P('|---|---|---|---|---|---|---|---|')
        ref = {x['sp']: x['tog'] / x['macs'] for x in rows if x['core'].startswith('v2.0 baseline')}
        for x in rows:
            t = x['tog'] / x['macs']
            P('| %d%% | %s | %s | %s | %d | %d | %.1f | %.2fx |' % (x['sp'] * 100, x['core'], x['wl'],
              'PASS' if x['ok'] else 'FAIL', x['tog'], x['macs'], t, t / ref[x['sp']]))
    txt = '\n'.join(L) + '\n'
    with open(os.path.join(HERE, 'build', 'energy_v21_report.md'), 'w') as f:
        f.write(txt)
    print(txt)
    return st, summ, plres, rows


def main():
    res = run_rtl_workloads()
    print('## System-level energy per inference (K=64 inputs, 8 classes, N=4), pJ')
    print('| act. sparsity | configuration | cycles | SRAM rd+wr | lane-ops issued | lane-ops gated | '
          'E_sram | E_datapath | E_acc+wreg | E_post | E_ctrl | **E_total** | vs W8A8 dense |')
    print('|---|---|---|---|---|---|---|---|---|---|---|---|---|')
    summary = {}
    for sp, per in res.items():
        ref = energy_of(per['W8A8 dense (no zero-skip)'])['total']
        for name, a in per.items():
            e = energy_of(a)
            summary[(sp, name)] = e['total']
            print('| %d%% | %s | %d | %d | %d | %d | %.1f | %.1f | %.1f | %.1f | %.1f | **%.1f** | %.2fx |' % (
                sp * 100, name, a['cycles'], a['wreads'] + a['xreads'] + KT, a['macs'], a['gzero'] + a['grow'],
                e['sram'], e['datapath'], e['accum'], e['post'], e['ctrl'], e['total'], e['total'] / ref))
    print()
    print('## SRAM-energy sensitivity (total pJ at 50% sparsity)')
    print('| configuration | SRAM 1.0 pJ/access | 2.0 pJ (default) | 4.0 pJ |')
    print('|---|---|---|---|')
    for name, a in res[0.5].items():
        print('| %s | %.1f | %.1f | %.1f |' % (name, energy_of(a, 1.0)['total'], energy_of(a, 2.0)['total'],
                                            energy_of(a, 4.0)['total']))
    print()
    # cascade: cheap W4A8 pass for 8 classes then W8A8 (2 passes) with prob p
    print('## Confidence-gated cascade (expected energy per inference, 50% sparsity)')
    ecs = summary[(0.5, 'W4A8 + zero-skip')]
    efull = summary[(0.5, 'W8A8 + zero-skip')]
    edense = summary[(0.5, 'W8A8 dense (no zero-skip)')]
    print('| escalation rate p | E = E_W4A8 + p*E_W8A8 (pJ) | vs always-W8A8+zs | vs W8A8 dense |')
    print('|---|---|---|---|')
    for p in (0.0, 0.1, 0.2, 0.3, 0.5, 1.0):
        e = ecs + p * efull
        print('| %.1f | %.1f | %.2fx | %.2fx |' % (p, e, e / efull, e / edense))
    print('break-even escalation rate p* = 1 - E_W4A8/E_W8A8 = %.2f' % (1 - ecs / efull))
    print()
    print('## Gate-level switching activity (yosys generic netlist, N=4, 300 tiles, Icarus + simcells)')
    print('| act. sparsity | core configuration | gate-sim | net toggles | useful MACs | toggles / MAC | '
          'vs baseline (same sparsity, per MAC) |')
    print('|---|---|---|---|---|---|---|')
    rows = vcd_study()
    ref = {r['sp']: r['total'] / r['macs_useful'] for r in rows if r['name'].startswith('baseline')}
    for r in rows:
        tpm = r['total'] / r['macs_useful']
        print('| %d%% | %s | %s | %d | %d | %.1f | %.2fx |' % (
            r['sp'] * 100, r['name'], 'PASS' if r['ok'] else 'FAIL', r['total'], r['macs_useful'], tpm,
            tpm / ref[r['sp']]))
    print()
    print('Energy constants used (pJ):', {k: round(v, 4) for k, v in E.items()})


if __name__ == '__main__':
    if '--gate21' in sys.argv:
        for x in gate_study_v21():
            print(x)
    elif '--v21' in sys.argv:
        main21()
    else:
        main()
