#!/usr/bin/env python3
"""
flash_jtag.py - put a NeuralRV program on the DE2-115 through Quartus + USB-Blaster.

    python sdk/tools/flash_jtag.py --hex sdk/build/blink/blink.imem.hex
    python sdk/tools/flash_jtag.py --hex app.imem.hex --project synth/NeuralRV_DE2_115 --full

What it does (the IMEM is a $readmemh-initialised block RAM, there is no flash):
  1. copies <app>.imem.hex to the FIRMWARE_HEX path the Quartus project uses
     (read from `set_parameter -name FIRMWARE_HEX` in the .qsf, relative to synth/);
  2. fast path: overwrites the inferred-RAM init files Quartus keeps in db/
     (*imem*.hdl.mif, *data_mem*/dmem*.hdl.mif) with the new image, then runs
     `quartus_cdb --update_mif` + `quartus_asm` (seconds, no re-synthesis);
     --full instead runs the complete `quartus_sh --flow compile` (minutes);
  3. `quartus_pgm -c <cable> -m JTAG -o p;<sof>` programs the FPGA (volatile:
     the design is lost at power-off; use a .pof/AS mode for persistence).

Requires Quartus Prime (Lite) bin directory on PATH or --quartus-bin.
Checks that the .qsf CLK_HZ matches the CLK_HZ the program was built for (--clk).
"""
import argparse
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))


def qsf_param(qsf_text, name):
    m = re.search(r'set_parameter\s+-name\s+' + name + r'\s+"?([^"\s]+)"?', qsf_text)
    return m.group(1) if m else None


def hex_to_mif(hex_path, mif_path, depth):
    old_hdr = Path(mif_path).read_text(errors="replace") if Path(mif_path).exists() else ""
    w_m = re.search(r"WIDTH\s*=\s*(\d+)\s*;", old_hdr)
    width = int(w_m.group(1)) if w_m else 32
    lane_m = re.search(r"\.ram(\d+)_", Path(mif_path).name)
    lane = int(lane_m.group(1)) if (width == 8 and lane_m) else 0

    words = [ln.strip() for ln in Path(hex_path).read_text().split() if ln.strip() and not ln.startswith("@")]
    words += ["00000000"] * max(0, depth - len(words))
    with open(mif_path, "w", newline="\n") as f:
        f.write(f"WIDTH={width};\nDEPTH={depth};\nADDRESS_RADIX=HEX;\nDATA_RADIX=HEX;\nCONTENT BEGIN\n")
        for i, w in enumerate(words[:depth]):
            if width == 8:
                val = (int(w, 16) >> (8 * lane)) & 0xFF
                f.write(f"    {i:04X} : {val:02X};\n")
            else:
                f.write(f"    {i:04X} : {w.upper()};\n")
        f.write("END;\n")


def tool(qbin, name):
    exe = name + (".exe" if os.name == "nt" else "")
    if qbin:
        return str(Path(qbin) / exe)
    found = shutil.which(name)
    if not found:
        raise SystemExit(f"[flash_jtag] {name} not found: add Quartus bin to PATH or pass --quartus-bin")
    return found


def run(cmd, cwd):
    print("[flash_jtag] $ " + " ".join(cmd))
    r = subprocess.run(cmd, cwd=cwd)
    if r.returncode:
        raise SystemExit(f"[flash_jtag] failed ({r.returncode}): {cmd[0]}")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--hex", required=True, help="<app>.imem.hex from the SDK build")
    ap.add_argument("--project", default=str(HERE.parent.parent / "synth" / "NeuralRV_DE2_115"),
                    help="Quartus project path without extension (default synth/NeuralRV_DE2_115)")
    ap.add_argument("--revision", default=None, help="revision name (default: project name)")
    ap.add_argument("--cable", default="USB-Blaster", help='JTAG cable, e.g. "USB-Blaster [USB-0]"')
    ap.add_argument("--quartus-bin", default=os.environ.get("QUARTUS_BIN"))
    ap.add_argument("--full", action="store_true", help="full compile instead of MIF update")
    ap.add_argument("--no-program", action="store_true", help="update the .sof only")
    ap.add_argument("--clk", type=int, default=None, help="CLK_HZ the program was built with (check)")
    a = ap.parse_args()

    proj = Path(a.project)
    pdir, pname = proj.parent, proj.name
    rev = a.revision or pname
    qsf = pdir / f"{rev}.qsf"
    if not qsf.exists():
        raise SystemExit(f"[flash_jtag] {qsf} not found")
    text = qsf.read_text(errors="replace")
    fw = qsf_param(text, "FIRMWARE_HEX") or "program.hex"
    clk = qsf_param(text, "CLK_HZ")
    if a.clk and clk and int(clk) != a.clk:
        print(f"[flash_jtag] WARNING: program built for CLK_HZ={a.clk} but {qsf.name} sets CLK_HZ={clk}")
    dest = (pdir / fw).resolve()
    dest.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(a.hex, dest)
    print(f"[flash_jtag] {a.hex} -> {dest}")

    if a.full:
        run([tool(a.quartus_bin, "quartus_sh"), "--flow", "compile", pname, "-c", rev], pdir)
    else:
        mifs = [p for p in (pdir / "db").glob("*.hdl.mif")
                if re.search(r"imem|data_mem|dmem", p.name, re.I)] if (pdir / "db").exists() else []
        if not mifs:
            print("[flash_jtag] no inferred-RAM .hdl.mif in db/ (project never compiled?) -> full compile")
            run([tool(a.quartus_bin, "quartus_sh"), "--flow", "compile", pname, "-c", rev], pdir)
        else:
            for m in mifs:
                hex_to_mif(dest, m, 8192)          # IMEM and DMEM mirror both get the image
                print(f"[flash_jtag] updated {m.name}")
            run([tool(a.quartus_bin, "quartus_cdb"), pname, "-c", rev, "--update_mif"], pdir)
            run([tool(a.quartus_bin, "quartus_asm"), pname, "-c", rev], pdir)

    if a.no_program:
        return 0
    sofs = sorted(list(pdir.glob(f"{rev}.sof")) + list((pdir / "output_files").glob(f"{rev}.sof")),
                  key=lambda p: p.stat().st_mtime)
    if not sofs:
        raise SystemExit("[flash_jtag] no .sof produced")
    run([tool(a.quartus_bin, "quartus_pgm"), "-c", a.cable, "-m", "JTAG", "-o", f"p;{sofs[-1]}"], pdir)
    print("[flash_jtag] done - the board is running the new program")
    return 0


if __name__ == "__main__":
    sys.exit(main())
