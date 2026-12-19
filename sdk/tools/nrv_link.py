#!/usr/bin/env python3
"""
nrv_link.py - two-pass NeuralRV link (used by the Arduino core / CMake).

    nrv_link.py --cc riscv-none-elf-g++ --asflags "-march=rv32im_zicsr -mabi=ilp32" \
                --out build/app.elf -- <normal gcc link arguments: objects, -T, archives, libs>

Pass 1 links with the placeholder __nrv_dinit (startup/dinit_stub.S, which must be
reachable through the given objects/archives), tools/nrv_image.py converts the
DMEM image (.rodata/.data) into boot-time init code, pass 2 links that code in
front of everything else, the two layouts are compared, and the memory images
(<out>.imem.hex/.imem.mif/.bin/.dmem.hex) are written next to the ELF.
"""
import argparse
import shlex
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import nrv_image  # noqa: E402


def run(cmd):
    r = subprocess.run(cmd)
    if r.returncode != 0:
        print("[nrv_link] command failed: " + " ".join(shlex.quote(c) for c in cmd))
        sys.exit(r.returncode)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--cc", required=True, help="compiler driver used for linking")
    ap.add_argument("--asflags", default="-march=rv32im_zicsr -mabi=ilp32")
    ap.add_argument("--out", required=True, help="output ELF path")
    ap.add_argument("--no-dinit", action="store_true", help="single pass (DMEM preloaded)")
    ap.add_argument("link", nargs=argparse.REMAINDER)
    a = ap.parse_args()
    link = [x for x in a.link if x != "--"]
    out = Path(a.out)
    stem = out.with_suffix("")
    cc = shlex.split(a.cc) if " " in a.cc and not Path(a.cc).exists() else [a.cc]
    asflags = shlex.split(a.asflags)

    if a.no_dinit:
        run(cc + link + ["-o", str(out)])
    else:
        pass1 = Path(str(stem) + ".pass1.elf")
        run(cc + link + ["-o", str(pass1)])
        dinit_s = Path(str(stem) + ".dinit.S")
        dinit_o = Path(str(stem) + ".dinit.o")
        nrv_image.cmd_dinit(str(pass1), str(dinit_s))
        run(cc + asflags + ["-c", str(dinit_s), "-o", str(dinit_o)])
        run(cc + [str(dinit_o)] + link + ["-o", str(out)])
        nrv_image.cmd_compare(str(pass1), str(out))
    nrv_image.cmd_images(str(out), str(stem))
    nrv_image.cmd_size(str(out))


if __name__ == "__main__":
    main()
