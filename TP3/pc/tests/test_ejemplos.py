"""Ejecuta los ejemplos en el simulador de referencia y verifica los resultados esperados."""
import os, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, ".."))
import assembler as A
import iss

EJ = os.path.join(HERE, "..", "ejemplos")
M = 0xFFFFFFFF
EXPECTED = {
    "01_aritmetica.asm": ({1: 5, 2: 8, 3: 13, 4: -3 & M, 5: 40, 6: 5, 7: 0xFFFFFFF0, 8: 1, 9: 0,
                           10: 0x12345678}, {}),
    "02_memoria.asm": ({1: 0x80FF1234, 2: 0x80FF1234, 3: 0x34, 4: 0xFFFFFF80, 5: 0x1234,
                        6: 0xFFFF80FF, 7: 0x80FF1235, 8: 0}, {0: 0x80FF1234, 1: 0x80FF1234}),
    "03_saltos.asm": ({5: 0, 2: 55, 3: 110, 10: 110, 1: 0x24, 4: 0}, {4: 110}),
    "04_todas.asm": ({1: 0xABCDE000, 2: 100, 3: 4, 4: 111, 5: -101 & M, 6: 1, 7: 0, 8: 1600,
                      9: 0xA, 10: 0xFFFFFFFA, 11: 104, 12: -96 & M, 13: 64, 14: 0x0ABCDE00,
                      15: 0xFABCDE00, 16: 100, 17: 14, 18: 11, 19: 1, 20: 0, 21: 0xABCDE000,
                      22: 0xFFFFABCD, 23: 0xABCD, 24: 0xFFFFFFAB, 25: 0xAB, 26: 0, 27: 0x84,
                      28: 0x8C}, {0: 0xABCDE000, 1: 0x00040064}),
    "05_sin_halt.asm": ({1: 1, 2: 2, 3: 3}, {}),
}
ok = True
for name, (regs, mem) in EXPECTED.items():
    sim = iss.run_program(A.assemble_file(os.path.join(EJ, name)).words)
    errs = [f"x{r}={sim.regs[r]:#x} (esperado {v:#x})" for r, v in regs.items() if sim.regs[r] != v]
    errs += [f"[{4*i:#x}]={sim.mem_word(i):#x} (esperado {v:#x})" for i, v in mem.items() if sim.mem_word(i) != v]
    print(f"[{name}] " + ("OK" if not errs else "FALLA: " + ", ".join(errs)))
    ok &= not errs
sys.exit(0 if ok else 1)
