#!/usr/bin/env python3
"""
flash_jtag.py - put a NeuralRV program on the DE2-115 through Quartus + USB-Blaster.

    python sdk/tools/flash_jtag.py --hex sdk/build/blink/blink.imem.hex
    python sdk/tools/flash_jtag.py --hex app.imem.hex --project synth/NeuralRV_DE2_115 --full

What it does (the IMEM is a $readmemh-initialised block RAM, there is no flash):
  1. copies <app>.imem.hex to the FIRMWARE_HEX path the Quartus project uses
     (read from `set_parameter -name FIRMWARE_HEX` in the .qsf, relative to synth/);
     and writes the four DMEM byte-lane files <FIRMWARE_HEX>.lane0..3 used by the
     Quartus block-RAM path of rtl/data_mem.v (`define NEURALRV_QUARTUS_BRAM);
  2. fast path: overwrites the inferred-RAM init files Quartus keeps in db/
     (*imem*.hdl.mif: 32-bit; *data_mem*.hdl.mif: 32-bit, or WIDTH=8 per byte lane
     with NEURALRV_QUARTUS_BRAM - the lane is taken from the RAM name "mem_laneN" or,
     failing that, by matching the old contents) with the new image, then runs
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


def read_words(hex_path):
    return [int(w, 16) for w in Path(hex_path).read_text().split() if w.strip() and not w.startswith("@")]


def write_lanes(hex_path, words):
    """<hex>.lane0..3: one byte per line (lane0 = bits 7:0), for rtl/data_mem.v NEURALRV_QUARTUS_BRAM."""
    for lane in range(4):
        Path(f"{hex_path}.lane{lane}").write_text("".join(f"{(w >> (8 * lane)) & 0xFF:02x}\n" for w in words))


def mif_header(mif_path):
    """(WIDTH, DEPTH) of an existing Quartus .mif."""
    t = Path(mif_path).read_text(errors="replace")[:400]
    w = re.search(r"WIDTH\s*=\s*(\d+)", t)
    d = re.search(r"DEPTH\s*=\s*(\d+)", t)
    return (int(w.group(1)) if w else 32), (int(d.group(1)) if d else 8192)


def mif_values(mif_path):
    vals = {}
    for m in re.finditer(r"^\s*([0-9A-Fa-f]+)\s*:\s*([0-9A-Fa-f]+)\s*;", Path(mif_path).read_text(errors="replace"), re.M):
        vals[int(m.group(1), 16)] = int(m.group(2), 16)
    return vals


def write_mif(mif_path, values, width, depth):
    digits = (width + 3) // 4
    with open(mif_path, "w", newline="\n") as f:
        f.write(f"WIDTH={width};\nDEPTH={depth};\nADDRESS_RADIX=HEX;\nDATA_RADIX=HEX;\nCONTENT BEGIN\n")
        for i in range(depth):
            v = values[i] if i < len(values) else 0
            f.write(f"    {i:04X} : {v:0{digits}X};\n")
        f.write("END;\n")


def hex_to_mif(hex_path, mif_path, depth=None, old_words=None):
    """Rewrite one inferred-RAM .hdl.mif with the image; byte-lane aware (WIDTH=8)."""
    width, mdepth = mif_header(mif_path)
    depth = mdepth if depth is None else depth
    words = read_words(hex_path)
    if width == 32:
        write_mif(mif_path, words, 32, depth)
        return "32-bit"
    if width != 8:
        raise SystemExit(f"[flash_jtag] {mif_path.name}: WIDTH={width} not supported - use --full")
    m = re.search(r"lane_?([0-3])", mif_path.name, re.I)
    lane = int(m.group(1)) if m else None
    if lane is None and old_words is not None:            # identify the lane by its old contents
        cur = mif_values(mif_path)
        scores = [sum(1 for i, w in enumerate(old_words[:depth]) if cur.get(i, 0) == (w >> (8 * k)) & 0xFF)
                  for k in range(4)]
        best = max(range(4), key=lambda k: scores[k])
        if scores.count(scores[best]) == 1:
            lane = best
    if lane is None:
        raise SystemExit(f"[flash_jtag] cannot tell which byte lane {mif_path.name} holds - use --full")
    write_mif(mif_path, [(w >> (8 * lane)) & 0xFF for w in words], 8, depth)
    return f"byte lane {lane}"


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
    ap.add_argument("--dmem", default=None,
                    help="<app>.dmem.hex for DINIT=0 programs: initialises DMEM (lane files and data_mem "
                         "MIFs) instead of the IMEM image (needs NEURALRV_QUARTUS_BRAM in the .qsf)")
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
    old_words = read_words(dest) if dest.exists() else None
    shutil.copyfile(a.hex, dest)
    dmem_src = Path(a.dmem) if a.dmem else dest
    write_lanes(dest, read_words(dmem_src))            # data_mem.v reads <FIRMWARE_HEX>.laneN
    print(f"[flash_jtag] {a.hex} -> {dest} (+ .lane0..3 for the Quartus DMEM lanes)")

    if a.full:
        run([tool(a.quartus_bin, "quartus_sh"), "--flow", "compile", pname, "-c", rev], pdir)
    else:
        mifs = [p for p in (pdir / "db").glob("*.hdl.mif")
                if re.search(r"imem|data_mem|dmem", p.name, re.I)] if (pdir / "db").exists() else []
        if not mifs:
            print("[flash_jtag] no inferred-RAM .hdl.mif in db/ (project never compiled?) -> full compile")
            run([tool(a.quartus_bin, "quartus_sh"), "--flow", "compile", pname, "-c", rev], pdir)
        else:
            for m in mifs:                     # IMEM and the DMEM mirror both get the image
                src = dmem_src if re.search(r"data_mem|dmem", m.name, re.I) else dest
                kind = hex_to_mif(src, m, None, old_words)
                print(f"[flash_jtag] updated {m.name} ({kind})")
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
