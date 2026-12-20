#!/usr/bin/env python3
"""
arduino_compile_check.py -- prove that an Arduino sketch compiles for the NeuralRV LiteX boards
with EXACTLY the flags the Arduino IDE would use (no arduino-cli needed).

It expands arduino/hardware/neuralrv/rv32/{platform.txt,boards.txt} the way the IDE does
(board keys override platform keys, menu.libc.<choice> selects the libc, {placeholders} are
substituted recursively), then runs the recipes: core -> core.a, sketch .ino -> .cpp -> .o,
combine (link) and objcopy (.bin for litex_term).

    python3 litex/arduino_compile_check.py [--board litex_de2_115] [--sketch arduino/examples/Blink]
                                           [--libc picolibc] [--prefix riscv64-unknown-elf-]

--prefix replaces platform.txt's compiler.prefix (riscv-none-elf-, the xPack toolchain the IDE
package uses) with whatever RISC-V gcc is installed; nothing else is changed.
"""
import os
import re
import sys
import glob
import shlex
import argparse
import subprocess
import tempfile

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
PLAT = os.path.join(ROOT, "arduino", "hardware", "neuralrv", "rv32")


def load(path):
    d = {}
    for line in open(path):
        line = line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        k, v = line.split("=", 1)
        d[k.strip()] = v.strip()
    return d


def expand(s, props, depth=0):
    if depth > 20:
        return s
    out = re.sub(r"\{([^{}]+)\}", lambda m: props.get(m.group(1), m.group(0)), s)
    return out if out == s else expand(out, props, depth + 1)


def run(cmd):
    r = subprocess.run(cmd, shell=True, capture_output=True, text=True)
    if r.returncode:
        print(cmd)
        print(r.stdout + r.stderr)
        sys.exit(f"FAILED: {cmd[:120]}...")
    return r.stdout


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--board", default="litex_de2_115")
    ap.add_argument("--sketch", default=os.path.join(ROOT, "arduino", "examples", "Blink"))
    ap.add_argument("--libc", default="picolibc")
    ap.add_argument("--prefix", default="riscv64-unknown-elf-")
    ap.add_argument("--build-path", default=None)
    a = ap.parse_args()

    props = load(os.path.join(PLAT, "platform.txt"))
    boards = load(os.path.join(PLAT, "boards.txt"))
    bp = a.board + "."
    if bp + "name" not in boards:
        sys.exit(f"no board {a.board} in boards.txt")
    menu = f"{bp}menu.libc.{a.libc}."
    for k, v in boards.items():
        if k.startswith(menu):
            props[k[len(menu):]] = v
    for k, v in boards.items():
        if k.startswith(bp) and ".menu." not in "." + k[len(bp):]:
            props[k[len(bp):]] = v
    sketch = os.path.abspath(a.sketch)
    name = os.path.basename(sketch)
    build = a.build_path or tempfile.mkdtemp(prefix=f"ard_{a.board}_")
    os.makedirs(build, exist_ok=True)
    core = os.path.join(PLAT, "cores", props["build.core"])
    variant = os.path.join(PLAT, "variants", props["build.variant"])
    props.update({
        "compiler.prefix": a.prefix, "compiler.path": "", "runtime.ide.version": "10819",
        "build.arch": "RV32", "build.core.path": core, "build.variant.path": variant,
        "build.path": build, "build.project_name": name + ".ino",
        "runtime.platform.path": PLAT, "archive_file_path": os.path.join(build, "core.a"),
        "includes": f'"-I{core}" "-I{variant}"', "build.f_cpu": props.get("build.f_cpu", "50000000UL"),
    })
    print(f"board {a.board}: {props.get('name')}  (core {props['build.core']}, variant {props['build.variant']})")

    def compile_one(src, obj):
        ext = os.path.splitext(src)[1]
        key = {".c": "recipe.c.o.pattern", ".cpp": "recipe.cpp.o.pattern", ".S": "recipe.S.o.pattern"}[ext]
        p = dict(props, source_file=src, object_file=obj)
        run(expand(props[key], p))

    # core (recursive, like the IDE) -> core.a
    objs = []
    srcs = [f for e in ("c", "cpp", "S") for f in glob.glob(os.path.join(core, "**", "*." + e), recursive=True)]
    for s in sorted(srcs):
        o = os.path.join(build, "core_" + os.path.relpath(s, core).replace(os.sep, "_") + ".o")
        compile_one(s, o)
        run(expand(props["recipe.ar.pattern"], dict(props, object_file=o)))
    # sketch: .ino -> .cpp (prototypes are not needed for Blink-style sketches)
    ino = os.path.join(sketch, name + ".ino")
    cpp = os.path.join(build, name + ".ino.cpp")
    with open(cpp, "w") as f:
        f.write("#include <Arduino.h>\n#line 1 \"%s\"\n" % ino + open(ino).read())
    so = cpp + ".o"
    compile_one(cpp, so)
    objs.append(so)
    run(expand(props["recipe.c.combine.pattern"], dict(props, object_files=" ".join(shlex.quote(o) for o in objs))))
    if props.get("recipe.objcopy.hex.pattern"):
        run(expand(props["recipe.objcopy.hex.pattern"], props))
    print(run(f"{a.prefix}size {shlex.quote(os.path.join(build, name + '.ino.elf'))}").strip())
    out = os.path.join(build, props.get("recipe.output.tmp_file", "").replace("{build.project_name}", name + ".ino"))
    out = expand(props.get("recipe.output.tmp_file", ""), props)
    print(f"OK {a.board}: {os.path.join(build, out)} ({os.path.getsize(os.path.join(build, out))} bytes)")


if __name__ == "__main__":
    main()
