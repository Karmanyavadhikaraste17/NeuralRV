#!/usr/bin/env python3
#
# run_cwru.py -- whole CWRU vibration models on nrv_soc (Verilator), every coupling:
#   gen_golden.py (host golden) -> nrv_soc headers/BIOS -> build litex/sw/cwru_bench ->
#   Verilator run -> cwru_results.csv (E2E) + cwru_layers.csv (per weight matrix)
#
#   python3 run_cwru.py [--build-dir build/cwru] [--skip-gen] [--ns 3]
#
import os
import re
import sys
import csv
import argparse
import random
import statistics
import struct
import subprocess
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
APP  = os.path.join(HERE, "..", "sw", "cwru_bench")
REPO = os.path.abspath(os.path.join(HERE, "..", ".."))


def sh(cmd, log, cwd=HERE, env=None):
    print("+", " ".join(cmd), flush=True)
    with open(log, "w") as f:
        r = subprocess.run(cmd, cwd=cwd, stdout=f, stderr=subprocess.STDOUT, env=env)
    if r.returncode != 0:
        print(open(log, errors="replace").read()[-3000:])
        sys.exit(f"command failed: {' '.join(cmd)} (log {log})")


APP_OBJS = ["main.o", "nrv_nn.o", "vibnet_cwru_s.o", "vibnet_cwru_s_w4.o", "vibnet_cwru_s_bp.o",
            "backend_sw.o", "backend_cfu.o", "backend_vmm_bus.o", "backend_hybrid.o"]


def link_orders(n, jobs, mk, base, out, env):
    """Same objects, n link orders: separates the coupling effect from I$ placement luck."""
    gw = os.path.join(out, "gateware")
    mk = mk + ["EXTRA_CFLAGS=-DCWRU_QUICK"]
    sh(mk + ["clean"], os.path.join(out, "clean.log"))
    dirs = []
    for i in range(n):                             # link everything first; the simulations then run in parallel
        order = list(APP_OBJS)
        if i:
            random.Random(i).shuffle(order)
        subprocess.run(["rm", "-f", os.path.join(APP, "cwru_bench.elf"), os.path.join(APP, "cwru_bench.bin")], check=True)
        sh(mk + ["LINK_ORDER=" + " ".join(order)], os.path.join(out, f"app{i}.log"))
        d = os.path.join(out, f"order{i}")
        os.makedirs(d, exist_ok=True)
        raw = open(os.path.join(APP, "cwru_bench.bin"), "rb").read()
        raw += bytes(-len(raw) % 4)
        with open(os.path.join(d, "cwru_bench.bin"), "wb") as f:
            f.write(raw)
        dirs.append(d)
    sh(base + ["--no-run", "--ram-init", os.path.join(dirs[0], "cwru_bench.bin")], os.path.join(out, "gateware.log"), env=env)
    sh(["bash", "build_sim.sh"], os.path.join(out, "verilate.log"), cwd=gw)   # LiteX compiles only when it also runs
    for d in dirs:
        for name in os.listdir(gw):
            if name != "sim_main_ram.init" and not os.path.lexists(os.path.join(d, name)):
                os.symlink(os.path.join(gw, name), os.path.join(d, name))
        words = struct.iter_unpack("<I", open(os.path.join(d, "cwru_bench.bin"), "rb").read())
        with open(os.path.join(d, "sim_main_ram.init"), "w") as f:
            f.write("\n".join(f"{w:08x}" for w, in words))

    def run(d):
        with open(os.path.join(d, "run.log"), "w") as f:
            subprocess.run([os.path.join("obj_dir", "Vsim")], cwd=d, stdout=f, stderr=subprocess.STDOUT)
        print("finished", os.path.basename(d), flush=True)

    with ThreadPoolExecutor(jobs) as ex:
        list(ex.map(run, dirs))
    e2e, layer = {}, {}
    for d in dirs:
        seen = 0
        for line in open(os.path.join(d, "run.log"), errors="replace"):
            m = re.match(r"E2E,([^,]+),([^,]+),(\d+),\d+,(\w+)", line.strip())
            if m:
                if m[4] != "PASS":
                    sys.exit(f"{d}: {m[1]} {m[2]} is {m[4]}")
                e2e.setdefault((m[1], m[2]), []).append(int(m[3]))
                seen += 1
            m = re.match(r"LAYER,([^,]+),([^,]+),([^,]+),(\d+),(\d+),(\d+),(\d+),(\w+)", line.strip())
            if m:
                layer.setdefault((m[1], m[2], m[3], m[4], m[5], m[6], m[8]), []).append(int(m[7]))
        if seen != 21:
            sys.exit(f"{d}: {seen} of 21 E2E lines")
    for name, head, rows in (("cwru_linkorder.csv", ["model", "method"], e2e),
                             ("cwru_linkorder_layers.csv", ["model", "method", "wtag", "rows", "cols", "calls", "choice"], layer)):
        with open(os.path.join(HERE, name), "w", newline="") as f:
            w = csv.writer(f)
            w.writerow(head + ["mean", "sd", "min", "max"] + [f"order{i}" for i in range(n)])
            for k, v in rows.items():
                w.writerow(list(k) + [round(statistics.mean(v)), round(statistics.stdev(v)) if n > 1 else 0,
                                      min(v), max(v)] + v)
    print(f"wrote cwru_linkorder.csv and cwru_linkorder_layers.csv ({n} link orders, all bit-exact)")


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--build-dir", default=os.path.join(HERE, "build", "cwru"))
    p.add_argument("--npu-v2", default=os.path.join(REPO, "rtl", "npu_v2"))
    p.add_argument("--skip-gen", action="store_true")
    p.add_argument("--ns", type=int, default=3, help="CWRU test windows checked bit-exactly")
    p.add_argument("--methods", default=None,
                   help="bit mask of methods (SW=1 TIGHT=2 TIGHT_BUF=4 LOOSE_RES=8 LOOSE_DMA=16 HYBRID=32 HYBRID_ST=64)")
    p.add_argument("--append", action="store_true", help="merge into the existing CSVs (replace same model+method)")
    p.add_argument("--link-orders", type=int, default=0,
                   help="N > 0: run N object link orders (the first is the default one) and write "
                        "cwru_linkorder*.csv with mean/sd/min/max cycles; the other CSVs are not touched")
    p.add_argument("--jobs", type=int, default=os.cpu_count() or 1, help="parallel simulations for --link-orders")
    a = p.parse_args()
    out = os.path.abspath(a.build_dir)
    os.makedirs(out, exist_ok=True)
    env = dict(os.environ, NRV_NPU_V2_DIR=os.path.abspath(a.npu_v2))
    sh([sys.executable, "gen_golden.py", "--ns", str(a.ns)], os.path.join(out, "golden.log"), cwd=APP)
    base = [sys.executable, "nrv_soc_sim.py", "--output-dir", out, "--no-io-trace"]
    if not a.skip_gen:
        sh(base + ["--no-compile-gateware", "--no-run"], os.path.join(out, "gen.log"), env=env)
    mk = ["make", "-C", APP, f"BUILD_DIR={out}", f"NPU_V2={os.path.abspath(a.npu_v2)}"]
    if a.methods:
        mk.append(f"EXTRA_CFLAGS=-DCWRU_METHODS={a.methods}")
    if a.link_orders > 0:
        link_orders(a.link_orders, a.jobs, mk, base, out, env)
        return
    sh(mk + ["clean"], os.path.join(out, "clean.log"))
    sh(mk, os.path.join(out, "app.log"))
    subprocess.run(["cp", os.path.join(APP, "cwru_bench.bin"), os.path.join(APP, "cwru_bench.elf"), out], check=True)
    sh(base + ["--ram-init", os.path.join(out, "cwru_bench.bin")], os.path.join(out, "run.log"), env=env)

    e2e, layers = [], []
    for line in open(os.path.join(out, "run.log"), errors="replace"):
        line = line.strip()
        m = re.match(r"E2E,([^,]+),([^,]+),(\d+),(\d+),(\w+),(-?\d+)", line)
        if m:
            e2e.append(dict(model=m[1], method=m[2], cycles=int(m[3]), instret=int(m[4]),
                            check=m[5], action=int(m[6])))
        m = re.match(r"LAYER,([^,]+),([^,]+),([^,]+),(\d+),(\d+),(\d+),(\d+),(\w+)", line)
        if m:
            layers.append(dict(model=m[1], method=m[2], wtag=m[3], rows=int(m[4]), cols=int(m[5]),
                               calls=int(m[6]), hook_cycles=int(m[7]), choice=m[8]))
    if not e2e:
        sys.exit("no E2E lines; see " + os.path.join(out, "run.log"))
    for name, rows in (("cwru_results.csv", e2e), ("cwru_layers.csv", layers)):
        path = os.path.join(HERE, name)
        if a.append and os.path.exists(path):
            new = {(r["model"], r["method"]) for r in rows}
            old = [r for r in csv.DictReader(open(path)) if (r["model"], r["method"]) not in new]
            # keep the run's model order: old rows first, new methods appended per model
            merged = []
            for model in dict.fromkeys([r["model"] for r in old] + [r["model"] for r in rows]):
                merged += [r for r in old if r["model"] == model] + [r for r in rows if r["model"] == model]
            rows = merged
        with open(path, "w", newline="") as f:
            w = csv.DictWriter(f, fieldnames=list(rows[0]))
            w.writeheader()
            w.writerows(rows)
    nfail = sum(r["check"] != "PASS" for r in e2e)
    print(f"wrote cwru_results.csv ({len(e2e)} rows, FAIL: {nfail}), cwru_layers.csv ({len(layers)} rows)")
    sys.exit(1 if nfail else 0)


if __name__ == "__main__":
    main()
