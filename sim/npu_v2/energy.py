#!/usr/bin/env python3
"""
Activity-based energy ESTIMATE for the NPU v2 adaptive VMM.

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
    main()
