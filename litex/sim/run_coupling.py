#!/usr/bin/env python3
#
# run_coupling.py -- the Gap-4 coupling experiment in one command:
#   generate nrv_soc (VexRiscv full+cfu + npu_v2 on the bus AND as CFU) -> build
#   litex/sw/coupling_bench against its headers -> Verilator build + run -> parse RES lines
#   -> coupling_results.csv (+ code sizes from the ELF) -> litex/sim/make_coupling_report.py
#
#   python3 run_coupling.py [--build-dir build/coupling] [--npu-v2 ../../rtl/npu_v2]
#
import os
import re
import sys
import csv
import argparse
import subprocess

HERE = os.path.dirname(os.path.abspath(__file__))
APP  = os.path.join(HERE, "..", "sw", "coupling_bench")
REPO = os.path.abspath(os.path.join(HERE, "..", ".."))


def sh(cmd, log, cwd=HERE, env=None):
    print("+", " ".join(cmd), flush=True)
    with open(log, "w") as f:
        r = subprocess.run(cmd, cwd=cwd, stdout=f, stderr=subprocess.STDOUT, env=env)
    if r.returncode != 0:
        print(open(log, errors="replace").read()[-3000:])
        sys.exit(f"command failed: {' '.join(cmd)} (log {log})")


def code_sizes(elf, cross="riscv64-unknown-elf-"):
    out = subprocess.run([cross + "nm", "-S", "--size-sort", elf], capture_output=True, text=True).stdout
    sizes = {}
    for line in out.splitlines():
        p = line.split()
        if len(p) == 4 and p[2] in "tT":
            sizes[p[3]] = int(p[1], 16)
    groups = {
        "SW":        ["nrv_sw_matvec_s8"],
        "TIGHT":     ["nrv_cfu_matvec_s8", "row_fast", "prep_x", "wword_slow", "nrv_cfu_init"],
        "TIGHT_BUF": ["nrv_cfu_matvec_s8_buf"],
        "LOOSE":     ["nrv_vmm_matvec_s8", "run_matrix", "put_x", "upload_blocks", "load_blocks",
                      "resident_base", "mword", "nrv_vmm_init"],
        "LOOSE_DMA": ["dma_copy", "find_pre", "nrv_vmm_prepack"],
        "HYBRID":    ["nrv_hybrid_matvec_s8", "nrv_hybrid_choose", "nrv_backend_matvec_s8"],
        "BP_SW":     ["nrv_sw_matvec_bp", "sw_plane"],
        "BP_TIGHT":  ["nrv_cfu_matvec_bp", "cfu_plane"],
        "BP_LOOSE":  ["nrv_vmm_matvec_bp"],
    }
    return {g: sum(sizes.get(f, 0) for f in fs) for g, fs in groups.items()}, sizes


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--build-dir", default=os.path.join(HERE, "build", "coupling"))
    p.add_argument("--npu-v2", default=os.path.join(REPO, "rtl", "npu_v2"))
    p.add_argument("--csv", default=os.path.join(HERE, "coupling_results.csv"))
    p.add_argument("--skip-gen", action="store_true")
    a = p.parse_args()
    out = os.path.abspath(a.build_dir)
    os.makedirs(out, exist_ok=True)
    env = dict(os.environ, NRV_NPU_V2_DIR=os.path.abspath(a.npu_v2))
    base = [sys.executable, "nrv_soc_sim.py", "--output-dir", out]
    if not a.skip_gen:
        sh(base + ["--no-compile-gateware", "--no-run"], os.path.join(out, "gen.log"), env=env)
    sh(["make", "-C", APP, f"BUILD_DIR={out}", f"NPU_V2={os.path.abspath(a.npu_v2)}", "clean"],
       os.path.join(out, "clean.log"))
    sh(["make", "-C", APP, f"BUILD_DIR={out}", f"NPU_V2={os.path.abspath(a.npu_v2)}"],
       os.path.join(out, "app.log"))
    binf = os.path.join(APP, "coupling_bench.bin")
    elf = os.path.join(APP, "coupling_bench.elf")
    subprocess.run(["cp", binf, elf, out], check=True)
    sh(base + ["--ram-init", os.path.join(out, "coupling_bench.bin")], os.path.join(out, "run.log"), env=env)

    rows = []
    for line in open(os.path.join(out, "run.log"), errors="replace"):
        line = line.strip()
        if line.startswith("SELFTEST"):
            print(line)
        m = re.match(r"RES,([^,]+),([^,]+),(\d+),(\d+),(\w+),(\d+),(\d+),(\d+),(\d+)(?:,(\w+))?", line)
        if m:
            rows.append(dict(workload=m[1], method=m[2], cycles=int(m[3]), instret=int(m[4]),
                             check=m[5], upload_words=int(m[6]), rows=int(m[7]), cols=int(m[8]),
                             calls=int(m[9]), choice=m[10] or ""))
    if not rows:
        sys.exit("no RES lines; see " + os.path.join(out, "run.log"))
    with open(a.csv, "w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=list(rows[0]))
        w.writeheader()
        w.writerows(rows)
    groups, _ = code_sizes(os.path.join(out, "coupling_bench.elf"))
    with open(os.path.splitext(a.csv)[0] + "_codesize.csv", "w") as f:
        f.write("backend,text_bytes\n")
        for g, v in groups.items():
            f.write(f"{g},{v}\n")
    print(f"wrote {a.csv} ({len(rows)} rows); FAIL rows: {sum(r['check'] != 'PASS' for r in rows)}")


if __name__ == "__main__":
    main()
