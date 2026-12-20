
with open('rtl/axi4_interconnect.v', 'r') as f:
    lines = f.readlines()

lines[0] = '\	imescale 1ns / 1ps\n'

with open('rtl/axi4_interconnect.v', 'w') as f:
    f.writelines(lines)

