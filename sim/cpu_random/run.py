#!/usr/bin/env python3
"""Random programs on cpu_core_pipeline, compared with an independent RV32IM model (rv32_model.py).

    python3 sim/cpu_random/run.py [--programs 600] [--seed 1] [--length 400]
    RTL=<dir> ... tests another RTL directory; SIM=iverilog uses Icarus (slower) instead of Verilator
Compared: registers x1..x29, data memory, the number and content of side-effect writes and reads, minstret.
Bus latency, timer interrupts, WFI and halt requests vary with the seed. A poison instruction stands behind MRET.
"""
import argparse
import glob
import os
import random
import shutil
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
RTL = os.environ.get("RTL", os.path.join(ROOT, "rtl"))
OUT = os.environ.get("OUT", os.path.join(ROOT, "build", "cpu_random"))
sys.path.insert(0, HERE)
import rv32_model as rv  # noqa: E402

CPU = ["cpu_core_pipeline", "csr", "control_unit", "alu", "mul_div_unit", "imm_gen", "reg_file", "branch_predictor",
       "l1_icache", "l1_dcache"]


def build_sim():
    src = [os.path.join(HERE, "tb_cpu_random.v")] + [os.path.join(RTL, m + ".v") for m in CPU]
    if os.environ.get("SIM") != "iverilog" and shutil.which("verilator"):
        r = subprocess.run(["verilator", "--binary", "--timing", "-O3", "-Wno-fatal", "-Wno-lint", "-Wno-style", "--top-module",
                            "tb_cpu_random", "--Mdir", os.path.join(OUT, "obj"), "-o", "sim"] + src, capture_output=True, text=True)
        if r.returncode == 0:
            return [os.path.join(OUT, "obj", "sim")]
        print(r.stderr[-1500:])
    if not shutil.which("iverilog"):
        return None
    subprocess.run(["iverilog", "-g2012", "-o", os.path.join(OUT, "sim.vvp"), "-s", "tb_cpu_random"] + src, check=True)
    return ["vvp", "-n", os.path.join(OUT, "sim.vvp")]


def program(rng, length, wfi):
    handler = [0x80002000 | 30 << 7 | 0x37, rv.enc_s(8, 0, 30, 2), rv.enc_i(1, 31, 0, 31), 0x30200073,  # ack, count, MRET
               rv.enc_i(-1, 0, 4, 5), rv.enc_s(0, 5, 8, 2), 0x0000006F]                                  # poison
    setup = [rv.enc_i(4, 0, 0, 29), rv.enc_csrw(0x305, 29), rv.enc_i(0x80, 0, 0, 29), rv.enc_csrw(0x304, 29),
             rv.enc_i(0, 0, 0, 31), rv.enc_i(8, 0, 0, 29), rv.enc_csrw(0x300, 29)]
    head = [rv.enc_j(4 * (1 + len(handler)), 0)] + handler + setup
    return head + rv.generate(rng, length, wfi), len(head), len(setup) + 1


def one(sim, seed, length):
    lat, irqp = [0, 0, 1, 3, 7][seed % 5], [0, 400, 60, 1, 0, 200][seed // 5 % 6]
    halt, wfi = seed // 30 % 3 == 2, irqp > 0 and seed // 90 % 2 == 1
    p, start, setup = program(random.Random(seed), length, wfi)
    if len(p) > 8190:
        return None
    model = rv.Model(p, 4 * start)
    model.x[29] = 8
    if not model.run():
        raise SystemExit(f"seed {seed}: the model did not finish")
    fw, dump = os.path.join(OUT, "program.hex"), os.path.join(OUT, "dump.txt")
    with open(fw, "w") as f:
        f.write("\n".join(f"{w:08x}" for w in p) + "\n")
    if os.path.exists(dump):
        os.remove(dump)
    subprocess.run(sim + ["+fw=" + fw.replace("\\", "/"), "+dump=" + dump.replace("\\", "/"), f"+seed={seed & 0xFFFF or 1}",
                          f"+lat={lat}", f"+irqp={irqp}"] + (["+halt"] if halt else []), capture_output=True)
    lines = open(dump).read().split("\n")
    state, cycles, irqs, instret, pw, ph, pr = [v if i == 0 else int(v) for i, v in enumerate(lines[0].split())]
    bad = [] if state == "END" else [state]
    if (pw, ph, pr) != (model.port_writes, model.port_hash, model.port_reads):
        bad.append(f"side effects: writes {pw}/{model.port_writes}, reads {pr}/{model.port_reads}, same data {ph == model.port_hash}")
    expect = model.n + setup + 4 * irqs
    if not -4 <= instret - expect <= 12:
        bad.append(f"minstret {instret}, expected about {expect}")
    for i, got in enumerate(lines[1:0x301]):
        a = 0x20001000 + 4 * i
        if a not in (0x20001600 + 4 * 30, 0x20001600 + 4 * 31) and int(got, 16) != model.word(a):
            bad.append(f"[{a:#x}] = {got}, model {model.word(a):08x}")
    return bad, cycles, irqs, model.n, f"lat {lat}, irq {irqp}, halt {halt}, wfi {wfi}"


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--programs", type=int, default=600)
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--length", type=int, default=400)
    a = ap.parse_args()
    os.makedirs(OUT, exist_ok=True)
    sim = build_sim()
    if not sim:
        print("SKIP  cpu_random: needs verilator or iverilog")
        return 77
    t0, total, wrong = time.time(), [0, 0, 0, 0], 0
    for seed in range(a.seed, a.seed + a.programs):
        r = one(sim, seed, a.length)
        if r is None:
            continue
        bad, cycles, irqs, n, how = r
        total = [total[0] + 1, total[1] + cycles, total[2] + irqs, total[3] + n]
        if bad:
            wrong += 1
            print(f"FAIL  seed {seed} ({how}): " + "; ".join(bad[:3]) + (f" and {len(bad) - 3} more" if len(bad) > 3 else ""), flush=True)
            if wrong >= 5:
                break
    print(f"CPU RANDOM TEST {'FAILED' if wrong else 'PASSED'}: {total[0]} programs, {total[3]} instructions, {total[2]} interrupts, "
          f"{total[1]} cycles, {wrong} programs differ ({time.time() - t0:.0f} s)")
    return min(wrong, 1)


if __name__ == "__main__":
    sys.exit(main())
