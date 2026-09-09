#!/usr/bin/env python3
"""Tiny RV32I functional emulator, just to sanity-check program.hex against
the GPIO memory map before trusting the Verilog RTL."""
import sys

def s32(x):
    x &= 0xFFFFFFFF
    return x - (1 << 32) if x & 0x80000000 else x

def load_hex(path):
    with open(path) as f:
        return [int(l.strip(), 16) for l in f if l.strip()]

def run(words, sensor_bit_sequence, max_cycles=2_000_000):
    regs = [0] * 32
    pc = 0
    imem = words
    dmem = {}  # byte-addressed sparse RAM
    gpio_dir = 0
    gpio_out = 0
    gpio_out_log = []
    sensor_idx = 0
    cur_sensor = sensor_bit_sequence[0]
    delay_loops_seen = 0

    def rd_word(addr):
        if addr & 0x80000000:
            off = addr & 0xFF
            if off == 0x0: return gpio_dir
            if off == 0x4: return gpio_out
            if off == 0x8:
                # bit8 = sensor, rest 0
                return (cur_sensor & 1) << 8
            return 0
        return dmem.get(addr, 0) | (dmem.get(addr+1,0)<<8) | (dmem.get(addr+2,0)<<16) | (dmem.get(addr+3,0)<<24)

    def wr_word(addr, val, dir_reg_ref):
        nonlocal gpio_dir, gpio_out
        if addr & 0x80000000:
            off = addr & 0xFF
            if off == 0x0:
                gpio_dir = val & 0xFFFFFFFF
            elif off == 0x4:
                gpio_out = val & 0xFFFFFFFF
                gpio_out_log.append(gpio_out & (gpio_dir))
            return
        for i in range(4):
            dmem[addr+i] = (val >> (8*i)) & 0xFF

    cycles = 0
    loop_pc_hits = 0
    while cycles < max_cycles:
        cycles += 1
        instr = imem[pc // 4]
        opcode = instr & 0x7F
        rd = (instr >> 7) & 0x1F
        funct3 = (instr >> 12) & 0x7
        rs1 = (instr >> 15) & 0x1F
        rs2 = (instr >> 20) & 0x1F
        funct7 = (instr >> 25) & 0x7F
        next_pc = pc + 4

        def imm_i(): return s32(instr) >> 20
        def imm_s():
            v = (((instr >> 25) & 0x7F) << 5) | ((instr >> 7) & 0x1F)
            if v & 0x800: v -= 1 << 12
            return v
        def imm_b():
            v = ((instr >> 31) & 1) << 12
            v |= ((instr >> 7) & 1) << 11
            v |= ((instr >> 25) & 0x3F) << 5
            v |= ((instr >> 8) & 0xF) << 1
            if v & 0x1000: v -= 1 << 13
            return v
        def imm_u(): return instr & 0xFFFFF000
        def imm_j():
            v = ((instr >> 31) & 1) << 20
            v |= ((instr >> 12) & 0xFF) << 12
            v |= ((instr >> 20) & 1) << 11
            v |= ((instr >> 21) & 0x3FF) << 1
            if v & 0x100000: v -= 1 << 21
            return v

        if opcode == 0b0110111:  # LUI
            regs[rd] = imm_u() & 0xFFFFFFFF
        elif opcode == 0b0010111:  # AUIPC
            regs[rd] = (pc + imm_u()) & 0xFFFFFFFF
        elif opcode == 0b1101111:  # JAL
            regs[rd] = next_pc & 0xFFFFFFFF
            next_pc = pc + imm_j()
        elif opcode == 0b1100111:  # JALR
            t = (regs[rs1] + imm_i()) & ~1 & 0xFFFFFFFF
            regs[rd] = next_pc & 0xFFFFFFFF
            next_pc = t
        elif opcode == 0b1100011:  # BRANCH
            a, b = s32(regs[rs1]), s32(regs[rs2])
            au, bu = regs[rs1] & 0xFFFFFFFF, regs[rs2] & 0xFFFFFFFF
            taken = {0: a == b, 1: a != b, 4: a < b, 5: a >= b, 6: au < bu, 7: au >= bu}[funct3]
            if taken:
                next_pc = pc + imm_b()
        elif opcode == 0b0000011:  # LOAD
            addr = (regs[rs1] + imm_i()) & 0xFFFFFFFF
            val = rd_word(addr & ~0x3)
            regs[rd] = val & 0xFFFFFFFF
        elif opcode == 0b0100011:  # STORE
            addr = (regs[rs1] + imm_s()) & 0xFFFFFFFF
            wr_word(addr & ~0x3, regs[rs2] & 0xFFFFFFFF, None)
        elif opcode == 0b0010011:  # OP-IMM
            imm = imm_i()
            a = regs[rs1]
            if funct3 == 0: regs[rd] = (a + imm) & 0xFFFFFFFF
            elif funct3 == 2: regs[rd] = 1 if s32(a) < imm else 0
            elif funct3 == 3: regs[rd] = 1 if (a & 0xFFFFFFFF) < (imm & 0xFFFFFFFF) else 0
            elif funct3 == 4: regs[rd] = (a ^ imm) & 0xFFFFFFFF
            elif funct3 == 6: regs[rd] = (a | imm) & 0xFFFFFFFF
            elif funct3 == 7: regs[rd] = (a & imm) & 0xFFFFFFFF
            elif funct3 == 1: regs[rd] = (a << (imm & 0x1F)) & 0xFFFFFFFF
            elif funct3 == 5:
                shamt = imm & 0x1F
                if funct7 == 0x20: regs[rd] = (s32(a) >> shamt) & 0xFFFFFFFF
                else: regs[rd] = (a & 0xFFFFFFFF) >> shamt
        elif opcode == 0b0110011:  # OP
            a, b = regs[rs1], regs[rs2]
            if funct3 == 0: regs[rd] = ((a - b) if funct7 == 0x20 else (a + b)) & 0xFFFFFFFF
            elif funct3 == 1: regs[rd] = (a << (b & 0x1F)) & 0xFFFFFFFF
            elif funct3 == 2: regs[rd] = 1 if s32(a) < s32(b) else 0
            elif funct3 == 3: regs[rd] = 1 if (a & 0xFFFFFFFF) < (b & 0xFFFFFFFF) else 0
            elif funct3 == 4: regs[rd] = (a ^ b) & 0xFFFFFFFF
            elif funct3 == 5:
                shamt = b & 0x1F
                regs[rd] = ((s32(a) >> shamt) if funct7 == 0x20 else ((a & 0xFFFFFFFF) >> shamt)) & 0xFFFFFFFF
            elif funct3 == 6: regs[rd] = (a | b) & 0xFFFFFFFF
            elif funct3 == 7: regs[rd] = (a & b) & 0xFFFFFFFF
        else:
            raise ValueError(f"unimplemented opcode {opcode:07b} at pc={pc}")

        regs[0] = 0
        pc = next_pc & 0xFFFFFFFF

        # stop condition: once we've logged a good number of GPIO_OUT writes
        # under both sensor states, end the test
        if len(gpio_out_log) >= 4:
            break

    return gpio_out_log, gpio_dir


if __name__ == '__main__':
    words = load_hex('program.hex')
    # simulate sensor toggling: emulator ignores time, "sensor" is fixed per run
    print("=== sensor = 1 (pin8 high) ===")
    log, dir_reg = run(words, [1])
    print("GPIO_DIR =", hex(dir_reg), " GPIO_OUT writes (masked by DIR):", [hex(x) for x in log])

    print("=== sensor = 0 (pin8 low) ===")
    log2, dir_reg2 = run(words, [0])
    print("GPIO_DIR =", hex(dir_reg2), " GPIO_OUT writes (masked by DIR):", [hex(x) for x in log2])
