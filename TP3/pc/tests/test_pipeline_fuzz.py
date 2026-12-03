"""Programas aleatorios: el modelo del pipeline debe dar el mismo resultado que el ISS."""
import os, random, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, ".."))
import assembler as A, iss
from pipeline_model import Pipeline

POOL = ["x2", "x3", "x4", "x5", "x6", "x7", "x8"]   # x1=ra y x9=contador reservados

def r(): return random.choice(POOL)
def rs(): return random.choice(POOL + ["x0", "x1"])

def simple(rng_mem=True):
    k = random.randrange(10)
    if k < 3: return f"{random.choice(list(A.R_TYPE))} {r()}, {rs()}, {rs()}"
    if k < 5: return f"{random.choice(list(A.I_ARITH))} {r()}, {rs()}, {random.randint(-2048, 2047)}"
    if k == 5: return f"{random.choice(list(A.I_SHIFT))} {r()}, {rs()}, {random.randint(0, 31)}"
    if k == 6: return f"lui {r()}, {random.randint(0, 0xFFFFF)}"
    if k == 7:
        op, size = random.choice([("lw", 4), ("lh", 2), ("lhu", 2), ("lb", 1), ("lbu", 1)])
        return f"{op} {r()}, {random.randrange(0, 128, size)}(x0)"
    if k == 8:
        op, size = random.choice([("sw", 4), ("sh", 2), ("sb", 1)])
        return f"{op} {rs()}, {random.randrange(0, 128, size)}(x0)"
    return "nop"

def gen_program(idx):
    lines, lbl = [], 0
    for _ in range(random.randint(3, 25)):
        k = random.random()
        if k < 0.65:
            lines.append(simple())
        elif k < 0.78:     # salto hacia adelante sobre 1..3 instrucciones
            lbl += 1; lines.append(f"{random.choice(['beq','bne'])} {rs()}, {rs()}, f{lbl}")
            lines += [simple() for _ in range(random.randint(1, 3))]; lines.append(f"f{lbl}:")
        elif k < 0.88:     # bucle contado (x9)
            lbl += 1; n = random.randint(1, 4)
            lines.append(f"addi x9, x0, {n}"); lines.append(f"l{lbl}:")
            lines += [simple() for _ in range(random.randint(1, 3))]
            lines.append("addi x9, x9, -1"); lines.append(f"bne x9, x0, l{lbl}")
        else:
            lines.append("jal ra, func")
    has_func = any("func" in l for l in lines)
    end = random.choice(["halt", "none"])
    if end == "halt": lines.append("halt")
    if has_func or random.random() < 0.3:
        # función al final del programa (caso del fin prematuro)
        if not has_func:
            lines.insert(random.randrange(len(lines) + 1), "jal ra, func")
        if end == "none":
            lines.append("j fin")      # sin halt: saltar la función para terminar por longitud
        lines += ["func:"] + [simple() for _ in range(random.randint(1, 3))] + ["ret"]
        if end == "none": lines += ["fin:", simple()]
    return "\n".join(lines) + "\n"

def check(src, fix):
    prog = A.assemble(src, max_words=256)
    sim = iss.run_program(prog.words, max_steps=10000)
    p = Pipeline() if fix else Pipeline.original()
    for i, w in enumerate(prog.words): p.write_instruction(4 * i, w)
    p.set_program_length(4 * len(prog.words))
    p.run(20000)
    ok = (p.finished and p.pipeline_empty and p.regs == sim.regs
          and p.dmem == [sim.mem_word(i) for i in range(256)])
    return ok, p, sim

random.seed(int(sys.argv[1]) if len(sys.argv) > 1 else 7)
N = int(sys.argv[2]) if len(sys.argv) > 2 else 3000
programs = [gen_program(i) for i in range(N)]
stats = {}
for fix, label in [(False, "original          "), (True, "corregido (P1..P4)")]:
    fails = [src for src in programs if not check(src, fix)[0]]
    stats[fix] = fails
    print(f"hardware {label}: {N - len(fails)}/{N} programas coinciden con el ISS")
no_halt = sum("halt" not in s for s in programs)
print(f"({no_halt} programas terminan por longitud, {N - no_halt} con halt)")
if stats[True]:
    print("PRIMER FALLO con corrección:\n" + stats[True][0])
sys.exit(0 if not stats[True] else 1)
