#!/usr/bin/env python3
"""Copy the small sign-off reports of a LibreLane run into asic/results/<variant>/
and print a summary (area, utilisation, timing per corner, power, DRC/LVS).

usage: collect.py <run dir> <variant>
"""
import glob, json, os, shutil, sys

run, variant = sys.argv[1], sys.argv[2]
asic = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
out = os.path.join(asic, "results", variant)
os.makedirs(out, exist_ok=True)
m = json.load(open(os.path.join(run, "final", "metrics.json")))
json.dump(m, open(os.path.join(out, "metrics.json"), "w"), indent=1, sort_keys=True)
shutil.copy(os.path.join(run, "resolved.json"), os.path.join(out, "resolved_config.json"))

# small reports: synthesis stat, final STA summaries, power, manufacturability
copies = [("*-yosys-synthesis/reports/stat.rpt", "synth_stat.rpt"),
          ("*-checker-*manufacturability*/*.rpt", None),
          ("*-misc-reportmanufacturability/manufacturability.rpt", "manufacturability.rpt")]
for pat, name in copies:
    for f in sorted(glob.glob(os.path.join(run, pat)))[-1:]:
        shutil.copy(f, os.path.join(out, name or os.path.basename(f)))
sta = sorted(glob.glob(os.path.join(run, "*-openroad-stapostpnr")))
if sta:
    d = sta[-1]
    for f in ["summary.rpt"]:
        if os.path.exists(os.path.join(d, f)):
            shutil.copy(os.path.join(d, f), os.path.join(out, "sta_postpnr_summary.rpt"))
    for corner in ["nom_tt_025C_1v80", "nom_ss_100C_1v60", "nom_ff_n40C_1v95", "max_ss_100C_1v60"]:
        cd = os.path.join(d, corner)
        if os.path.isdir(cd):
            for f in ["power.rpt", "wns.max.rpt", "ws.max.rpt", "ws.min.rpt", "skew.max.rpt"]:
                if os.path.exists(os.path.join(cd, f)):
                    shutil.copy(os.path.join(cd, f), os.path.join(out, f"{corner}.{f}"))
            mx = os.path.join(cd, "max.rpt")
            if os.path.exists(mx):        # first (worst) setup path only
                txt = open(mx).read()
                parts = txt.split("Startpoint:")
                if len(parts) > 1:
                    open(os.path.join(out, f"{corner}.worst_setup_path.rpt"), "w").write(
                        "Startpoint:" + parts[1][:20000])


def g(k, d=None):
    return m.get(k, d)


keys = ["design__instance__count__stdcell", "design__instance__area__stdcell",
        "design__instance__count", "design__instance__area",
        "design__core__area", "design__die__area", "design__instance__utilization",
        "design__instance__utilization__stdcell",
        "power__total", "power__internal__total", "power__switching__total", "power__leakage__total",
        "route__wirelength", "route__drc_errors", "magic__drc_error__count",
        "klayout__drc_error__count", "design__lvs_error__count", "antenna__violating__nets__count",
        "antenna__violating__pins__count", "design__max_slew_violation__count",
        "design__max_cap_violation__count", "design__max_fanout_violation__count",
        "clock__skew__worst_setup", "clock__skew__worst_hold"]
summ = {k: g(k) for k in keys}
for k, v in m.items():
    if k.startswith(("timing__setup__ws__corner", "timing__hold__ws__corner",
                     "timing__setup__wns__corner", "timing__setup_vio__count__corner",
                     "timing__hold_vio__count__corner")):
        summ[k] = v
json.dump(summ, open(os.path.join(out, "summary.json"), "w"), indent=1, sort_keys=True)
for k in sorted(summ):
    print(f"{k:60s} {summ[k]}")
