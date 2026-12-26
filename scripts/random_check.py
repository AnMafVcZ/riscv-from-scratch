#!/usr/bin/env python3
"""Random programs on the RTL against a small reference model.

  scripts/random_check.py [--count 3000] [--seed 1] [--jobs 4] [--sim PATH] [--plain]

Every program is a few hundred random RV32I instructions full of hazards:
load-use pairs, back-to-back dependencies, taken and untaken branches, loops,
jumps, CSR reads and writes, x0 as destination. Most also contain traps
(ecall, ebreak, illegal words, misaligned loads, stores and jumps), and a third
run under a timer interrupt that fires every few cycles. At the end all
registers, the data area and a running log of every trap (mcause, mtval, mepc)
must match the model.

--plain leaves out traps, interrupts and minstret (for older cores).

The model below was written from the spec, separately from the RTL, but by the
same author as the RTL fixes. It is not Spike: a misreading of the spec that is
in both places would not show up here.
"""
import argparse, os, random, subprocess, sys, tempfile
from itertools import repeat
from concurrent.futures import ProcessPoolExecutor

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
M32 = 0xffffffff
BASE = 0x80000000
DATA = BASE + 0x8000            # 2 KB of random data, s0 points at its middle
DATA_WORDS = 512
SAVE = 0xfffff800               # reached as -2048(x0): handler scratch + results
TOHOST = SAVE + 0x400
S0, S1 = 8, 9                   # s0 = data pointer, s1 = loop counter: never rd

sx = lambda v, n: (v & ((1 << n) - 1)) - ((v >> (n - 1) & 1) << n)

# ── encoders ─────────────────────────────────────────────────────────
def R(f7, rs2, rs1, f3, rd, op=0x33): return f7 << 25 | rs2 << 20 | rs1 << 15 | f3 << 12 | rd << 7 | op
def I(imm, rs1, f3, rd, op=0x13): return (imm & 0xfff) << 20 | rs1 << 15 | f3 << 12 | rd << 7 | op
def S(imm, rs2, rs1, f3): return (imm >> 5 & 0x7f) << 25 | rs2 << 20 | rs1 << 15 | f3 << 12 | (imm & 31) << 7 | 0x23
def B(imm, rs2, rs1, f3): return ((imm >> 12 & 1) << 31 | (imm >> 5 & 63) << 25 | rs2 << 20 | rs1 << 15 |
                                  f3 << 12 | (imm >> 1 & 15) << 8 | (imm >> 11 & 1) << 7 | 0x63)
def U(imm, rd, op): return imm & 0xfffff000 | rd << 7 | op
def J(imm, rd): return ((imm >> 20 & 1) << 31 | (imm >> 1 & 0x3ff) << 21 | (imm >> 11 & 1) << 20 |
                        (imm >> 12 & 0xff) << 12 | rd << 7 | 0x6f)
def li(rd, v): return [U(v + 0x800, rd, 0x37), I(v, rd, 0, rd)]
def csr(f3, addr, src, rd): return I(addr, src, f3, rd, 0x73)
MSTATUS, MIE, MTVEC, MSCRATCH, MEPC, MCAUSE, MTVAL = 0x300, 0x304, 0x305, 0x340, 0x341, 0x342, 0x343
MCYCLE, MINSTRET, TIME, MTIMECMP, MTIMECMPH = 0xb00, 0xb02, 0xc01, 0x321, 0x322

# ── random program ───────────────────────────────────────────────────
def generate(rng, plain):
    recent = [0] * 4                                # last destinations, to force hazards
    def rd():
        r = rng.choice([x for x in range(32) if x not in (S0, S1)]) if rng.random() > .08 else 0
        recent.pop(0); recent.append(r); return r
    def rs(): return rng.choice(recent) if rng.random() < .7 else rng.randrange(32)
    irq = not plain and rng.random() < .33
    traps = not plain and rng.random() < .7

    def alu():
        if rng.random() < .5:
            f3 = rng.randrange(8); a, b = rs(), rs()
            return [R(0x20 if f3 in (0, 5) and rng.random() < .5 else 0, b, a, f3, rd())]
        f3 = rng.randrange(8); a = rs(); imm = rng.randrange(4096)
        if f3 in (1, 5): imm = imm & 31 | (0x400 if f3 == 5 and rng.random() < .5 else 0)
        return [I(imm, a, f3, rd())]
    def upper(): return [U(rng.getrandbits(32), rd(), rng.choice([0x37, 0x17]))]
    def mem():
        size = rng.randrange(3); off = rng.randrange(-1024, 1024 - 4) & ~((1 << size) - 1)
        if traps and rng.random() < .1: off |= rng.randrange(4)
        base, pre = S0, []
        if rng.random() < .3:                       # address computed just before use
            base = rng.choice([5, 6, 7]); step = rng.randrange(-512, 512) & ~3
            pre = [I(step, S0, 0, base)]; off = off // 2 & ~3
        if rng.random() < .5: return pre + [S(off, rs(), base, size)]
        f3 = size if size == 2 or rng.random() < .5 else size | 4
        d = rd(); out = pre + [I(off, base, f3, d, 0x03)]
        if rng.random() < .6: out.append(R(0, rng.choice([d, rs()]), d, 0, rd()))   # load-use
        return out
    def csrs():
        k = rng.random()
        if k < .7 or plain:
            f3 = rng.choice([1, 2, 3, 5, 6, 7])
            return [csr(f3, MSCRATCH, rs() if f3 < 4 else rng.randrange(32), rd())]
        if k < .85 and not irq: return [csr(2, MINSTRET, 0, rd())]
        d = rd(); return [csr(2, MCYCLE, 0, d), R(0, d, d, 4, d)]          # value is timing: drop it
    def trap():
        return [rng.choice([0x73, 0x00100073, 0, R(1, rs(), rs(), rng.randrange(8), rd()),
                            I(8, S0, 3, rd(), 3), csr(1, 0xc00, 0, rd()),
                            0x00a0006f | rd() << 7, 0x00000563, csr(2, 0x7c0, 0, rd())])]
    def atom():
        k = rng.random()
        if traps and k > .95: return trap()
        return (alu if k < .5 else mem if k < .8 else upper if k < .86 else csrs)()

    def block(n):
        atoms, out = [], []
        for _ in range(n):
            k = rng.random()
            atoms.append('br' if k < .12 else 'jal' if k < .15 else 'jalr' if k < .18 else atom())
        size = [1 if a in ('br', 'jal') else 2 if a == 'jalr' else len(a) for a in atoms]
        for i, a in enumerate(atoms):               # jumps go forward, to the start of an atom
            if isinstance(a, str):
                dist = 4 * sum(size[i:rng.randint(i + 1, min(i + 6, n))])
                if a == 'br': a = [B(dist, rs(), rs(), rng.choice([0, 1, 4, 5, 6, 7]))]
                elif a == 'jal': a = [J(dist, rd())]
                else: a = [U(0, 5, 0x17), I(dist + rng.randrange(2), 5, 0, rd(), 0x67)]
            out += a
        return out

    body = []
    for _ in range(rng.randint(2, 5)):
        b = block(rng.randint(10, 40))
        if rng.random() < .4:                       # small counted loop
            b = [I(rng.randint(2, 4), 0, 0, S1)] + b + [I(-1, S1, 0, S1)] + [B(-4 * (len(b) + 1), 0, S1, 1)]
        body += b

    # handler: saves t0/t1 at SAVE, folds every exception into a log word
    sw = lambda r, o: S(o - 2048, r, 0, 2)
    lw = lambda r, o: I(o - 2048, 0, 2, r, 0x03)
    exc = [lw(6, 8), I(1, 6, 1, 6), R(0, 5, 6, 0, 6), csr(2, MTVAL, 0, 5), R(0, 5, 6, 4, 6),
           csr(2, MEPC, 0, 5), R(0, 5, 6, 0, 6), sw(6, 8), I(4, 5, 0, 5), csr(1, MEPC, 5, 0)]
    out = [lw(5, 0), lw(6, 4), 0x30200073]
    period = rng.randint(24, 60)
    tick = [lw(6, 12), I(1, 6, 0, 6), sw(6, 12), csr(2, TIME, 0, 5), I(period, 5, 0, 5), csr(1, MTIMECMP, 5, 0)]
    handler = ([sw(5, 0), sw(6, 4), csr(2, MCAUSE, 0, 5), B(4 * (len(exc) + 1 + 1), 0, 5, 4)] + exc +
               [J(4 * (len(tick) + 1), 0)] + tick + out)

    init = li(5, BASE + 4) + [csr(1, MTVEC, 5, 0), sw(0, 8), sw(0, 12), csr(1, MSCRATCH, 0, 0)]
    if not plain: init += [csr(1, MINSTRET, 0, 0)]
    for r in range(1, 32):
        init += li(r, DATA + 1024 if r == S0 else rng.choice([rng.getrandbits(32), rng.randrange(8), M32, BASE]))
    if irq:                                         # t0 is set again afterwards
        init += [csr(1, MTIMECMPH, 0, 0), csr(2, TIME, 0, 5), I(period, 5, 0, 5), csr(1, MTIMECMP, 5, 0),
                 I(0x80, 0, 0, 5), csr(2, MIE, 5, 0), csr(6, MSTATUS, 8, 0)] + li(5, 1)
    fini = [csr(7, MSTATUS, 8, 0)] + [sw(r, 64 + 4 * r) for r in range(1, 32)]
    fini += [csr(2, MSCRATCH, 0, 5), sw(5, 16), I(1, 0, 0, 5), sw(5, 0x400), J(0, 0)]
    prog = [J(4 * (len(handler) + 1), 0)] + handler + init + body + fini
    data = [rng.getrandbits(32) for _ in range(DATA_WORDS)]
    return prog, data, irq

# ── reference model ──────────────────────────────────────────────────
class Trap(Exception): pass

def model(prog, data):
    mem = {BASE + 4 * i: w for i, w in enumerate(prog)}
    mem.update({DATA + 4 * i: w for i, w in enumerate(data)})
    x, pc, n = [0] * 32, BASE, 0
    c = {MSTATUS: 0x1800, MIE: 0, MTVEC: 0, MSCRATCH: 0, MEPC: 0, MCAUSE: 0, MTVAL: 0,
         MINSTRET: 0, MCYCLE: 0, TIME: 0, MTIMECMP: M32, MTIMECMPH: M32}
    for _ in range(200000):
        ins = mem[pc]; op = ins & 0x7f
        d, f3, a, b, f7 = ins >> 7 & 31, ins >> 12 & 7, ins >> 15 & 31, ins >> 20 & 31, ins >> 25
        A, C = x[a], x[b]; ii = sx(ins >> 20, 12); nxt = pc + 4; res = None; wrote_instret = False
        def jump(t):
            if t & 2: raise Trap(0, t & M32)
            return t & M32
        try:
            if op in (0x33, 0x13):
                v = C if op == 0x33 else ii & M32
                if op == 0x33: ok = f7 == 0 or f7 == 0x20 and f3 in (0, 5)
                else: ok = f3 not in (1, 5) or f7 == 0 or f7 == 0x20 and f3 == 5
                if not ok: raise Trap(2, ins)
                alt = f7 == 0x20 and (op == 0x33 or f3 == 5); sh = v & 31
                res = [A - v if alt else A + v, A << sh, sx(A, 32) < sx(v, 32), A < v, A ^ v,
                       sx(A, 32) >> sh if alt else A >> sh, A | v, A & v][f3]
            elif op == 0x37: res = ins & 0xfffff000
            elif op == 0x17: res = pc + (ins & 0xfffff000)
            elif op == 0x6f:
                t = sx((ins >> 31) << 20 | (ins >> 12 & 0xff) << 12 | (ins >> 20 & 1) << 11 | (ins >> 21 & 0x3ff) << 1, 21)
                nxt = jump(pc + t); res = pc + 4
            elif op == 0x67 and f3 == 0: nxt = jump(A + ii & ~1); res = pc + 4
            elif op == 0x63 and f3 not in (2, 3):
                t = sx((ins >> 31) << 12 | (ins >> 7 & 1) << 11 | (ins >> 25 & 63) << 5 | (ins >> 8 & 15) << 1, 13)
                take = [A == C, sx(A, 32) < sx(C, 32), A < C][(0, 0, 0, 0, 1, 1, 2, 2)[f3]] ^ (f3 & 1)
                if take: nxt = jump(pc + t)
            elif op == 0x03 and f3 in (0, 1, 2, 4, 5):
                adr = A + ii & M32; size = 1 << (f3 & 3)
                if adr % size: raise Trap(4, adr)
                v = mem.get(adr & ~3, 0) >> 8 * (adr & 3) & (1 << 8 * size) - 1
                res = v if f3 & 4 else sx(v, 8 * size)
            elif op == 0x23 and f3 < 3:
                adr = A + sx(f7 << 5 | d, 12) & M32; size = 1 << f3
                if adr % size: raise Trap(6, adr)
                k = (1 << 8 * size) - 1 << 8 * (adr & 3)
                mem[adr & ~3] = mem.get(adr & ~3, 0) & ~k | C << 8 * (adr & 3) & k
                if adr == TOHOST: return mem
            elif op == 0x73 and f3 & 3:
                num, src = ins >> 20, a if f3 & 4 else A
                write = f3 & 3 == 1 or a != 0
                if num not in c or write and num >> 10 == 3: raise Trap(2, ins)
                old = c[num] if num != MINSTRET else n
                if write:
                    new = [0, src, old | src, old & ~src][f3 & 3]
                    if num == MINSTRET: n = new; wrote_instret = True
                    c[num] = {MSTATUS: new & 0x88 | 0x1800, MIE: new & 0x80, MTVEC: new & ~3, MEPC: new & ~3}.get(num, new)
                res = old
            elif ins == 0x73: raise Trap(11, 0)
            elif ins == 0x00100073: raise Trap(3, pc)
            elif ins == 0x30200073:
                nxt = c[MEPC]; c[MSTATUS] = 0x1880 | c[MSTATUS] >> 4 & 8
            else: raise Trap(2, ins)
            if res is not None and op not in (0x63, 0x23) and d: x[d] = int(res) & M32
            n += not wrote_instret
        except Trap as t:
            c[MCAUSE], c[MTVAL] = t.args; c[MEPC] = pc; nxt = c[MTVEC]
            c[MSTATUS] = 0x1800 | (c[MSTATUS] & 8) << 4
        pc = nxt & M32
    raise RuntimeError('model did not finish')

# ── run one program on both ──────────────────────────────────────────
def one(seed, args, tmp):
    rng = random.Random(seed)
    prog, data, irq = generate(rng, args.plain)
    want = model(prog, data)
    hexf, dump = f'{tmp}/{seed}.hex', f'{tmp}/{seed}.dump'
    image = prog + [0] * ((DATA - BASE) // 4 - len(prog)) + data
    open(hexf, 'w').write('\n'.join(f'{w:08x}' for w in image))
    # the simulator dumps the 512 words at SAVE, then the 512 data words
    p = subprocess.run([args.sim, f'+HEX={hexf}', f'+TOHOST={TOHOST:x}', '+MAXCYCLES=400000',
                        f'+DUMP={dump}', f'+DUMPAT={SAVE:x},{DATA:x}'], capture_output=True, text=True)
    if p.returncode: return seed, irq, f'simulator: {p.stdout.strip()}'
    got = [int(l, 16) for l in open(dump)]
    checks = [(f'x{r}', SAVE + 64 + 4 * r) for r in range(1, 32)]
    checks += [('trap log', SAVE + 8), ('mscratch', SAVE + 16)]
    checks += [(f'data+{4 * i:#x}', DATA + 4 * i) for i in range(DATA_WORDS)]
    ticks = got[3]
    bad = [f'{name}: rtl {g:08x}, model {w:08x}' for name, at in checks
           for g in [got[(at - SAVE) // 4 if at >= SAVE else 512 + (at - DATA) // 4]] for w in [want.get(at, 0)] if g != w]
    if not bad: os.remove(hexf); os.remove(dump)
    return seed, ticks if irq else 0, '; '.join(bad[:4])

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--count', type=int, default=3000)
    ap.add_argument('--seed', type=int, default=1)
    ap.add_argument('--jobs', type=int, default=4)
    ap.add_argument('--sim', default=f'{ROOT}/sim/obj_dir/sim_rv32i')
    ap.add_argument('--plain', action='store_true')
    args = ap.parse_args()
    tmp = tempfile.mkdtemp(prefix='rv32i_random_')
    with ProcessPoolExecutor(args.jobs) as ex:
        res = list(ex.map(one, range(args.seed, args.seed + args.count), repeat(args), repeat(tmp), chunksize=16))
    bad = [r for r in res if r[2]]
    for seed, _, msg in bad[:10]: print(f'FAIL seed {seed}: {msg}')
    print(f'{len(res) - len(bad)}/{len(res)} random programs match the model, '
          f'{sum(r[1] for r in res if not r[2])} timer interrupts taken')
    if bad: print(f'failing programs are in {tmp}')
    else: os.rmdir(tmp)
    sys.exit(bool(bad))

if __name__ == '__main__': main()
