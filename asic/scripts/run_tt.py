#!/usr/bin/env python3
"""Harden asic/tt_submission the way the Tiny Tapeout GDS action does, outside the repo.

Reproduces tt-support-tools `create_user_config` + `create_merged_config`:
user config (DESIGN_NAME, VERILOG_FILES from info.yaml, DIE_AREA of the tile size,
FP_DEF_TEMPLATE tt_block_<tiles>_pg.def, VDD/GND pins, RT_MAX_LAYER met4) overrides
tt_submission/src/config.json. `dir::` paths are made absolute.

usage: run_tt.py <tag> [--period NS] [--to STEP] [--def PATH] [-- extra librelane args]
  env: PDK_ROOT, ASIC_TOOLS (DEF default: $ASIC_TOOLS/tt/tt_block_8x2_pg.def,
       from github.com/TinyTapeout/tt-support-tools tech/sky130A/def/)
"""
import json, os, re, subprocess, sys

TILE_SIZES = {"8x2": [0, 0, 1378.16, 225.76], "6x2": [0, 0, 1030.40, 225.76],
              "4x2": [0, 0, 682.64, 225.76], "8x4": [0, 0, 1378.16, 511.36]}

here = os.path.dirname(os.path.abspath(__file__))
sub = os.path.join(os.path.dirname(here), "tt_submission")
src = os.path.join(sub, "src")
tag, args = sys.argv[1], sys.argv[2:]


def opt(name, default=None):
    if name in args:
        i = args.index(name); v = args[i + 1]; del args[i:i + 2]; return v
    return default


period = opt("--period")
to = opt("--to")
tools = os.environ.get("ASIC_TOOLS", "/tmp")
info = open(os.path.join(sub, "info.yaml")).read()
tiles = re.search(r'^\s*tiles:\s*"([^"]+)"', info, re.M).group(1)
top = re.search(r'^\s*top_module:\s*"([^"]+)"', info, re.M).group(1)
files = re.findall(r'^\s*-\s*"([^"]+\.s?v)"', info, re.M)
deff = opt("--def", os.path.join(tools, "tt", f"tt_block_{tiles}_pg.def"))

cfg = json.load(open(os.path.join(src, "config.json")))   # duplicate "//" keys collapse
cfg.pop("//", None)
cfg.update({"DESIGN_NAME": top, "VERILOG_FILES": [os.path.join(src, f) for f in files],
            "DIE_AREA": TILE_SIZES[tiles], "FP_DEF_TEMPLATE": deff,
            "VDD_PIN": "VPWR", "GND_PIN": "VGND", "RT_MAX_LAYER": "met4"})
for k, v in list(cfg.items()):
    if isinstance(v, str) and v.startswith("dir::"):
        cfg[k] = os.path.join(src, v[5:])
if period:
    cfg["CLOCK_PERIOD"] = float(period)
runs = os.environ.get("NRV_RUNS", os.path.join(tools, "runs"))
d = os.path.join(runs, tag)
os.makedirs(d, exist_ok=True)
json.dump(cfg, open(os.path.join(d, "config.json"), "w"), indent=2)
cmd = ["librelane", "--manual-pdk", "--pdk-root", os.environ["PDK_ROOT"], "--pdk", "sky130A",
       "--scl", "sky130_fd_sc_hd", "--run-tag", "run", "--overwrite"]
if to:
    cmd += ["-T", to]
cmd += [a for a in args if a != "--"] + [os.path.join(d, "config.json")]
print(" ".join(cmd), flush=True)
sys.exit(subprocess.call(cmd))
