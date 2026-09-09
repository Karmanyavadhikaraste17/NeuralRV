#!/usr/bin/env python3
"""
Minimal RV32I assembler - just enough to assemble the GPIO demo program.
Supports: lui, addi, andi, ori, sw, lw, beq, bne, jal (as 'j'), and a couple
of pseudo-ops (li for values that fit in 12 or 20 bits, nop).

Usage: python3 assembler.py program.s program.hex
"""
import sys, re

REGS = {f"x{i}": i for i in range(32)}
REGS.update({
    "zero": 0, "ra": 1, "sp": 2, "gp": 3, "tp": 4,
    "t0": 5, "t1": 6, "t2": 7, "s0": 8, "s1": 9,
    "a0": 10, "a1": 11, "a2": 12, "a3": 13, "a4": 14, "a5": 15,
})

def reg(s):
    s = s.strip().rstrip(',')
    if s not in REGS:
        raise ValueError(f"bad register '{s}'")
    return REGS[s]

def imm_val(s, labels=None, pc=None):
    s = s.strip().rstrip(',')
    if labels is not None and s in labels:
        return labels[s] - pc
    return int(s, 0)

def sext_check(val, bits):
    lo, hi = -(1 << (bits - 1)), (1 << (bits - 1)) - 1
    if not (lo <= val <= hi):
        raise ValueError(f"immediate {val} does not fit in {bits} bits")
    return val & ((1 << bits) - 1)

OPCODE = {
    'lui': 0b0110111, 'auipc': 0b0010111, 'jal': 0b1101111, 'jalr': 0b1100111,
    'branch': 0b1100011, 'load': 0b0000011, 'store': 0b0100011,
    'opimm': 0b0010011, 'op': 0b0110011,
}

def r_type(funct7, rs2, rs1, funct3, rd, opcode):
    return (funct7 << 25) | (rs2 << 20) | (rs1 << 15) | (funct3 << 12) | (rd << 7) | opcode

def i_type(imm12, rs1, funct3, rd, opcode):
    imm = sext_check(imm12, 12)
    return (imm << 20) | (rs1 << 15) | (funct3 << 12) | (rd << 7) | opcode

def s_type(imm12, rs2, rs1, funct3, opcode):
    imm = sext_check(imm12, 12)
    imm_11_5 = (imm >> 5) & 0x7F
    imm_4_0 = imm & 0x1F
    return (imm_11_5 << 25) | (rs2 << 20) | (rs1 << 15) | (funct3 << 12) | (imm_4_0 << 7) | opcode

def b_type(imm13, rs2, rs1, funct3, opcode):
    imm = sext_check(imm13, 13)
    assert (imm & 1) == 0, "branch offset must be even"
    b12 = (imm >> 12) & 1
    b10_5 = (imm >> 5) & 0x3F
    b4_1 = (imm >> 1) & 0xF
    b11 = (imm >> 11) & 1
    return (b12 << 31) | (b10_5 << 25) | (rs2 << 20) | (rs1 << 15) | (funct3 << 12) | \
           (b4_1 << 8) | (b11 << 7) | opcode

def u_type(imm20, rd, opcode):
    # imm20 is the raw upper-20-bit field value (already shifted conceptually)
    imm = imm20 & 0xFFFFF
    return (imm << 12) | (rd << 7) | opcode

def j_type(imm21, rd, opcode):
    imm = sext_check(imm21, 21)
    assert (imm & 1) == 0
    b20 = (imm >> 20) & 1
    b10_1 = (imm >> 1) & 0x3FF
    b11 = (imm >> 11) & 1
    b19_12 = (imm >> 12) & 0xFF
    return (b20 << 31) | (b19_12 << 12) | (b11 << 20) | (b10_1 << 21) | (rd << 7) | opcode

FUNCT3_OP = {'add': (0, 0), 'sub': (0, 0x20), 'sll': (1, 0), 'slt': (2, 0),
             'sltu': (3, 0), 'xor': (4, 0), 'srl': (5, 0), 'sra': (5, 0x20),
             'or': (6, 0), 'and': (7, 0),
             'mul': (0, 1), 'div': (4, 1), 'rem': (6, 1)}
FUNCT3_OPIMM = {'addi': 0, 'slti': 2, 'sltiu': 3, 'xori': 4, 'ori': 6, 'andi': 7,
                'slli': 1, 'srli': 5, 'srai': 5}
FUNCT3_LOAD = {'lb': 0, 'lh': 1, 'lw': 2, 'lbu': 4, 'lhu': 5}
FUNCT3_STORE = {'sb': 0, 'sh': 1, 'sw': 2}
FUNCT3_BRANCH = {'beq': 0, 'bne': 1, 'blt': 4, 'bge': 5, 'bltu': 6, 'bgeu': 7}


def expand_pseudo(mnem, args):
    """Expand pseudo-instructions into one or more real instructions (as text)."""
    if mnem == 'li':
        rd, imm_s = args[0], args[1]
        imm = int(imm_s, 0)
        if -2048 <= imm <= 2047:
            return [f"addi {rd}, zero, {imm}"]
        else:
            upper = (imm + 0x800) >> 12  # round for addi sign-extension
            lower = imm - (upper << 12)
            return [f"lui {rd}, {upper & 0xFFFFF}", f"addi {rd}, {rd}, {lower}"]
    if mnem == 'mv':
        return [f"addi {args[0]}, {args[1]}, 0"]
    if mnem == 'nop':
        return ["addi zero, zero, 0"]
    if mnem == 'j':
        return [f"jal zero, {args[0]}"]
    if mnem == 'ret':
        return ["jalr zero, ra, 0"]
    return None


def first_pass(lines):
    """Compute label addresses, expanding pseudo-ops so addresses are exact."""
    addr = 0
    labels = {}
    expanded = []
    for raw in lines:
        line = raw.split('#')[0].strip()
        if not line:
            continue
        if line.endswith(':'):
            labels[line[:-1]] = addr
            continue
        m = re.match(r'^(\w+):\s*(.*)$', line)
        if m and m.group(2) == '':
            labels[m.group(1)] = addr
            continue
        parts = line.replace(',', ' ,').split()
        mnem = parts[0]
        args = ''.join(parts[1:]).split(',')
        args = [a for a in args if a != '']
        pex = expand_pseudo(mnem, args)
        if pex:
            for p in pex:
                expanded.append(p)
                addr += 4
        else:
            expanded.append(line)
            addr += 4
    return expanded, labels


def assemble_line(line, pc, labels):
    parts = line.replace(',', ' ,').split()
    mnem = parts[0].lower()
    args = ''.join(parts[1:]).split(',')
    args = [a for a in args if a != '']

    if mnem == 'lui':
        return u_type(imm_val(args[1]), reg(args[0]), OPCODE['lui'])
    if mnem == 'auipc':
        return u_type(imm_val(args[1]), reg(args[0]), OPCODE['auipc'])
    if mnem == 'jal':
        rd = reg(args[0])
        off = imm_val(args[1], labels, pc)
        return j_type(off, rd, OPCODE['jal'])
    if mnem == 'jalr':
        rd, rs1, off = reg(args[0]), reg(args[1]), imm_val(args[2])
        return i_type(off, rs1, 0, rd, OPCODE['jalr'])
    if mnem in FUNCT3_BRANCH:
        rs1, rs2 = reg(args[0]), reg(args[1])
        off = imm_val(args[2], labels, pc)
        return b_type(off, rs2, rs1, FUNCT3_BRANCH[mnem], OPCODE['branch'])
    if mnem in FUNCT3_LOAD:
        rd = reg(args[0])
        m = re.match(r'(-?\w+)\((\w+)\)', args[1])
        off, rs1 = int(m.group(1), 0), reg(m.group(2))
        return i_type(off, rs1, FUNCT3_LOAD[mnem], rd, OPCODE['load'])
    if mnem in FUNCT3_STORE:
        rs2 = reg(args[0])
        m = re.match(r'(-?\w+)\((\w+)\)', args[1])
        off, rs1 = int(m.group(1), 0), reg(m.group(2))
        return s_type(off, rs2, rs1, FUNCT3_STORE[mnem], OPCODE['store'])
    if mnem in FUNCT3_OPIMM:
        rd, rs1, imm = reg(args[0]), reg(args[1]), imm_val(args[2])
        f3 = FUNCT3_OPIMM[mnem]
        if mnem in ('slli', 'srli', 'srai'):
            funct7 = 0x20 if mnem == 'srai' else 0
            return r_type(funct7, imm & 0x1F, rs1, f3, rd, OPCODE['opimm'])
        return i_type(imm, rs1, f3, rd, OPCODE['opimm'])
    if mnem in FUNCT3_OP:
        rd, rs1, rs2 = reg(args[0]), reg(args[1]), reg(args[2])
        f3, f7 = FUNCT3_OP[mnem]
        return r_type(f7, rs2, rs1, f3, rd, OPCODE['op'])
    if mnem in ('csrrw', 'csrrs', 'csrrc'):
        rd, csr, rs1 = reg(args[0]), int(args[1], 0), reg(args[2])
        f3 = {'csrrw': 1, 'csrrs': 2, 'csrrc': 3}[mnem]
        return i_type(csr, rs1, f3, rd, 0b1110011)
    if mnem == 'mret':
        return 0x30200073
    if mnem == 'ecall':
        return 0x00000073
    raise ValueError(f"unknown mnemonic '{mnem}' in line: {line}")


def assemble(src_lines):
    expanded, labels = first_pass(src_lines)
    words = []
    for pc, line in enumerate(expanded):
        pc4 = pc * 4
        words.append(assemble_line(line, pc4, labels))
    return words, labels


if __name__ == '__main__':
    src_path = sys.argv[1] if len(sys.argv) > 1 else 'program.s'
    out_path = sys.argv[2] if len(sys.argv) > 2 else 'program.hex'
    with open(src_path) as f:
        lines = f.readlines()
    words, labels = assemble(lines)
    with open(out_path, 'w') as f:
        for w in words:
            f.write(f"{w & 0xFFFFFFFF:08x}\n")
    print(f"Assembled {len(words)} instructions -> {out_path}")
    print("Labels:", labels)
