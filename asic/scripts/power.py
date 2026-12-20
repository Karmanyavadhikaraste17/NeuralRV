#!/usr/bin/env python3
"""
Post-layout power / energy-per-MAC for a hardened tt_um_neuralrv_vmm run.

For every workload:
  1. gate-level simulation (iverilog, sky130_fd_sc_hd functional models,
     unit delay) of the FINAL post-layout netlist with test/tb_power.v; the VCD
     covers only the measurement window;
  2. OpenROAD/OpenSTA: final ODB + nominal-corner SPEF (post-route RC) +
     tt_025C_1v80 liberty + read_vcd -> report_power;
  3. activity counters of the window from the golden model (nrv_golden.TTModel,
     same PRNG as the chip) -> MACs -> pJ/MAC.
Also a vectorless report_power (OpenSTA default: 10 % input activity,
propagated) for comparison.

usage: power.py <librelane run dir> <variant: adaptive|baseline> <out.json>
       [--period ns] [--count n] [--quick] [--only-bp]
       [--state <state_out.json>]   use the views of an intermediate step (e.g. after
                                    global routing) and placement-estimated wire RC
                                    (estimate_parasitics -placement) instead of the
                                    final netlist + post-route SPEF
"""
import json, os, random, re, subprocess, sys, glob

HERE = os.path.dirname(os.path.abspath(__file__))
ASIC = os.path.dirname(HERE)
sys.path.insert(0, os.path.join(ASIC, "test"))
from nrv_golden import TTModel, pack_w4, bp_split, PH_HI, PH_LO  # noqa: E402

PDK = os.environ["PDK_ROOT"]
LIB = f"{PDK}/sky130A/libs.ref/sky130_fd_sc_hd/lib/sky130_fd_sc_hd__tt_025C_1v80.lib"
N = 4


def sh(cmd, **kw):
    r = subprocess.run(cmd, shell=True, capture_output=True, text=True, **kw)
    if r.returncode:
        print(r.stdout[-3000:], r.stderr[-3000:])
        raise SystemExit(f"failed: {cmd}")
    return r.stdout


def weights(rng, mode, wsp=0.0):
    rows = []
    for _ in range(N):
        if mode:
            b = [pack_w4(0 if rng.random() < wsp else rng.choice([v for v in range(-8, 8) if v]),
                         0 if rng.random() < wsp else rng.choice([v for v in range(-8, 8) if v]))
                 for _ in range(N)]
        else:
            b = [0 if rng.random() < wsp else rng.choice([v for v in range(256) if v]) for _ in range(N)]
        rows.append(b)
    return rows


def bp_weights(rng, wsp=0.0):
    """INT8 weights in [-119, 119] for 2N channels x N inputs -> (hi rows, lo rows)
    packed like CONTRACTS s.5 (row r = channels 2r / 2r+1)."""
    W = [[0 if rng.random() < wsp else rng.choice([v for v in range(-119, 120) if v])
          for _ in range(N)] for _ in range(2 * N)]
    hi = [[pack_w4(bp_split(W[2 * r][j])[0], bp_split(W[2 * r + 1][j])[0]) for j in range(N)]
          for r in range(N)]
    lo = [[pack_w4(bp_split(W[2 * r][j])[1], bp_split(W[2 * r + 1][j])[1]) for j in range(N)]
          for r in range(N)]
    return hi, lo


def parse_power(txt):
    out = {}
    for line in txt.splitlines():
        m = re.match(r"^(Sequential|Combinational|Clock|Macro|Pad|Total)\s+([-0-9.eE+]+)\s+([-0-9.eE+]+)\s+([-0-9.eE+]+)\s+([-0-9.eE+]+)", line.strip())
        if m:
            out[m.group(1).lower()] = dict(internal=float(m.group(2)), switching=float(m.group(3)),
                                           leakage=float(m.group(4)), total=float(m.group(5)))
    return out


def main():
    run, variant, outp = sys.argv[1], sys.argv[2], sys.argv[3]
    args = sys.argv[4:]
    period = float(args[args.index("--period") + 1]) if "--period" in args else 20.0
    count = int(args[args.index("--count") + 1]) if "--count" in args else 2000
    adaptive = variant == "adaptive"
    state = args[args.index("--state") + 1] if "--state" in args else None
    if state:
        st = json.load(open(state))
        nl, odb, sdc, spef = st["nl"], st["odb"], st["sdc"], None
    else:
        final = os.path.join(run, "final")
        nl = glob.glob(f"{final}/nl/*.nl.v")[0]
        odb = glob.glob(f"{final}/odb/*.odb")[0]
        spef = glob.glob(f"{final}/spef/nom/*.spef")[0]
        sdc = glob.glob(f"{final}/sdc/*.sdc")[0]
    work = os.path.join(run, "power" + ("_est" if state else ""))
    os.makedirs(work, exist_ok=True)

    # ---- gate-level simulation model -------------------------------------
    simv = os.path.join(work, "gl_sim")
    sh(f"iverilog -g2012 -DFUNCTIONAL -DUNIT_DELAY=#1 -DPERIOD_NS={period:g} -o {simv} "
       f"{PDK}/sky130A/libs.ref/sky130_fd_sc_hd/verilog/primitives.v "
       f"{PDK}/sky130A/libs.ref/sky130_fd_sc_hd/verilog/sky130_fd_sc_hd.v "
       f"{nl} {ASIC}/test/tb_power.v")

    if adaptive:
        cases = [
            ("idle", dict(work="idle", mode=0, zs=0, spars=0)),
            ("W8A8 dense, zero-skip off", dict(work="bench", mode=0, zs=0, spars=0)),
            ("W8A8 + zero-skip, 0% act. sparsity", dict(work="bench", mode=0, zs=1, spars=0)),
            ("W8A8 + zero-skip, 50% act. sparsity", dict(work="bench", mode=0, zs=1, spars=128)),
            ("W8A8 + zero-skip, 80% act. sparsity", dict(work="bench", mode=0, zs=1, spars=205)),
            ("W4A8 + zero-skip, 0% act. sparsity", dict(work="bench", mode=1, zs=1, spars=0)),
            ("W4A8 + zero-skip, 50% act. sparsity", dict(work="bench", mode=1, zs=1, spars=128)),
            ("W4A8 + zero-skip, 80% act. sparsity", dict(work="bench", mode=1, zs=1, spars=205)),
            ("W8A8 half width (row_en=0x3), zero-skip, 0%", dict(work="bench", mode=0, zs=1, spars=0, rowen=3)),
            ("W8A8 50% act. sparsity, zero-skip off", dict(work="bench", mode=0, zs=0, spars=128)),
            ("W8A8 80% act. sparsity, zero-skip off", dict(work="bench", mode=0, zs=0, spars=205)),
            ("byte-serial job K=64 + POST (MCU-driven)", dict(work="job", mode=0, zs=1, spars=0)),
            ("BP cheap pass (hi plane x16), zero-skip, 0%", dict(work="bench", mode=0, zs=1, spars=0, bp=1, wseed=7)),
            ("BP escalation lo pass (on kept sums), zero-skip, 0%", dict(work="bench", mode=0, zs=1, spars=0, bp=2, wseed=7)),
            ("BP cheap pass (hi plane x16), zero-skip, 50%", dict(work="bench", mode=0, zs=1, spars=128, bp=1, wseed=8)),
            ("BP escalation lo pass (on kept sums), zero-skip, 50%", dict(work="bench", mode=0, zs=1, spars=128, bp=2, wseed=8)),
        ]
        if "--only-bp" in args:
            cases = [cases[0]] + [c for c in cases if c[1].get("bp")]
    else:
        cases = [
            ("idle", dict(work="idle", mode=0, zs=0, spars=0)),
            ("W8A8 dense (baseline), 0% act. sparsity", dict(work="bench", mode=0, zs=0, spars=0)),
            ("W8A8 (baseline), 50% act. sparsity", dict(work="bench", mode=0, zs=0, spars=128)),
            ("W8A8 (baseline), 80% act. sparsity", dict(work="bench", mode=0, zs=0, spars=205)),
            ("byte-serial job K=64 + POST (MCU-driven)", dict(work="job", mode=0, zs=1, spars=0)),
        ]
    if "--quick" in args:
        cases = cases[:2]

    results = []
    if spef:
        rc = f"read_spef {spef}\n"
    else:   # sky130A LibreLane layer RC values (nom) + placement estimate
        rc = ("set_wire_rc -signal -layer met2\nset_wire_rc -clock -layer met3\n"
              "estimate_parasitics -placement\n")
    tcl_common = (f"read_db {odb}\nread_liberty {LIB}\nread_sdc {sdc}\n" + rc)
    # vectorless
    vtcl = os.path.join(work, "vectorless.tcl")
    open(vtcl, "w").write(tcl_common + "report_power -digits 5\nexit\n")
    vec = parse_power(sh(f"openroad -no_splash -exit {vtcl}"))

    for i, (name, c) in enumerate(cases):
        rng = random.Random(1000 + i)
        mode, zs, spars = c["mode"], c["zs"], c["spars"]
        rowen = c.get("rowen", 15)
        seed = rng.randint(1, 2**32 - 1)
        bp = c.get("bp", 0)
        if bp:
            wr = random.Random(c["wseed"])
            hi, lo = bp_weights(wr)
            seed = wr.randint(1, 2**31 - 1)      # same seed for the hi and lo pass of a layer
            w = hi if bp == 1 else lo
        else:
            w = weights(rng, mode if adaptive else 0)
        wfile = os.path.join(work, f"w{i}.hex")
        with open(wfile, "w") as f:
            for row in (hi if bp else w):
                f.write("%08x\n" % int.from_bytes(bytes(row), "little"))
        wfile2 = os.path.join(work, f"w{i}_lo.hex")
        with open(wfile2, "w") as f:
            for row in (lo if bp else w):
                f.write("%08x\n" % int.from_bytes(bytes(row), "little"))
        vcd = os.path.join(work, f"case{i}.vcd")
        cyc = count
        o = sh(f"vvp -n {simv} +work={c['work']} +mode={mode} +zs={zs} +spars={spars} "
               f"+rowen={rowen} +seed={seed} +count={cyc} +kt=16 +bp={bp} +wfile={wfile} "
               f"+wfile2={wfile2} +vcd={vcd}")
        m = re.search(r"WINDOW .* t0=(\d+) t1=(\d+) ns cycles=(\d+)", o)
        t0, t1, ncyc = int(m.group(1)), int(m.group(2)), int(m.group(3))
        # activity of the window from the golden model
        mdl = TTModel(N=N, adaptive=adaptive)
        mdl.set_mode(mode); mdl.zs = zs; mdl.row_en = rowen; mdl.spars = spars; mdl.prng = seed
        mdl.w = w
        if bp:
            mdl.phase = PH_HI if bp == 1 else PH_LO
        dense = issued = 0
        if c["work"] == "bench":
            mdl.bench(cyc)
            active_rows = bin(rowen if adaptive else 15).count("1")
            dense = cyc * active_rows * N * (2 if ((mode or bp) and adaptive) else 1)
            issued = mdl.cnt["lops"] if adaptive else cyc * N * N
        elif c["work"] == "job":
            dense = 16 * N * N
            issued = dense
        ptcl = os.path.join(work, f"case{i}.tcl")
        open(ptcl, "w").write(tcl_common +
                              f"read_vcd -scope tb_power/dut {vcd}\nreport_activity_annotation\nreport_power -digits 5\nexit\n")
        ptxt = sh(f"openroad -no_splash -exit {ptcl}")
        pw = parse_power(ptxt)
        ua = re.search(r"unannotated\s+(\d+)", ptxt)
        va = re.search(r"vcd\s+(\d+)", ptxt)
        unannot = int(ua.group(1)) if ua else -1
        tot = pw["total"]["total"]
        T = (t1 - t0) * 1e-9
        e_win = tot * T
        r = dict(name=name, **{k: v for k, v in c.items() if k not in ("rowen", "bp")}, bp=bp, rowen=rowen, cycles=ncyc, window_s=T, power=pw,
                 vcd_annotated_pins=int(va.group(1)) if va else -1, unannotated_pins=unannot,
                 total_W=tot, energy_J=e_win, dense_macs=dense, lane_ops_issued=issued)
        results.append(r)
        os.remove(vcd)
        print(f"{name:48s} P={tot*1e3:8.4f} mW  cycles={ncyc}  MACs={dense}", flush=True)

    idle = results[0]["total_W"]
    for r in results:
        if r["dense_macs"]:
            r["pJ_per_MAC"] = r["energy_J"] / r["dense_macs"] * 1e12
            r["pJ_per_MAC_above_idle"] = (r["total_W"] - idle) * r["window_s"] / r["dense_macs"] * 1e12
    json.dump(dict(variant=variant, period_ns=period, liberty=os.path.basename(LIB),
                   spef=os.path.basename(spef) if spef else "none: estimate_parasitics -placement",
                  netlist=nl, vectorless=vec, cases=results),
              open(outp, "w"), indent=1)


if __name__ == "__main__":
    main()
