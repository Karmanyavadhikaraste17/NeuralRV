#!/usr/bin/env python3
"""
portable.py -- make a LiteX gateware folder self-contained, so that a project generated in
WSL2/Linux opens directly in Quartus (or Vivado) on Windows.

LiteX writes the RTL sources into the .qsf / .tcl with ABSOLUTE paths (the repo's rtl/npu_v2,
the pythondata VexRiscv .v). This copies every such file into <gateware>/src/ and rewrites the
project files to the relative path src/<name>. The .init files are already relative.

    python3 litex/boards/portable.py <build dir>/gateware     (the board scripts call it for you)
"""
import os
import re
import sys
import shutil


def make_portable(gw):
    gw = os.path.abspath(gw)
    src = os.path.join(gw, "src")
    os.makedirs(src, exist_ok=True)
    changed = []
    pats = [
        # Quartus: set_global_assignment -name VERILOG_FILE /abs/x.v -library work
        (r"(-name\s+\w+_FILE\s+)(\S+)", ".qsf"),
        # Vivado: read_verilog {/abs/x.v}   read_xdc {/abs/x.xdc}
        (r"(read_\w+\s+\{)([^}]+)(?=\})", ".tcl"),
    ]
    for fn in sorted(os.listdir(gw)):
        ext = os.path.splitext(fn)[1]
        for rx, want in pats:
            if ext != want:
                continue
            p = os.path.join(gw, fn)
            text = open(p).read()

            def repl(m):
                path = m.group(2).strip('"')
                if not os.path.isabs(path):
                    return m.group(0)
                if os.path.dirname(os.path.abspath(path)) == gw:     # the top-level .v itself
                    return m.group(1) + os.path.basename(path)
                if not os.path.exists(path):
                    return m.group(0)
                name = os.path.basename(path)
                shutil.copy2(path, os.path.join(src, name))
                changed.append(name)
                return m.group(1) + "src/" + name

            new = re.sub(rx, repl, text)
            if new != text:
                open(p, "w").write(new)
    # Quartus on Windows: a .qpf so File > Open Project works, and a .bat for the command line
    for fn in os.listdir(gw):
        if fn.endswith(".qsf"):
            name = fn[:-4]
            with open(os.path.join(gw, name + ".qpf"), "w") as f:
                f.write(f'QUARTUS_VERSION = "20.1"\nPROJECT_REVISION = "{name}"\n')
            with open(os.path.join(gw, "build_quartus.bat"), "w", newline="\r\n") as f:
                f.write(f"@rem Windows: run in a 'Quartus Prime Shell' or with Quartus' bin64 in PATH\n"
                        f"quartus_sh --flow compile {name} || exit /b 1\n"
                        f"@echo bitstream: {name}.sof  (program: quartus_pgm -m jtag -o \"p;{name}.sof\")\n")
        if fn.endswith(".tcl") and fn.startswith("digilent"):
            with open(os.path.join(gw, "build_vivado.bat"), "w", newline="\r\n") as f:
                f.write(f"@rem Windows: run in a 'Vivado Tcl Shell' or with Vivado's bin in PATH\n"
                        f"vivado -mode batch -source {fn} || exit /b 1\n")
    return sorted(set(changed))


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    files = make_portable(sys.argv[1])
    print(f"portable: {len(files)} RTL files copied to {os.path.join(sys.argv[1], 'src')}: {' '.join(files)}")
