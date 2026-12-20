#!/usr/bin/env python3
"""Convert a flat binary (objcopy -O binary) into a $readmemh word image.

One 32-bit little-endian word per line, padded with zeros to --words entries.
This is the format imem.v / data_mem.v expect (FIRMWARE_HEX / DMEM_INIT_HEX).
Usage: elf2hex.py input.bin output.hex [--words 8192] [--lanes]

--lanes also writes output.hex.lane0 .. .lane3 (one byte per line, lane0 = bits 7:0):
the DMEM initialisation files of the Quartus block-RAM path of rtl/data_mem.v
(`define NEURALRV_QUARTUS_BRAM, four 8-bit RAM lanes). Library use: write_lanes(hex).
"""
import argparse, sys


def write_lanes(hex_path, words=None):
    """Split a 32-bit-per-line $readmemh image into four 8-bit lane files."""
    ws = [ln.strip() for ln in open(hex_path).read().split() if ln.strip() and not ln.startswith("@")]
    if words:
        ws += ["0"] * (words - len(ws))
    vals = [int(w, 16) for w in ws]
    for lane in range(4):
        with open(f"{hex_path}.lane{lane}", "w") as f:
            f.write("".join(f"{(v >> (8 * lane)) & 0xFF:02x}\n" for v in vals))
    return [f"{hex_path}.lane{i}" for i in range(4)]


ap = argparse.ArgumentParser()
ap.add_argument("bin")
ap.add_argument("hex")
ap.add_argument("--words", type=int, default=8192)
ap.add_argument("--lanes", action="store_true", help="also write <hex>.lane0..3 (Quartus DMEM lanes)")
a = ap.parse_args()
data = open(a.bin, "rb").read()
data += b"\x00" * ((4 - len(data) % 4) % 4)
n = len(data) // 4
if n > a.words:
    sys.exit(f"elf2hex: image is {n} words, memory only {a.words}")
with open(a.hex, "w") as f:
    for i in range(a.words):
        w = int.from_bytes(data[4 * i:4 * i + 4], "little") if i < n else 0
        f.write(f"{w:08x}\n")
print(f"elf2hex: {n} words used of {a.words} -> {a.hex}")
if a.lanes:
    print("elf2hex: lanes -> " + ", ".join(write_lanes(a.hex, a.words)))
