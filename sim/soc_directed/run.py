#!/usr/bin/env python3
"""Directed bus, trap and DMA tests on the full SoC RTL (Icarus). Each case failed, or was untested, on v0.5.0.

    python3 sim/soc_directed/run.py [-k word] [-v]      needs iverilog and a RISC-V GCC
    RTL=<dir> python3 sim/soc_directed/run.py           test another RTL directory (for example an old version)
"""
import argparse
import glob
import os
import shutil
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
OUT = os.path.join(ROOT, "build", "soc_directed")
RTL = os.environ.get("RTL", os.path.join(ROOT, "rtl"))
GCC = next((g for g in ("riscv-none-elf-gcc", "riscv64-unknown-elf-gcc", "riscv32-unknown-elf-gcc") if shutil.which(g)), None)
BASE = dict(GPIO=0x80000000, UART=0x80001000, TIMER=0x80002000, SEG7=0x80004000, PMU=0x80005000, L2STUB=0x90000000)


def build(case, defs):
    tag = case + "".join("_" + str(v) for v in defs.values()).translate(str.maketrans(" ,()", "____"))
    elf, hexf = os.path.join(OUT, tag + ".elf"), os.path.join(OUT, tag + ".hex")
    cmd = [GCC, "-march=rv32im_zicsr", "-mabi=ilp32", "-nostdlib", "-nostartfiles", "-Wl,-Ttext=0", "-Wl,--no-warn-rwx-segments",
           "-I", os.path.join(HERE, "cases")] + [f"-D{k}={v}" for k, v in defs.items()]
    subprocess.run(cmd + [os.path.join(HERE, "cases", case + ".S"), "-o", elf], check=True)
    subprocess.run([GCC[:-3] + "objcopy", "-O", "binary", elf, elf + ".bin"], check=True)
    d = open(elf + ".bin", "rb").read()
    d += bytes(-len(d) % 4)
    with open(hexf, "w") as f:
        f.write("\n".join(f"{int.from_bytes(d[i:i + 4], 'little'):08x}" for i in range(0, len(d), 4)) + "\n")
    return hexf


def simulate(hexf, limit):
    out = subprocess.run(["vvp", "-n", os.path.join(OUT, "tb.vvp"), "+fw=" + hexf.replace("\\", "/"), f"+max={limit}"],
                         capture_output=True, text=True, cwd=OUT).stdout
    r = dict(end=False, W={}, R={}, D=0, M=[], raw=out)
    for line in out.splitlines():
        p = line.split()
        if not p:
            continue
        if p[0] == "END":
            r["end"] = True
        elif p[0] in ("W", "R"):
            r[p[0]] = {int(a): int(b) for a, b in (x.split("=") for x in p[1:])}
        elif p[0] == "D":
            r["D"] = int(p[1])
        elif p[0] == "M":
            r["M"] = [int(x, 16) if "x" not in x else -1 for x in p[1:]]
    return r


def cases():
    """(name, case file, defines, cycle limit, check(result) -> error text or '')"""
    def m(*want):
        return lambda r: "" if r["M"][:len(want)] == list(want) else f"results {r['M'][:len(want)]}, want {list(want)}"

    def once(r):
        q = [r["M"][:4] == [142, 6, 142, 6], r["D"] == 2, r["W"].get(1) == 2, r["R"].get(3) == 2, r["W"].get(2) == 2]
        return "" if all(q) else f"quotients ok={q[0]}, DMA starts {r['D']} (2), GPIO writes {r['W'].get(1)} (2), " \
                                 f"timer reads {r['R'].get(3)} (2), UART writes {r['W'].get(2)} (2)"
    yield "load/store/npu.start before DIV reaches the bus once", "access_div", {}, 60000, once
    yield "minstret around ADD, MUL, DIV", "minstret", {}, 20000, m(12, 12, 12)
    yield "mcause and mepc of ECALL, EBREAK, illegal", "trap_causes", {}, 20000, \
        lambda r: "" if (r["M"][0], r["M"][2], r["M"][4]) == (11, 3, 2) and [r["M"][i] - r["M"][6] for i in (1, 3, 5)] == [0, 4, 8] \
        else f"causes {r['M'][0]}, {r['M'][2]}, {r['M'][4]}"
    yield "interrupt in the same cycle as MRET", "irq_on_mret", dict(N=120), 200000, m(120, 0, 0)
    yield "npu.wait: waits for its own DMA, can be interrupted", "npu_wait", {}, 60000, m(0x50, 0x50, 0x50, 7, 2)
    for unit in ("TIMER", "UART", "PMU", "GPIO", "SEG7"):
        for acc, text in (("lw t4,0(a1)", "read"), ("sw zero,8(a1)" if unit != "UART" else "sw zero,12(a1)", "write")):
            yield f"{unit} {text} at every distance from a DMA start", "access_during_dma", \
                dict(TGT=BASE[unit], ACC=acc, N=40, LEN=5, ROWS=3), 300000, lambda r: ""
    yield "stores to the placeholder slaves", "stub_store", {}, 60000, m(*[0xDEADBEEF] * 5)
    words = list(range(1, 11))
    src, dst = 0x20001000, 0x20002000
    for name, L, C, S, T, copied in (("LENGTH 8, CONFIG 8", 8, 8, src, dst, 8), ("LENGTH 8, CONFIG 0", 8, 0, src, dst, 8),
                                     ("LENGTH 4, CONFIG 8", 4, 8, src, dst, 4), ("LENGTH 8, CONFIG 4", 8, 4, src, dst, 8)):
        yield f"DMA with {name}", "dma_config", dict(LEN=L, CFG=C, SRC=S, DST=T, CTRL=1), 60000, \
            lambda r, n=copied: "" if r["M"][0] == 1 and r["M"][1] & 3 == 2 and r["M"][2:4] == [3, 3] and \
            r["M"][4:14] == words[:n] + [0] * (10 - n) else f"results {[hex(v) for v in r['M'][:14]]}"
    for unit in ("UART", "GPIO", "TIMER", "PMU", "SEG7", "L2STUB"):
        yield f"DMA burst of 4 words into {unit}: reported, bus stays alive", "dma_config", \
            dict(LEN=4, CFG=4, SRC=src, DST=BASE[unit], CTRL=1), 60000, \
            lambda r: "" if r["M"][0] == 1 and r["M"][2:4] == [3, 3] and r["M"][1] & 0xB == 0xA else f"results {[hex(v) for v in r['M'][:4]]}"
    yield "DMA burst of 4 words out of UART: reported", "dma_config", dict(LEN=4, CFG=4, SRC=BASE["UART"], DST=dst, CTRL=1), 60000, \
        lambda r: "" if r["M"][0] == 1 and r["M"][2:4] == [3, 3] and r["M"][1] & 7 == 6 else f"results {[hex(v) for v in r['M'][:4]]}"
    yield "DMA soft reset while idle", "dma_config", dict(LEN=4, CFG=4, SRC=src, DST=dst, CTRL=4), 60000, \
        lambda r: "" if r["M"][:4] == [1, 0, 3, 3] else f"results {[hex(v) for v in r['M'][:4]]}"


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("-k", default="", help="only cases whose name contains this")
    ap.add_argument("-v", action="store_true", help="print the simulator output of failing cases")
    a = ap.parse_args()
    if not GCC or not shutil.which("iverilog"):
        print("SKIP  soc_directed: needs iverilog and a RISC-V GCC")
        return 77
    os.makedirs(OUT, exist_ok=True)
    t0 = time.time()
    subprocess.run(["iverilog", "-g2012", "-o", os.path.join(OUT, "tb.vvp"), "-s", "tb_directed", os.path.join(HERE, "tb_directed.v")]
                   + sorted(glob.glob(os.path.join(RTL, "*.v"))), check=True)
    fails = n = 0
    for name, case, defs, limit, check in cases():
        if a.k not in name:
            continue
        n += 1
        r = simulate(build(case, defs), limit)
        err = "bus or core HANGS" if not r["end"] else check(r)
        fails += bool(err)
        print(f"{'FAIL' if err else 'PASS'}  {name}{': ' + err if err else ''}", flush=True)
        if err and a.v:
            print(r["raw"])
    print(f"SOC DIRECTED TESTS {'FAILED' if fails else 'PASSED'}: {n - fails} of {n} ({time.time() - t0:.0f} s)")
    return min(fails, 1)


if __name__ == "__main__":
    sys.exit(main())
