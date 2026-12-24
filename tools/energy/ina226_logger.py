#!/usr/bin/env python3
"""
ina226_logger.py - host side of the INA226 energy measurement (docs/ENERGY_METHOD.md, level 2).

Reads the CSV that sdk/examples/power_monitor streams over the UART (or a saved log,
including simulator logs with "[UART] " prefixes), and computes:
  * average power while idle (phase 0) and while running an inference (phase 1)
  * energy per inference with active-minus-idle subtraction:
        E_i = (mean P during event i - P_idle) * (t_end_i - t_start_i)
    and the gross energy  P_active * t_inf  (what the battery pays during the inference)
  * 95 % confidence intervals (Student t over the per-event estimates; normal
    approximation for the idle mean)

    python tools/energy/ina226_logger.py --port COM5 --out run1.csv        live (pip install pyserial)
    python tools/energy/ina226_logger.py --file run1.csv [--json out.json] offline
    python tools/energy/ina226_logger.py --selftest                         synthetic check

Sample handling: every INA226 reading averages the previous conversion window, so the
first --settle samples after each phase change are discarded (default 1; 2 for the external meter, which does
not run in step with the conversions).
Input lines (see power_monitor/main.c):
  NRVPWR,v1,clk_hz=..,shunt_mohm=..,sample_us=..,mode=..
  S,t_us,phase,bus_mV,shunt_uV,current_uA,power_uW
  E,n,t_start_us,t_end_us,cycles
  END,samples,events,...
"""
import argparse
import json
import math
import random
import sys

# two-sided 95 % Student t quantiles, df = 1..30
T95 = [12.706, 4.303, 3.182, 2.776, 2.571, 2.447, 2.365, 2.306, 2.262, 2.228, 2.201, 2.179, 2.160,
       2.145, 2.131, 2.120, 2.110, 2.101, 2.093, 2.086, 2.080, 2.074, 2.069, 2.064, 2.060, 2.056,
       2.052, 2.048, 2.045, 2.042]


def t95(df):
    return T95[df - 1] if 1 <= df <= 30 else 1.96


def mean_ci(v):
    n = len(v)
    if n == 0:
        return float("nan"), float("nan")
    m = sum(v) / n
    if n < 2:
        return m, float("nan")
    s = math.sqrt(sum((x - m) ** 2 for x in v) / (n - 1))
    return m, t95(n - 1) * s / math.sqrt(n)


def parse(lines):
    hdr, S, E = {}, [], []
    for raw in lines:
        line = raw.strip()
        if "[UART] " in line:
            line = line.split("[UART] ", 1)[1]
        p = line.split(",")
        if p[0] == "NRVPWR" and len(p) > 2:
            hdr = dict(x.split("=", 1) for x in p[2:] if "=" in x)
        elif p[0] == "S" and len(p) >= 7:
            S.append(dict(t=int(p[1]), phase=int(p[2]), bus_mv=int(p[3]), shunt_uv=int(p[4]),
                          i_ua=int(p[5]), p_uw=int(p[6])))
        elif p[0] == "E" and len(p) >= 4:
            E.append(dict(n=int(p[1]), t0=int(p[2]), t1=int(p[3]), cyc=int(p[4]) if len(p) > 4 else 0))
    return hdr, S, E


def analyse(hdr, S, E, settle=1):
    keep = []
    run = 0
    for i, s in enumerate(S):
        run = run + 1 if i and S[i - 1]["phase"] == s["phase"] else 1
        if run > settle:
            keep.append(s)
    idle = [s["p_uw"] for s in keep if s["phase"] == 0]
    act = [s["p_uw"] for s in keep if s["phase"] == 1]
    p_idle, ci_idle = mean_ci(idle)
    p_act, ci_act = mean_ci(act)
    per_net, per_gross, durs = [], [], []
    for e in E:
        ps = [s["p_uw"] for s in keep if s["phase"] == 1 and e["t0"] <= s["t"] <= e["t1"] + int(hdr.get("sample_us", 1100))]
        if not ps:
            continue
        dur = (e["t1"] - e["t0"]) * 1e-6
        pm = sum(ps) / len(ps)
        per_net.append((pm - p_idle) * dur)        # uW * s = uJ
        per_gross.append(pm * dur)
        durs.append(dur)
    e_net, ci_net = mean_ci(per_net)
    e_gross, ci_gross = mean_ci(per_gross)
    return dict(samples=len(S), used=len(keep), idle_samples=len(idle), active_samples=len(act),
                events=len(E), events_used=len(per_net),
                p_idle_mw=p_idle / 1e3, p_idle_ci95_mw=ci_idle / 1e3,
                p_active_mw=p_act / 1e3, p_active_ci95_mw=ci_act / 1e3,
                t_inference_ms=(sum(durs) / len(durs) * 1e3) if durs else float("nan"),
                e_inference_net_uj=e_net, e_inference_net_ci95_uj=ci_net,
                e_inference_gross_uj=e_gross, e_inference_gross_ci95_uj=ci_gross,
                header=hdr)


def report(r):
    print(f"samples {r['samples']} (used {r['used']}: idle {r['idle_samples']}, active {r['active_samples']}), "
          f"events {r['events_used']}/{r['events']}")
    print(f"P_idle   = {r['p_idle_mw']:.3f} +- {r['p_idle_ci95_mw']:.3f} mW (95 % CI)")
    print(f"P_active = {r['p_active_mw']:.3f} +- {r['p_active_ci95_mw']:.3f} mW")
    print(f"t_inf    = {r['t_inference_ms']:.3f} ms")
    print(f"E/inference (active - idle) = {r['e_inference_net_uj']:.1f} +- {r['e_inference_net_ci95_uj']:.1f} uJ")
    print(f"E/inference (gross)         = {r['e_inference_gross_uj']:.1f} +- {r['e_inference_gross_ci95_uj']:.1f} uJ")


def synthetic(seed=1):
    """Known answer: idle 50 mW, active 80 mW, 20 ms inferences -> net 600 uJ."""
    rnd = random.Random(seed)
    lines = ["NRVPWR,v1,clk_hz=25000000,shunt_mohm=100,sample_us=1000,mode=1"]
    t = 0
    for e in range(10):
        for _ in range(20):
            t += 1000
            lines.append(f"S,{t},0,3300,0,0,{int(50000 + rnd.gauss(0, 300))}")
        t0 = t
        for _ in range(20):
            t += 1000
            lines.append(f"S,{t},1,3300,0,0,{int(80000 + rnd.gauss(0, 300))}")
        lines.append(f"E,{e},{t0},{t0 + 20000},500000")
    return lines


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--port")
    ap.add_argument("--baud", type=int, default=115200)
    ap.add_argument("--file")
    ap.add_argument("--out", help="save the raw CSV lines (live mode)")
    ap.add_argument("--json", help="write the result as JSON")
    ap.add_argument("--settle", type=int, default=None, help="samples dropped after a phase change (default 1; 2 for the external meter)")
    ap.add_argument("--reps", type=int, default=1, help="jobs per marked event (energy_bench REPS)")
    ap.add_argument("--selftest", action="store_true")
    a = ap.parse_args(argv)
    if a.selftest:
        r = analyse(*parse(synthetic()), settle=1)
        report(r)
        ok = abs(r["e_inference_net_uj"] - 600) < 10 and abs(r["p_idle_mw"] - 50) < 0.5
        print("SELFTEST", "PASSED" if ok else "FAILED")
        return 0 if ok else 1
    if a.port:
        import serial  # type: ignore
        lines = []
        with serial.Serial(a.port, a.baud, timeout=60) as sp:
            while True:
                ln = sp.readline().decode(errors="replace")
                if not ln:
                    if not lines:
                        continue                        # nothing yet: the board is still being programmed
                    break
                lines.append(ln.rstrip())
                print(ln.rstrip())
                if ln.startswith("END"):
                    break
        if a.out:
            open(a.out, "w").write("\n".join(lines) + "\n")
    elif a.file:
        lines = open(a.file, errors="replace").read().splitlines()
    else:
        ap.error("--port, --file or --selftest")
    hdr, S, E = parse(lines)
    settle = a.settle if a.settle is not None else 2 if hdr.get("mode") == "ext" else 1
    r = analyse(hdr, S, E, settle=settle)
    report(r)
    if a.reps > 1:
        r["reps"] = a.reps
        r["e_job_net_uj"] = r["e_inference_net_uj"] / a.reps
        print(f"E/job (active - idle)       = {r['e_job_net_uj']:.1f} +- {r['e_inference_net_ci95_uj'] / a.reps:.1f} uJ "
              f"({a.reps} jobs per event)")
        r["e_job_gross_uj"] = r["e_inference_gross_uj"] / a.reps
        print(f"E/job (gross)               = {r['e_job_gross_uj']:.1f} uJ")
    if a.json:
        json.dump(r, open(a.json, "w"), indent=1)
    return 0


if __name__ == "__main__":
    sys.exit(main())
