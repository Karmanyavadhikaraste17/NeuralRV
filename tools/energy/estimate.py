#!/usr/bin/env python3
"""
estimate.py - NeuralRV energy accountant (level 1 / level 3 of docs/ENERGY_METHOD.md).

Combines activity counted in simulation (PMU: CPU0 active / sleep / clock-gated cycles,
NPU clock-on cycles; NPU v2 counters: accelerator busy cycles) with per-component power
numbers from a YAML file and prints:
  * energy per window and per inference (uJ), split by component
  * duty-cycled average power vs window (event) rate

Activity input (one of):
  --from-log sim.log      the "ENERGY_CSV,..." line printed by sdk/examples/always_on_vibration
                          (also accepts the [UART] prefix of the simulator log)
  --active N --sleep N [--gated N] [--npu-on N] [--npu-busy N] [--windows N]
  [--inferences N --inf-cycles N]
Power input: --power tools/energy/power_fpga_de2115.yaml (or power_asic_sky130.yaml)

Model (all times = cycles / clk_hz):
  E_window = core_active*t_active + core_sleep*t_sleep + npu_on*t_npu_on
             + npu_busy_extra*t_npu_busy + (static + io + sensors)*(t_active + t_sleep)
  E_inference (compute only) = (core_active [+ npu_on]) * t_inf / inferences   (+ npu busy share)
  Duty cycling with one window every 1/r seconds (r <= 1/T_window):
  P_avg(r) = P_floor + r * (E_window - P_floor * T_window),
  P_floor  = core_sleep + static + io + sensors   (system parked in WFI between windows)
The numbers are only as good as the YAML: every ASSUMPTION there propagates here.
"""
import argparse
import re
import sys


def load_yaml(path):
    try:
        import yaml  # type: ignore
        with open(path) as f:
            return yaml.safe_load(f)
    except ImportError:              # minimal flat "key: value  # comment" parser
        d = {}
        for line in open(path):
            line = line.split("#", 1)[0].strip()
            if ":" in line:
                k, v = line.split(":", 1)
                v = v.strip().strip('"')
                try:
                    d[k.strip()] = float(v)
                except ValueError:
                    d[k.strip()] = v
        return d


def parse_log(path):
    for line in open(path, errors="replace"):
        line = line.replace("[UART] ", "").strip()
        if line.startswith("ENERGY_CSV"):
            kv = dict(x.split("=", 1) for x in line.split(",")[1:] if "=" in x)
            return {k: int(v) for k, v in kv.items()}
    sys.exit(f"no ENERGY_CSV line in {path}")


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--power", required=True, help="YAML with per-component power (mW)")
    ap.add_argument("--from-log")
    ap.add_argument("--active", type=int)
    ap.add_argument("--sleep", type=int)
    ap.add_argument("--gated", type=int, default=0)
    ap.add_argument("--npu-on", type=int, default=0)
    ap.add_argument("--npu-busy", type=int, default=0, help="accelerator busy cycles (NPU v2 CNT_SEQ_CYC)")
    ap.add_argument("--windows", type=int, default=1)
    ap.add_argument("--inferences", type=int)
    ap.add_argument("--inf-cycles", type=int, help="CPU cycles inside the model call(s), summed")
    ap.add_argument("--clk-hz", type=float, help="override clk_hz of the YAML (cycles were counted at this clock)")
    ap.add_argument("--rates", default="0.01,0.1,0.5,1,2", help="window rates (1/s) for the duty-cycle table")
    a = ap.parse_args(argv)

    P = load_yaml(a.power)
    if a.from_log:
        c = parse_log(a.from_log)
        act = dict(active=c["active"], sleep=c["sleep"], gated=c.get("gated", 0), npu_on=c.get("npu_on", 0),
                   npu_busy=c.get("npu_busy", 0), windows=c.get("windows", 1),
                   inferences=c.get("inferences", c.get("windows", 1)), inf_cycles=c.get("inf_cycles", 0))
    else:
        if a.active is None or a.sleep is None:
            ap.error("give --from-log or --active/--sleep")
        act = dict(active=a.active, sleep=a.sleep, gated=a.gated, npu_on=a.npu_on, npu_busy=a.npu_busy,
                   windows=a.windows, inferences=a.inferences if a.inferences is not None else a.windows,
                   inf_cycles=a.inf_cycles or 0)
    f = float(a.clk_hz or P["clk_hz"])
    g = lambda k: float(P.get(k, 0.0) or 0.0)     # noqa: E731
    always = g("static_mw") + g("io_mw") + g("sensors_mw")
    t_act, t_slp = act["active"] / f, act["sleep"] / f
    t_npu, t_busy = act["npu_on"] / f, act["npu_busy"] / f
    t_win_total = t_act + t_slp
    parts = {
        "CPU core active": g("core_active_mw") * t_act,
        "CPU core sleeping (WFI)": g("core_sleep_mw") * t_slp,
        "NPU clock on": g("npu_on_mw") * t_npu,
        "NPU busy (extra)": g("npu_busy_extra_mw") * t_busy,
        "static + I/O + sensors": always * t_win_total,
    }  # mW * s = mJ
    E = sum(parts.values())
    W = max(act["windows"], 1)
    print(f"platform : {P.get('platform', '?')}")
    print(f"source   : {P.get('source', '?')}")
    print(f"activity : {act['active']} active + {act['sleep']} sleep cycles ({act['gated']} clock-gated), "
          f"NPU on {act['npu_on']}, busy {act['npu_busy']}, {W} window(s), {act['inferences']} inference(s) "
          f"@ {f / 1e6:g} MHz -> {t_win_total * 1e3:.2f} ms, duty {100 * t_act / max(t_win_total, 1e-12):.1f} %")
    print("\nenergy per window (uJ):")
    for k, v in parts.items():
        print(f"  {k:<26} {1e3 * v / W:12.2f}   ({100 * v / E if E else 0:5.1f} %)")
    print(f"  {'TOTAL':<26} {1e3 * E / W:12.2f}")
    if act["inferences"] and act["inf_cycles"]:
        t_inf = act["inf_cycles"] / f / act["inferences"]
        e_inf_core = (g("core_active_mw") + (g("npu_on_mw") if act["npu_on"] else 0.0)) * t_inf
        e_inf_sys = e_inf_core + always * t_inf
        e_busy = g("npu_busy_extra_mw") * t_busy / act["inferences"]
        print(f"\nper inference: {act['inf_cycles'] // act['inferences']} cycles = {t_inf * 1e3:.2f} ms; "
              f"dynamic (core{' + NPU' if act['npu_on'] else ''}) {1e3 * (e_inf_core + e_busy):.1f} uJ, "
              f"incl. static/I-O/sensors {1e3 * (e_inf_sys + e_busy):.1f} uJ")
    floor = g("core_sleep_mw") + always
    T_win = t_win_total / W
    E_win = E / W
    print(f"\nduty-cycled average power (one window = {T_win * 1e3:.2f} ms, {1e3 * E_win:.1f} uJ; "
          f"floor between windows {floor:.2f} mW):")
    print("  windows/s   avg power [mW]   energy/day [J]")
    for r in [float(x) for x in a.rates.split(",")]:
        if r * T_win > 1.0:
            print(f"  {r:9.3g}   (exceeds 1/T_window = {1 / T_win:.2f}/s)")
            continue
        p = floor + r * (E_win - floor * T_win)
        print(f"  {r:9.3g}   {p:14.3f}   {p * 86.4:14.1f}")
    print(f"  max rate {1 / T_win:.2f}/s -> {E_win / T_win:.2f} mW (always busy)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
