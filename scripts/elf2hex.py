#!/usr/bin/env python3
"""Convert a flat binary (objcopy -O binary) into a $readmemh word image.

One 32-bit little-endian word per line, padded with zeros to --words entries.
This is the format imem.v / data_mem.v expect (FIRMWARE_HEX / DMEM_INIT_HEX).
Usage: elf2hex.py input.bin output.hex [--words 8192]
"""
import argparse, sys

ap = argparse.ArgumentParser()
ap.add_argument("bin")
ap.add_argument("hex")
ap.add_argument("--words", type=int, default=8192)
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
