#!/usr/bin/env python3
#
# run_bench.py -- one-shot: generate SoC -> build benchmark app against its headers
#                 -> Verilator build + run -> parse "RES," lines -> CSV + markdown.
#
#   python3 run_bench.py                       # default configs below
#   python3 run_bench.py --configs full+cfu    # just one
#
import os
import re
import sys
import csv
import argparse
import subprocess

HERE  = os.path.dirname(os.path.abspath(__file__))
APP   = os.path.join(HERE, "..", "sw", "nrv_bench")

CONFIGS = {
    # name           : nrv_sim.py args
    "full"          : ["--cpu-variant", "full", "--with-npu"],
    "full+cfu"      : ["--cpu-variant", "full+cfu", "--with-npu"],
    "full+cfu_comb" : ["--cpu-variant", "full+cfu", "--cfu-comb", "--with-npu"],
}


def sh(cmd, log, cwd=HERE):
    print("+", " ".join(cmd))
    with open(log, "w") as f:
        r = subprocess.run(cmd, cwd=cwd, stdout=f, stderr=subprocess.STDOUT)
    if r.returncode != 0:
        print(open(log).read()[-3000:])
        sys.exit(f"command failed: {' '.join(cmd)} (log {log})")


def run_config(name, build_root):
    out = os.path.join(build_root, name.replace("+", "_"))
    os.makedirs(out, exist_ok=True)
    args = CONFIGS[name] + ["--output-dir", out]
    # 1. generate headers + BIOS only
    sh([sys.executable, "nrv_sim.py"] + args + ["--no-compile-gateware", "--no-run"], os.path.join(out, "gen.log"))
    # 2. build the app against this SoC
    sh(["make", "-C", APP, f"BUILD_DIR={out}", "clean"], os.path.join(out, "clean.log"))
    sh(["make", "-C", APP, f"BUILD_DIR={out}"], os.path.join(out, "app.log"))
    binf = os.path.join(out, "nrv_bench.bin")
    subprocess.run(["cp", os.path.join(APP, "nrv_bench.bin"), binf], check=True)
    subprocess.run(["cp", os.path.join(APP, "nrv_bench.elf"), os.path.join(out, "nrv_bench.elf")], check=True)
    # 3. full Verilator build + run (sim exits via sim_finish CSR)
    sh([sys.executable, "nrv_sim.py"] + args + ["--ram-init", binf], os.path.join(out, "run.log"))
    rows = []
    for line in open(os.path.join(out, "run.log"), errors="replace"):
        m = re.match(r"RES,([^,]+),([^,]+),(\d+),(\d+),(\w+)", line.strip())
        if m:
            rows.append(dict(config=name, workload=m[1], method=m[2], cycles=int(m[3]),
                             instret=int(m[4]), check=m[5]))
    return rows


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--configs", nargs="*", default=list(CONFIGS))
    p.add_argument("--build-root", default=os.path.join(HERE, "build", "bench"))
    p.add_argument("--csv", default=os.path.join(HERE, "results.csv"))
    a = p.parse_args()
    rows = []
    for c in a.configs:
        rows += run_config(c, os.path.abspath(a.build_root))
    with open(a.csv, "w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=list(rows[0]))
        w.writeheader()
        w.writerows(rows)
    print(f"wrote {a.csv} ({len(rows)} rows)")
    for r in rows:
        print("{config:14s} {workload:11s} {method:8s} {cycles:9d} {instret:9d} {check}".format(**r))


if __name__ == "__main__":
    main()
