"""Compara el ensamblador del TP contra llvm-mc (referencia) en miles de casos."""
import random, subprocess, sys, tempfile, os, re
sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))
import assembler as A

random.seed(1234)
REGS = [f"x{i}" for i in range(32)] + list(A.ABI_NAMES)

def reg(): return random.choice(REGS)
def imm12(): return random.choice([-2048, 2047, 0, -1, 1, random.randint(-2048, 2047)])

def gen_line():
    k = random.randrange(11)
    if k == 0:
        return f"{random.choice(list(A.R_TYPE))} {reg()}, {reg()}, {reg()}"
    if k == 1:
        return f"{random.choice(list(A.I_ARITH))} {reg()}, {reg()}, {imm12()}"
    if k == 2:
        return f"{random.choice(list(A.I_SHIFT))} {reg()}, {reg()}, {random.randint(0,31)}"
    if k == 3:
        return f"{random.choice(list(A.LOADS))} {reg()}, {imm12()}({reg()})"
    if k == 4:
        return f"{random.choice(list(A.STORES))} {reg()}, {imm12()}({reg()})"
    if k == 5:
        off = random.choice([-4096, 4094, 0, 2, -2, random.randrange(-2048, 2047) * 2])
        return f"{random.choice(list(A.BRANCHES))} {reg()}, {reg()}, {off}"
    if k == 6:
        off = random.choice([-(1 << 20), (1 << 20) - 2, 0, 4, random.randrange(-(1 << 19), 1 << 19) * 2])
        return f"jal {reg()}, {off}"
    if k == 7:
        return f"jalr {reg()}, {imm12()}({reg()})"
    if k == 8:
        return f"lui {reg()}, {random.choice([0, 0xFFFFF, random.randint(0, 0xFFFFF)])}"
    if k == 9 or k == 10:
        return random.choice(["nop", "ret", f"mv {reg()}, {reg()}", f"not {reg()}, {reg()}",
                              f"neg {reg()}, {reg()}", f"jr {reg()}"])

def llvm_words(src):
    with tempfile.TemporaryDirectory() as d:
        s, o, b = (os.path.join(d, n) for n in ("a.s", "a.o", "a.bin"))
        open(s, "w").write(".option norvc\n.option norelax\n" + src)
        subprocess.run(["llvm-mc", "-triple=riscv32", "-mattr=-c,-relax", "-filetype=obj", s, "-o", o], check=True)
        subprocess.run(["llvm-objcopy", "-O", "binary", "--only-section=.text", o, b], check=True)
        data = open(b, "rb").read()
    return [int.from_bytes(data[i:i+4], "little") for i in range(0, len(data), 4)]

def compare(src, name):
    mine = A.assemble(src, max_words=10**6).words
    ref = llvm_words(src)
    lines = [l for l in src.splitlines()]
    if mine != ref:
        for i, (a, b) in enumerate(zip(mine, ref)):
            if a != b:
                print(f"[{name}] DIFERENCIA en palabra {i}: mío={a:08x} llvm={b:08x}")
                break
        print(f"[{name}] largos: mío={len(mine)} llvm={len(ref)}")
        return False
    print(f"[{name}] OK: {len(mine)} palabras idénticas a llvm-mc")
    return True

ok = True
# 1) Instrucciones sueltas al azar (todas las del subconjunto + pseudo)
ok &= compare("\n".join(gen_line() for _ in range(5000)) + "\n", "aleatorio")

# 2) Programa con etiquetas hacia adelante y hacia atrás
prog = """
start:  addi x1, x0, 10
        li   t0, 0x12345678
loop:   addi x1, x1, -1
        bne  x1, x0, loop
        beq  x0, x0, fwd
        nop
fwd:    jal  ra, func
        j    end
func:   sw   x1, 4(sp)
        lw   x2, 4(sp)
        ret
end:    beqz x0, start
        bnez t0, loop
"""
ok &= compare(prog, "etiquetas")

# 3) Programas de los testbench del usuario (encodings escritos a mano)
tb = {
  "addi x1, x0, 5": 0x00500093, "addi x2, x0, 5": 0x00500113, "beq x1, x2, 8": 0x00208463,
  "addi x3, x0, 99": 0x06300193, "bne x1, x2, 8": 0x00209463, "bne x1, x0, 8": 0x00009463,
  "addi x2, x1, 3": 0x00308113, "sw x2, 0(x0)": 0x00202023, "halt": 0x0000000B, "nop": 0x00000013,
}
bad = [(s, w, A.assemble(s).words[0]) for s, w in tb.items() if A.assemble(s).words[0] != w]
print("[testbench] OK" if not bad else f"[testbench] FALLAS: {bad}")
ok &= not bad

# 4) li: se verifica el valor que queda en el registro (LLVM puede elegir
#    otra secuencia equivalente, por ejemplo addi+slli en vez de lui+addi).
def run_li(words):
    reg = 0
    for w in words:
        op = w & 0x7F
        if op == A.OP_LUI:
            reg = w & 0xFFFFF000
        elif op == A.OP_I and ((w >> 12) & 7) == 0:
            src = reg if ((w >> 15) & 0x1F) else 0
            reg = (src + A._sext(w >> 20, 12)) & 0xFFFFFFFF
        else:
            raise AssertionError(hex(w))
    return reg
values = [0, 1, -1, 2047, -2048, 2048, -2049, 4096, 0x7FFFFFFF, -0x80000000, 0xFFFFFFFF,
          0x12345800, 0x12345000] + [random.randint(-2**31, 2**32 - 1) for _ in range(20000)]
li_fail = [v for v in values if run_li(A.assemble(f"li a0, {v}").words) != v & 0xFFFFFFFF]
print("[li] OK:", len(values), "valores" if not li_fail else f"[li] FALLAS: {li_fail[:5]}")
ok &= not li_fail

# 5) Desensamblador: ida y vuelta sobre instrucciones reales
words = A.assemble("\n".join(gen_line() for _ in range(3000) ) + "\n", max_words=10**6).words
rt_fail = 0
for w in words:
    text = A.disassemble(w)
    if text == "??":
        rt_fail += 1; continue
    if A.assemble(text).words[0] != w:
        rt_fail += 1
print("[desensamblador] OK: ida y vuelta en", len(words), "palabras" if not rt_fail else f"[desensamblador] {rt_fail} fallas")
ok &= rt_fail == 0
sys.exit(0 if ok else 1)
