#!/usr/bin/env python3
"""
Yosys-based logic-depth (timing proxy) and generic-cell area report.

  python3 scripts/yosys_report.py depth  [--rtl DIR] [--out FILE.md] [--tops a,b,...]
  python3 scripts/yosys_report.py area   [--rtl DIR] [--out FILE.md] [--top soc_top_pipeline]

depth: per top module -> proc; flatten; memories kept as macros; every $mul
       replaced by an opaque DSP_MUL box (= one level, like a Cyclone IV
       embedded multiplier); abc -lut 4 (Cyclone IV LE = 4-input LUT);
       `ltp -noff` = longest combinational path in 4-LUT levels between
       registers / ports. This is NOT a timing report: no routing, no
       carry chains, no DSP/BRAM delays. Use it only to rank modules and to
       compare before/after. Quartus STA is the ground truth.
area:  `synth -top TOP -run begin:fine`, then techmap + abc to the Yosys
       internal gate library with memories KEPT as $mem macros (they would
       become M9K block RAM on Cyclone IV; mapping them to flip-flops would
       be meaningless), hierarchy kept, per-module `stat`. Then the design is
       flattened and dead logic across module boundaries removed for a total.
       These are Yosys generic cells ($_AND_, $_MUX_, $_DFF_*, $mem), NOT
       Cyclone IV logic elements.
"""
import argparse, glob, os, re, subprocess, sys, tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
YDIR = os.path.join(ROOT, "scripts", "yosys")

DEFAULT_TOPS = [
    "alu", "control_unit", "imm_gen", "reg_file", "csr", "mul_div_unit",
    "l1_icache", "l1_dcache", "cpu_core_pipeline",
    "axi4_arbiter", "axi4_interconnect", "axi4_dmem_slave", "axi4_imem_slave",
    "axi4_dma", "axi4_npu_slave", "npu_systolic_array", "uart", "axi4_uart_slave",
    "sdram_controller", "soc_top_pipeline",
]


_WORK = None


def workdir():
    """Temp dir holding a pseudo-random program.hex: $readmemh needs a file,
    and random contents stop Yosys from constant-folding the IMEM away."""
    global _WORK
    if _WORK is None:
        import random
        _WORK = tempfile.mkdtemp(prefix="nrv_yosys_")
        rnd = random.Random(1)
        with open(os.path.join(_WORK, "program.hex"), "w") as f:
            for _ in range(8192):
                f.write(f"{rnd.getrandbits(32):08x}\n")
    return _WORK


def run_yosys(script, timeout=3600):
    with tempfile.NamedTemporaryFile("w", suffix=".ys", delete=False) as f:
        f.write(script)
        name = f.name
    try:
        p = subprocess.run(["yosys", "-q", "-l", name + ".log", "-s", name],
                           capture_output=True, text=True, timeout=timeout, cwd=workdir())
        log = open(name + ".log").read() if os.path.exists(name + ".log") else ""
        return p.returncode, log + p.stderr
    finally:
        for x in (name, name + ".log"):
            if os.path.exists(x):
                os.unlink(x)


def read_cmds(rtl):
    files = sorted(glob.glob(os.path.join(rtl, "*.v")))
    cmds = "\n".join(f"read_verilog -DSYNTHESIS {f}" for f in files)
    cmds += f"\nread_verilog -lib {os.path.join(YDIR, 'dsp_cells.v')}\n"
    return cmds


def chparam_cmds(top, chparams):
    out = ""
    for cp in chparams or []:
        k, v = cp.split("=", 1)
        out += f"chparam -set {k} {v} {top}\n"
    return out


def depth_one(rtl, top, chparams=None):
    s = read_cmds(rtl) + chparam_cmds(top, chparams) + f"""
hierarchy -top {top}
proc; flatten; opt; wreduce; alumacc; opt; memory -nomap; opt_clean
techmap -map {os.path.join(YDIR, 'dsp_blackbox.v')}
techmap; opt -fast
abc -lut 4
opt_clean
tee -o /dev/stdout ltp -noff
tee -o /dev/stdout stat
"""
    rc, log = run_yosys(s)
    if rc != 0:
        return {"top": top, "error": log[-400:]}
    m = re.search(r"Longest topological path in \S+ \(length=(\d+)\):\n((?:\s+\d+: .*\n)+)", log)
    depth, start, end = None, "", ""
    if m:
        depth = int(m.group(1))
        nodes = [re.sub(r"^\s+\d+: ", "", l).split(" (via")[0] for l in m.group(2).splitlines()]
        named = [n for n in nodes if not n.startswith("$abc") and not n.startswith("$auto")]
        start = nodes[0] if nodes else ""
        end = nodes[-1] if nodes else ""
        if named:
            start, end = named[0], named[-1]
    luts = sum(int(x) for x in re.findall(r"\$lut\s+(\d+)", log)[-1:]) if "$lut" in log else 0
    ffs = sum(int(x) for x in re.findall(r"\$_S?DFF\w*\s+(\d+)", log))
    dsp = sum(int(x) for x in re.findall(r"DSP_MUL\s+(\d+)", log))
    carry = sum(int(x) for x in re.findall(r"CARRY_ALU\s+(\d+)", log))
    mems = sum(int(x) for x in re.findall(r"\$mem\w*\s+(\d+)", log))
    return {"top": top, "depth": depth, "start": start, "end": end,
            "luts": luts, "ffs": ffs, "dsp": dsp, "carry": carry, "mem": mems}


def cmd_depth(a):
    tops = a.tops.split(",") if a.tops else DEFAULT_TOPS
    rows = []
    for t in tops:
        r = depth_one(a.rtl, t, a.chparam)
        rows.append(r)
        if "error" in r:
            print(f"{t:28s} ERROR", file=sys.stderr)
        else:
            print(f"{t:28s} depth={r['depth']} luts={r['luts']} ffs={r['ffs']} dsp={r['dsp']} carry={r['carry']} mem={r['mem']}  {r['start']} -> {r['end']}", file=sys.stderr)
    out = ["| module | levels (LUT4 + boxes) | LUT4 | FF | MUL boxes | carry boxes | mem macros | longest path (start -> end) |",
           "|---|---:|---:|---:|---:|---:|---:|---|"]
    for r in rows:
        if "error" in r:
            out.append(f"| {r['top']} | error | | | | | | |")
        else:
            out.append(f"| {r['top']} | {r['depth']} | {r['luts']} | {r['ffs']} | {r['dsp']} | {r['carry']} | {r['mem']} | `{r['start']}` -> `{r['end']}` |")
    txt = "\n".join(out) + "\n"
    if a.out:
        open(a.out, "w").write(txt)
    print(txt)


def cmd_area(a):
    s = read_cmds(a.rtl) + chparam_cmds(a.top, a.chparam) + f"""
hierarchy -top {a.top}
synth -top {a.top} -run begin:fine
opt -fast -full
techmap
opt -fast
abc -fast
opt -fast
tee -o /dev/stdout stat
flatten
opt -full
opt_clean -purge
tee -o /dev/stdout log FLATTENED_TOTAL_BEGIN
tee -o /dev/stdout stat
"""
    rc, log = run_yosys(s, timeout=7200)
    if rc != 0:
        sys.exit(log[-2000:])
    flat = ""
    if "FLATTENED_TOTAL_BEGIN" in log:
        log, flat = log.split("FLATTENED_TOTAL_BEGIN", 1)
    blocks = re.split(r"\n=== (\S+) ===\n", log)
    rows = []
    seen = set()
    for i in range(1, len(blocks) - 1, 2):
        name, body = blocks[i], blocks[i + 1]
        if name in seen or name == "design":
            continue
        seen.add(name)
        body = body.split("=== design hierarchy ===")[0]
        cells = re.search(r"Number of cells:\s+(\d+)", body)
        ffs = sum(int(x) for x in re.findall(r"\$_S?DFF\w*\s+(\d+)", body))
        memc = sum(int(x) for x in re.findall(r"\$mem\w*\s+(\d+)", body))
        rows.append((name, int(cells.group(1)) if cells else 0, ffs, memc))
    tot = re.search(r"=== design hierarchy ===(.*)", log, re.S)
    out = ["| module (one instance, children counted separately) | generic cells | of which flip-flops | RAM macros ($mem) |",
           "|---|---:|---:|---:|"]
    for n, c, f, m in rows:
        out.append(f"| {n} | {c} | {f} | {m} |")
    txt = "\n".join(out) + "\n"
    if tot:
        txt += "\nDesign hierarchy totals (Yosys):\n```\n" + tot.group(1).strip()[:6000] + "\n```\n"
    if flat:
        cells = re.search(r"Number of cells:\s+(\d+)", flat)
        ffs = sum(int(x) for x in re.findall(r"\$_S?DFF\w*\s+(\d+)", flat))
        memc = sum(int(x) for x in re.findall(r"\$mem\w*\s+(\d+)", flat))
        txt += ("\nFlattened design after cross-boundary dead-logic removal (`flatten; opt -full; opt_clean -purge`):\n"
                f"generic cells {cells.group(1) if cells else '?'}, flip-flops {ffs}, "
                f"RAM macros {memc}\n"
                "\n```\n" + flat.strip()[:4000] + "\n```\n")
    if a.out:
        open(a.out, "w").write(txt)
    print(txt)


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("mode", choices=["depth", "area"])
    ap.add_argument("--rtl", default=os.path.join(ROOT, "rtl"))
    ap.add_argument("--out")
    ap.add_argument("--tops")
    ap.add_argument("--top", default="soc_top_pipeline")
    ap.add_argument("--chparam", action="append",
                    help="NAME=VALUE parameter override on the top module (repeatable), e.g. CACHE_SETS=2")
    a = ap.parse_args()
    (cmd_depth if a.mode == "depth" else cmd_area)(a)
