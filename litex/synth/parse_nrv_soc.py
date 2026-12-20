#!/usr/bin/env python3
"""parse_nrv_soc.py OUTDIR -- summarise yosys 'stat' logs of yosys_nrv_soc.sh into markdown."""
import os
import re
import sys


def last_stat(path):
    if not os.path.exists(path):
        return None
    txt = open(path, errors="replace").read()
    blocks = txt.split("Printing statistics.")
    if len(blocks) < 2:
        return None
    blk = blocks[-1]
    # prefer the design-hierarchy total if present
    if "=== design hierarchy ===" in blk:
        blk = blk.split("=== design hierarchy ===")[1]
    cells = {}
    for m in re.finditer(r"^\s+(\$?[A-Za-z_][\w$]*)\s+(\d+)\s*$", blk, re.M):
        cells[m.group(1)] = cells.get(m.group(1), 0) + int(m.group(2))
    return cells


def c4e(cells):
    lut = sum(v for k, v in cells.items() if "lcell_comb" in k or re.match(r"\$lut", k))
    ff = sum(v for k, v in cells.items() if k.lower().startswith("dff"))
    ram = sum(v for k, v in cells.items() if "altsyncram" in k or "ram_block" in k or k.startswith("$__") and "M9K" in k)
    mul = sum(v for k, v in cells.items() if "mac" in k.lower() or "$mul" in k)
    return lut, ff, ram, mul


def x7(cells):
    lut = sum(v for k, v in cells.items() if re.match(r"LUT\d$", k))
    ff = sum(v for k, v in cells.items() if re.match(r"FD[A-Z]*$", k))
    bram = sum(v for k, v in cells.items() if k.startswith("RAMB18")) / 2 + \
        sum(v for k, v in cells.items() if k.startswith("RAMB36"))
    lutram = sum(v for k, v in cells.items() if k.startswith("RAM") and not k.startswith("RAMB"))
    dsp = sum(v for k, v in cells.items() if k.startswith("DSP48"))
    carry = cells.get("CARRY4", 0)
    return lut, ff, bram, dsp, lutram, carry


def main():
    out = sys.argv[1]
    print("# nrv_soc resource ESTIMATES (yosys generic synthesis, not Quartus/Vivado results)\n")
    print("Produced by `litex/synth/yosys_nrv_soc.sh` (Yosys 0.33) from the Verilog LiteX generates for")
    print("`boards/de2_115_nrv.py` and `boards/arty_nrv.py`. Vendor PLL/DDIO cells are black boxes.\n")
    print("## Cyclone IV E (`synth_intel -family cycloneive`)\n")
    print("| design | LUT4 (lcell_comb) | FFs | M9K (altsyncram) | mult cells |")
    print("|---|---:|---:|---:|---:|")
    for n, label in [("c4e_vexriscv_fullcfu", "VexRiscv full+cfu (CPU only)"),
                     ("c4e_npu_loose", "npu_v2 loose port: nrv_vmm_axil (N=4, 1 KB WMEM default)"),
                     ("c4e_npu_tight", "npu_v2 tight port: Cfu (nrv_vmm_cfu, 1 KB WBUF)"),
                     ("c4e_nrv_soc_de2_115", "**whole nrv_soc on DE2-115** (both ports, 4 KB WMEM, SDRAM ctrl, BIOS ROM)")]:
        c = last_stat(os.path.join(out, n + ".log"))
        if c is None:
            print(f"| {label} | n/a | | | |")
            continue
        lut, ff, ram, mul = c4e(c)
        print(f"| {label} | {lut} | {ff} | {ram} | {mul} |")
    print("\n## Artix-7 (`synth_xilinx -family xc7`)\n")
    print("| design | LUT6 | FFs | BRAM (36k eq.) | DSP48E1 | LUTRAM cells | CARRY4 |")
    print("|---|---:|---:|---:|---:|---:|---:|")
    for n, label in [("x7_vexriscv_fullcfu", "VexRiscv full+cfu (CPU only)"),
                     ("x7_npu_loose", "npu_v2 loose port: nrv_vmm_axil"),
                     ("x7_npu_tight", "npu_v2 tight port: Cfu"),
                     ("x7_nrv_soc_arty", "**whole nrv_soc on Arty A7** (both ports, DDR3 LiteDRAM, BIOS ROM)")]:
        c = last_stat(os.path.join(out, n + ".log"))
        if c is None:
            print(f"| {label} | n/a | | | | | |")
            continue
        lut, ff, bram, dsp, lr, cy = x7(c)
        print(f"| {label} | {lut} | {ff} | {bram:g} | {dsp} | {lr} | {cy} |")


if __name__ == "__main__":
    main()
