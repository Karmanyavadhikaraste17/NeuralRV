#!/usr/bin/env python3
"""Run LibreLane on one asic/ variant, keeping the run outside the repo.

usage: run_flow.py <variant> [--to STEP] [--tag TAG] [-- extra librelane args]
  variants are asic/flow/<variant>.json (overrides merged onto src/config.json)
  env: PDK_ROOT, NRV_RUNS (default $ASIC_TOOLS/runs)
"""
import json, os, subprocess, sys

here = os.path.dirname(os.path.abspath(__file__))
asic = os.path.dirname(here)
variant = sys.argv[1]
args = sys.argv[2:]
base = json.load(open(os.path.join(asic, "src", "config.json")))
over = json.load(open(os.path.join(asic, "flow", variant + ".json")))
pdk = over.pop("_PDK", "sky130A")
scl = over.pop("_SCL", "sky130_fd_sc_hd")
cfg = {k: v for k, v in base.items() if k != "//"}
cfg.update({k: v for k, v in over.items() if k != "//"})
cfg["VERILOG_FILES"] = [os.path.join(asic, "src", f.replace("dir::", "")) for f in cfg["VERILOG_FILES"]]
runs = os.environ.get("NRV_RUNS", os.path.join(os.environ.get("ASIC_TOOLS", "/tmp"), "runs"))
d = os.path.join(runs, variant)
os.makedirs(d, exist_ok=True)
json.dump(cfg, open(os.path.join(d, "config.json"), "w"), indent=2)
cmd = ["librelane", "--manual-pdk", "--pdk-root", os.environ["PDK_ROOT"], "--pdk", pdk,
       "--scl", scl, "--overwrite"]
if "--tag" not in args:
    cmd += ["--run-tag", "run"]
else:
    i = args.index("--tag"); cmd += ["--run-tag", args[i + 1]]; del args[i:i + 2]
if "--to" in args:
    i = args.index("--to"); cmd += ["-T", args[i + 1]]; del args[i:i + 2]
args = [a for a in args if a != "--"]
cmd += args + [os.path.join(d, "config.json")]
print(" ".join(cmd), flush=True)
sys.exit(subprocess.call(cmd))
