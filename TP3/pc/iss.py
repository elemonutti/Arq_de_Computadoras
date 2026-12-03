"""
TP final - Simulador de referencia a nivel de instrucción (ISS).

Ejecuta un programa instrucción por instrucción, sin pipeline, con la misma
semántica arquitectónica que el procesador:
  - 32 registros de 32 bits, x0 siempre en cero.
  - Memoria de datos de 1 KiB (256 palabras), little-endian.
  - Accesos desalineados o fuera de rango producen error (D-49).
  - Termina con 'halt' (0x0000000B) o al alcanzar la longitud del programa (D-83).

Sirve como "resultado esperado": al terminar un programa en la placa, los
registros y la memoria leídos por UART tienen que coincidir con los del ISS.

Uso:
    python iss.py programa.asm
"""

from __future__ import annotations

import sys
from dataclasses import dataclass, field

import assembler as A

DMEM_BYTES = 1024


class ExecError(Exception):
    pass


def _u32(v: int) -> int:
    return v & 0xFFFFFFFF


def _s32(v: int) -> int:
    v &= 0xFFFFFFFF
    return v - (1 << 32) if v & 0x80000000 else v


@dataclass
class ISS:
    program: list[int]
    regs: list[int] = field(default_factory=lambda: [0] * 32)
    dmem: bytearray = field(default_factory=lambda: bytearray(DMEM_BYTES))
    pc: int = 0
    halted: bool = False
    finished: bool = False   # terminó por longitud de programa
    retired: int = 0

    # ---- memoria ----------------------------------------------------------
    def _check(self, addr: int, size: int):
        if addr % size:
            raise ExecError(f"acceso desalineado a 0x{addr:x} (tamaño {size}) en pc=0x{self.pc:x}")
        if addr < 0 or addr + size > DMEM_BYTES:
            raise ExecError(f"acceso fuera de rango a 0x{addr:x} en pc=0x{self.pc:x}")

    def load(self, addr: int, size: int, signed: bool) -> int:
        self._check(addr, size)
        value = int.from_bytes(self.dmem[addr:addr + size], "little")
        if signed and value & (1 << (8 * size - 1)):
            value -= 1 << (8 * size)
        return _u32(value)

    def store(self, addr: int, size: int, value: int):
        self._check(addr, size)
        self.dmem[addr:addr + size] = (value & ((1 << (8 * size)) - 1)).to_bytes(size, "little")

    def mem_word(self, word_index: int) -> int:
        return int.from_bytes(self.dmem[4 * word_index:4 * word_index + 4], "little")

    # ---- ejecución --------------------------------------------------------
    @property
    def done(self) -> bool:
        return self.halted or self.finished

    def step(self):
        if self.done:
            return
        if self.pc >= 4 * len(self.program):
            self.finished = True
            return
        w = self.program[self.pc // 4]
        if w == A.HALT_WORD:
            self.halted = True
            return

        op = w & 0x7F
        rd = (w >> 7) & 0x1F
        f3 = (w >> 12) & 7
        rs1 = (w >> 15) & 0x1F
        rs2 = (w >> 20) & 0x1F
        f7 = w >> 25
        a, b = self.regs[rs1], self.regs[rs2]
        imm_i = A._sext(w >> 20, 12)
        next_pc = self.pc + 4
        result = None

        if op == A.OP_R or (op == A.OP_I and f3 in (1, 5)):
            y = b if op == A.OP_R else rs2   # en slli/srli/srai, rs2 es el shamt
            sh = y & 31
            if f3 == 0:
                result = a - y if (op == A.OP_R and f7 == 0x20) else a + y
            elif f3 == 1:
                result = a << sh
            elif f3 == 2:
                result = int(_s32(a) < _s32(y))
            elif f3 == 3:
                result = int(a < _u32(y))
            elif f3 == 4:
                result = a ^ y
            elif f3 == 5:
                result = (_s32(a) >> sh) if f7 == 0x20 else (a >> sh)
            elif f3 == 6:
                result = a | y
            elif f3 == 7:
                result = a & y
        elif op == A.OP_I:
            y = _u32(imm_i)
            result = {0: a + y, 2: int(_s32(a) < imm_i), 3: int(a < y),
                      4: a ^ y, 6: a | y, 7: a & y}[f3]
        elif op == A.OP_LOAD:
            addr = _u32(a + imm_i)
            size, signed = {0: (1, True), 1: (2, True), 2: (4, False), 4: (1, False), 5: (2, False)}[f3]
            result = self.load(addr, size, signed)
        elif op == A.OP_STORE:
            imm_s = A._sext(((w >> 25) << 5) | ((w >> 7) & 0x1F), 12)
            self.store(_u32(a + imm_s), {0: 1, 1: 2, 2: 4}[f3], b)
        elif op == A.OP_BRANCH:
            imm_b = A._sext((((w >> 31) & 1) << 12) | (((w >> 7) & 1) << 11)
                            | (((w >> 25) & 0x3F) << 5) | (((w >> 8) & 0xF) << 1), 13)
            if (f3 == 0 and a == b) or (f3 == 1 and a != b):
                next_pc = _u32(self.pc + imm_b)
        elif op == A.OP_JAL:
            imm_j = A._sext((((w >> 31) & 1) << 20) | (((w >> 12) & 0xFF) << 12)
                            | (((w >> 20) & 1) << 11) | (((w >> 21) & 0x3FF) << 1), 21)
            result = self.pc + 4
            next_pc = _u32(self.pc + imm_j)
        elif op == A.OP_JALR:
            result = self.pc + 4
            next_pc = _u32(a + imm_i) & ~1
        elif op == A.OP_LUI:
            result = w & 0xFFFFF000
        else:
            raise ExecError(f"instrucción ilegal 0x{w:08x} en pc=0x{self.pc:x}")

        if result is not None and rd != 0:
            self.regs[rd] = _u32(result)
        self.pc = next_pc
        self.retired += 1

    def run(self, max_steps: int = 100_000):
        for _ in range(max_steps):
            if self.done:
                return
            self.step()
        raise ExecError(f"no terminó en {max_steps} instrucciones (¿falta halt o hay un bucle infinito?)")


def run_program(words: list[int], max_steps: int = 100_000, dmem_words: list[int] | None = None) -> ISS:
    """dmem_words: contenido inicial de la memoria de datos (RESET_CPU la conserva)."""
    sim = ISS(list(words))
    if dmem_words is not None:
        for i, w in enumerate(dmem_words[:DMEM_BYTES // 4]):
            sim.dmem[4 * i:4 * i + 4] = (w & 0xFFFFFFFF).to_bytes(4, "little")
    sim.run(max_steps)
    return sim


def main(argv=None) -> int:
    argv = argv or sys.argv[1:]
    if len(argv) != 1:
        print("uso: python iss.py programa.asm", file=sys.stderr)
        return 2
    try:
        prog = A.assemble_file(argv[0])
        sim = run_program(prog.words)
    except (A.AsmError, ExecError) as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 1
    print(f"Terminó por {'halt' if sim.halted else 'longitud de programa'} "
          f"en pc=0x{sim.pc:x} ({sim.retired} instrucciones ejecutadas)\n")
    for i in range(32):
        if sim.regs[i]:
            print(f"  x{i:<2} ({A.REG_ABI[i]:>4}) = 0x{sim.regs[i]:08x}  ({_s32(sim.regs[i])})")
    used = [i for i in range(DMEM_BYTES // 4) if sim.mem_word(i)]
    if used:
        print("\nMemoria de datos (palabras distintas de cero):")
        for i in used:
            print(f"  [0x{4 * i:03x}] = 0x{sim.mem_word(i):08x}  ({_s32(sim.mem_word(i))})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
