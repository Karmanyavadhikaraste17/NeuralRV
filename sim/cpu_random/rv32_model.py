"""Random RV32IM_Zicsr programs and an instruction-set model to compare the RTL with.

The model is written from the ISA manual and shares no code with the project. Programs end by construction:
forward branches and jumps, counted backward loops only. Register use:
  x3 jump temporary   x4 loop counter   x8, x9 data bases   x28 side-effect port   x30, x31 trap handler   others: random data
The port at 0x80001000 makes repeated or lost bus accesses visible: writes are counted and hashed, every read of
0x80001004 returns the next number of a sequence.
"""
M = 0xFFFFFFFF
PORT_W, PORT_R = 0x80001000, 0x80001004
WFI = 0x10500073


def signed(x):
    x &= M
    return x - (1 << 32) if x >> 31 else x


# ---------------------------------------------------------------- encoders
def enc_r(f7, rs2, rs1, f3, rd, op=0x33): return f7 << 25 | rs2 << 20 | rs1 << 15 | f3 << 12 | rd << 7 | op
def enc_i(imm, rs1, f3, rd, op=0x13): return (imm & 0xFFF) << 20 | rs1 << 15 | f3 << 12 | rd << 7 | op
def enc_s(imm, rs2, rs1, f3): return (imm >> 5 & 0x7F) << 25 | rs2 << 20 | rs1 << 15 | f3 << 12 | (imm & 0x1F) << 7 | 0x23
def enc_csrw(csr, rs1): return csr << 20 | rs1 << 15 | 1 << 12 | 0x73


def enc_b(imm, rs2, rs1, f3):
    return ((imm >> 12 & 1) << 31 | (imm >> 5 & 0x3F) << 25 | rs2 << 20 | rs1 << 15 | f3 << 12
            | (imm >> 1 & 0xF) << 8 | (imm >> 11 & 1) << 7 | 0x63)


def enc_j(imm, rd):
    return (imm >> 20 & 1) << 31 | (imm >> 1 & 0x3FF) << 21 | (imm >> 11 & 1) << 20 | (imm >> 12 & 0xFF) << 12 | rd << 7 | 0x6F


def enc_li(rd, v):
    v &= M
    lo = v & 0xFFF
    lo = lo - 4096 if lo >> 11 else lo
    return [(v - lo) & 0xFFFFF000 | rd << 7 | 0x37, enc_i(lo, rd, 0, rd)]


# ---------------------------------------------------------------- model
def muldiv(f3, a, b):
    sa, sb = signed(a), signed(b)
    if f3 == 0: return sa * sb & M
    if f3 == 1: return sa * sb >> 32 & M
    if f3 == 2: return sa * b >> 32 & M
    if f3 == 3: return a * b >> 32 & M
    if f3 == 4:
        if b == 0: return M
        q = abs(sa) // abs(sb)
        return (-q if (sa < 0) != (sb < 0) else q) & M
    if f3 == 5: return M if b == 0 else a // b
    if f3 == 6:
        if b == 0: return a
        r = abs(sa) % abs(sb)
        return (-r if sa < 0 else r) & M
    return a if b == 0 else a % b


def alu(f3, f7, a, b):
    if f7 == 1:
        return muldiv(f3, a, b)
    sh = b & 31
    return [a - b if f7 == 0x20 else a + b, a << sh, int(signed(a) < signed(b)), int(a < b), a ^ b,
            signed(a) >> sh if f7 == 0x20 else a >> sh, a | b, a & b][f3] & M


class Model:
    def __init__(self, prog, pc):
        self.p, self.pc, self.x, self.mem, self.n, self.scratch = prog, pc, [0] * 32, {}, 0, 0
        self.port_writes, self.port_hash, self.port_reads = 0, 1, 0

    def byte(self, a):
        return self.mem.get(a & 0x7FFF, 0)

    def word(self, a):
        return sum(self.byte(a + k) << 8 * k for k in range(4))

    def run(self, limit=400000):
        """Runs to the final `j .`; True if it got there."""
        x = self.x
        while self.n < limit:
            pc, w = self.pc, self.p[self.pc >> 2]
            op, rd, f3, r1, r2, f7 = w & 0x7F, w >> 7 & 31, w >> 12 & 7, w >> 15 & 31, w >> 20 & 31, w >> 25
            a, b, imm, nxt, v = x[r1], x[r2], signed(w) >> 20, pc + 4, None
            self.n += 1
            if op == 0x33:
                v = alu(f3, f7, a, b)
            elif op == 0x13:
                v = alu(f3, f7 if f3 in (1, 5) else 0, a, r2 if f3 in (1, 5) else imm & M)
            elif op == 0x37:
                v = w & 0xFFFFF000
            elif op == 0x17:
                v = pc + (w & 0xFFFFF000)
            elif op == 0x6F:
                o = (w >> 31) << 20 | (w >> 12 & 0xFF) << 12 | (w >> 20 & 1) << 11 | (w >> 21 & 0x3FF) << 1
                if o == 0:
                    return True
                v, nxt = nxt, pc + (o - (1 << 21) if o >> 20 else o)
            elif op == 0x67:
                v, nxt = nxt, a + imm & ~1 & M
            elif op == 0x63:
                o = (w >> 31) << 12 | (w >> 7 & 1) << 11 | (w >> 25 & 0x3F) << 5 | (w >> 8 & 0xF) << 1
                if {0: a == b, 1: a != b, 4: signed(a) < signed(b), 5: signed(a) >= signed(b), 6: a < b, 7: a >= b}[f3]:
                    nxt = pc + (o - (1 << 13) if o >> 12 else o)
            elif op == 0x03:
                ad = a + imm & M
                if ad == PORT_R:
                    self.port_reads += 1
                    v = self.port_reads * 0x01010101 & M
                else:
                    size = 1 << (f3 & 3)
                    v = sum(self.byte(ad + k) << 8 * k for k in range(size))
                    if f3 < 2 and v >> (8 * size - 1):
                        v |= M << 8 * size & M
            elif op == 0x23:
                i = f7 << 5 | rd
                ad = a + (i - 4096 if i >> 11 else i) & M
                if ad == PORT_W:
                    self.port_writes += 1
                    self.port_hash = self.port_hash * 31 + b & M
                else:
                    for k in range(1 << f3):
                        self.mem[ad + k & 0x7FFF] = b >> 8 * k & 255
            elif op == 0x73 and w != WFI:                       # mscratch only
                src, v = r1 if f3 & 4 else a, self.scratch
                if f3 & 3 == 1:
                    self.scratch = src
                elif r1:
                    self.scratch = v | src if f3 & 3 == 2 else v & ~src & M
            elif op != 0x0F and w != WFI:
                raise ValueError(f"model: opcode {op:#x} at {pc:#x}")
            if v is not None and rd:
                x[rd] = v & M
            self.pc = nxt
        return False


# ---------------------------------------------------------------- generator
def generate(rng, length, wfi=False):
    regs = [i for i in range(1, 32) if i not in (3, 4, 8, 9, 28, 30, 31)]
    p, recent = [], [1, 2, 5]
    for r in regs:
        p += enc_li(r, rng.choice([rng.getrandbits(32), rng.getrandbits(8), 0, M, 0x80000000, 1, rng.getrandbits(4)]))
    p += enc_li(8, 0x20001000) + enc_li(9, 0x20001400 if rng.random() < .5 else 0x20001800) + enc_li(28, PORT_W)

    def reg():                                                   # mostly a recent result: dense dependencies
        return rng.choice(recent[-3:]) if rng.random() < .6 else rng.choice(regs + [0])

    def one():
        k, rd = rng.random(), rng.choice(regs) if rng.random() < .95 else 0
        if rng.random() < .35:
            rd = rng.choice(recent[-3:])
        if k < .26:
            f3 = rng.randrange(8)
            p.append(enc_r(0x20 if f3 in (0, 5) and rng.random() < .4 else 0, reg(), reg(), f3, rd))
        elif k < .40:
            f3 = rng.randrange(8)
            imm = rng.randrange(32) | (0x400 if f3 == 5 and rng.random() < .5 else 0) if f3 in (1, 5) else rng.randrange(-2048, 2048)
            p.append(enc_i(imm, reg(), f3, rd))
        elif k < .47:
            p.append(enc_r(1, reg(), reg(), rng.randrange(4), rd))
        elif k < .55:
            p.append(enc_r(1, reg(), reg(), rng.randrange(4, 8), rd))
        elif k < .69:
            f3 = rng.choice([0, 1, 2, 2, 2, 4, 5])
            p.append(enc_i(rng.randrange(0, rng.choice([64, 512]), 1 << (f3 & 3)), rng.choice([8, 8, 9]), f3, rd, 0x03))
        elif k < .72:
            p.append(enc_i(4, 28, 2, rd, 0x03))                  # side-effect read
        elif k < .84:
            f3 = rng.choice([0, 1, 2, 2, 2])
            p.append(enc_s(rng.randrange(0, rng.choice([64, 512]), 1 << f3), reg(), rng.choice([8, 8, 9]), f3))
            return
        elif k < .87:
            p.append(enc_s(0, reg(), 28, 2))                     # side-effect write
            return
        elif k < .90:
            p.append(rng.getrandbits(20) << 12 | rd << 7 | rng.choice([0x37, 0x17]))
        elif k < .93:
            f3 = rng.choice([1, 2, 3, 5, 6, 7])
            p.append(0x340 << 20 | (rng.randrange(32) if f3 & 4 else reg()) << 15 | f3 << 12 | rd << 7 | 0x73)
        else:
            p.append(WFI if wfi and k < .94 else rng.choice([0x0000000F, 0x13]))
            return
        if rd:
            recent.append(rd)

    while len(p) < length:
        k, skip = rng.random(), rng.randrange(1, 6)
        if k < .72:
            one()
            continue
        if k < .86:
            p.append(enc_b(4 * (skip + 1), reg(), reg(), rng.choice([0, 1, 4, 5, 6, 7])))
        elif k < .91:
            p.append(enc_j(4 * (skip + 1), rng.choice(regs + [0])))
        elif k < .95:
            p += [3 << 7 | 0x17, enc_i(4 * (2 + skip), 3, 0, rng.choice(regs), 0x67)]
        else:
            p.append(enc_i(rng.randrange(2, 5), 0, 0, 4))
            start = len(p)
            for _ in range(rng.randrange(2, 14)):
                one()
            p.append(enc_i(-1, 4, 0, 4))
            p.append(enc_b(4 * (start - len(p)), 0, 4, 1))
            continue
        for _ in range(skip):
            one()
    p += [enc_s(0x600 + 4 * r, r, 8, 2) for r in range(1, 32)]   # all registers to 0x20001600..
    p += enc_li(3, 0x20000FFC) + enc_li(4, 0x600D0001) + [enc_s(0, 4, 3, 2), 0x0000006F]
    return p
