code = [
    0x800000b7, # lui x1, 0x80000     (GPIO base)
    0x00000113, # addi x2, x0, 0      (Counter x2 = 0)
    0x0020a023, # sw x2, 0(x1)        (Write x2 to GPIO[0])
    0x00110113, # addi x2, x2, 1      (x2++)
    0x010001b7, # lui x3, 0x01000     (Outer loop count)
    0x01000237, # lui x4, 0x01000     (Inner loop count)
    0xfff20213, # addi x4, x4, -1     (x4--)
    0xfe021ee3, # bne x4, x0, -4      (branch to delay inner loop)
    0xfff18193, # addi x3, x3, -1     (x3--)
    0xfe0198e3, # bne x3, x0, -16     (branch to delay inner)
    0xf0ff006f  # jal x0, -32         (jump to loop)
]

with open('program.hex', 'w') as f:
    for word in code:
        f.write(f"{word:08x}\n")
    # Pad the rest with 0s to 8192 words
    for _ in range(8192 - len(code)):
        f.write("00000000\n")
print('program.hex generated successfully!')
