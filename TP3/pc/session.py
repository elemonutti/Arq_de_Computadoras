"""
TP final - Sesión de depuración (lógica común a la TUI y a la consola).

No sabe nada de la interfaz: habla con la placa (real o simulada) a través
de protocol.Board, guarda el estado leído en cada paso y calcula qué cambió,
qué instrucción hay en cada etapa y si el resultado final coincide con el
simulador de referencia.
"""

from __future__ import annotations

import re
from dataclasses import dataclass, field
from pathlib import Path

import assembler as A
import iss
import protocol as P
from pipeline_model import ALU_NAMES, WB_NAMES, BR_NAMES, s32, uses_rs

# Etapa del pipeline -> latch que contiene la instrucción que está en esa etapa
STAGES = [("ID", "IF/ID"), ("EX", "ID/EX"), ("MEM", "EX/MEM"), ("WB", "MEM/WB")]


def hex32(v: int) -> str:
    return f"0x{v & 0xFFFFFFFF:08x}"


@dataclass
class Snapshot:
    status: P.Status
    regs: list[int]
    latches: dict[str, dict[str, int]]
    mem_base: int                # índice de palabra de la primera posición mostrada
    memory: list[int]
    steps: int


@dataclass
class StageInfo:
    stage: str                   # ID / EX / MEM / WB
    latch: str                   # IF/ID / ID/EX / EX/MEM / MEM/WB
    valid: bool
    pc: int | None
    text: str                    # instrucción (fuente si está en el programa, si no desensamblada)
    details: list[tuple[str, str]] = field(default_factory=list)


@dataclass
class ProgramRow:
    address: int
    word: int
    text: str
    stages: list[str]            # etapas donde está esta instrucción ahora mismo


class SessionError(Exception):
    pass


def _clean_source(line: str) -> str:
    line = A.strip_comment(line)
    line = re.sub(r"^\s*[A-Za-z_.][A-Za-z0-9_.]*\s*:", "", line)
    return " ".join(line.split())


class Session:
    def __init__(self, board: P.Board, mem_words: int = 16, read_latches: bool = True):
        self.board = board
        self.mem_words = mem_words
        self.mem_base = 0
        self.read_latches_enabled = read_latches
        self.program: A.Program | None = None
        self.source_path: str | None = None
        self.expected: iss.ISS | None = None
        self.steps = 0
        self.ran_continuous = False
        self.prev: Snapshot | None = None
        self.cur: Snapshot | None = None
        self.log: list[str] = []
        self._text_by_addr: dict[int, str] = {}

    # ---- utilidades --------------------------------------------------------
    def _log(self, msg: str):
        self.log.append(msg)
        del self.log[:-200]

    @property
    def loaded(self) -> bool:
        return self.program is not None

    @property
    def finished(self) -> bool:
        return bool(self.cur and self.cur.status.finished)

    def text_at(self, pc: int | None, word: int | None = None) -> str:
        if pc is not None and pc in self._text_by_addr:
            return self._text_by_addr[pc]
        if word is not None:
            return A.disassemble(word)
        if self.program and pc is not None and 0 <= pc // 4 < len(self.program.words) and pc % 4 == 0:
            return A.disassemble(self.program.words[pc // 4])
        return "?"

    # ---- carga y control ---------------------------------------------------
    def load_file(self, path: str, progress=None):
        try:
            source = Path(path).read_text(encoding="utf-8")
        except OSError as exc:
            raise SessionError(f"no se pudo leer {path}: {exc}") from exc
        self.load_source(source, path, progress)

    def load_source(self, source: str, name: str = "<programa>", progress=None):
        try:
            program = A.assemble(source)
        except A.AsmError as exc:
            raise SessionError(f"error de ensamblado en {exc}") from exc
        self.board.load_program(program.words, progress)
        self.program, self.source_path = program, name
        self._text_by_addr = {}
        for e in program.listing:
            if e.source:
                self._text_by_addr[e.address] = _clean_source(e.source)
            else:
                self._text_by_addr[e.address] = "  └ " + A.disassemble(e.word)
        self._compute_expected()
        self.steps, self.ran_continuous = 0, False
        self.prev = None
        self._log(f"cargado {Path(name).name}: {len(program.words)} instrucciones ({program.length_bytes} bytes)")
        for w in program.warnings:
            self._log(f"aviso: {w}")
        self.refresh()

    def reset(self):
        """RESET_CPU conserva IMEM y DMEM (D-90); hay que volver a fijar la longitud."""
        self._require_program()
        self.board.reset_cpu()
        self.board.set_program_length(self.program.length_bytes)
        self._compute_expected()
        self.steps, self.ran_continuous = 0, False
        self.prev = None
        self._log("reset: PC, registros y latches en cero (las memorias se conservan)")
        self.refresh()

    def step(self, n: int = 1):
        self._require_program()
        done = 0
        for _ in range(n):
            if self.board.status().finished:
                break
            self.board.step()
            done += 1
        self.steps += done
        if done == 0:
            self._log("el programa ya terminó: usá reset para volver a ejecutarlo")
        self.refresh()
        if self.finished and done:
            self._log(self._end_message())

    def run(self, timeout: float = 5.0):
        self._require_program()
        if self.board.status().finished:
            self._log("el programa ya terminó: usá reset para volver a ejecutarlo")
            return
        try:
            self.board.run_until_done(timeout)
        except P.ProtocolError as exc:
            self._log(f"{exc}")
            raise SessionError(str(exc)) from exc
        self.ran_continuous = True
        self.refresh()
        self._log(self._end_message())

    def _compute_expected(self):
        """Resultado esperado según el ISS, partiendo de la memoria actual de la placa."""
        self.initial_dmem = self.board.read_memory_range(0, P.DMEM_WORDS)
        try:
            self.expected = iss.run_program(self.program.words, max_steps=200_000,
                                            dmem_words=self.initial_dmem)
        except iss.ExecError as exc:
            self.expected = None
            self._log(f"aviso: el simulador de referencia no pudo terminar el programa ({exc})")

    def _end_message(self) -> str:
        st = self.cur.status
        how = "HALT" if st.halted else "longitud de programa"
        diffs = self.verify()
        if diffs is None:
            check = ""
        elif not diffs:
            check = " · resultado verificado ✓"
        else:
            check = f" · {len(diffs)} diferencia(s) con el simulador de referencia ✗"
        return f"terminó por {how}{check}"

    def _require_program(self):
        if not self.program:
            raise SessionError("primero cargá un programa")

    # ---- lectura de estado -------------------------------------------------
    def set_memory_base(self, byte_address: int):
        if byte_address % 4 or not 0 <= byte_address < 4 * P.DMEM_WORDS:
            raise SessionError("la dirección tiene que ser múltiplo de 4 y menor a 0x400")
        self.mem_base = min(byte_address // 4, P.DMEM_WORDS - self.mem_words)
        self.refresh()

    def refresh(self):
        status = self.board.status()
        regs = self.board.read_registers()
        latches = self.board.read_latches() if self.read_latches_enabled else {}
        memory = self.board.read_memory_range(self.mem_base, self.mem_words)
        self.prev, self.cur = self.cur, Snapshot(status, regs, latches, self.mem_base, memory, self.steps)

    # ---- diferencias entre pasos ------------------------------------------
    def changed_regs(self) -> set[int]:
        if not (self.prev and self.cur):
            return set()
        return {i for i in range(32) if self.prev.regs[i] != self.cur.regs[i]}

    def changed_mem(self) -> set[int]:
        if not (self.prev and self.cur) or self.prev.mem_base != self.cur.mem_base:
            return set()
        return {i for i, (a, b) in enumerate(zip(self.prev.memory, self.cur.memory)) if a != b}

    def changed_latch_fields(self) -> set[tuple[str, str]]:
        if not (self.prev and self.cur and self.prev.latches):
            return set()
        return {(bank, name) for bank, fl in self.cur.latches.items()
                for name, v in fl.items() if self.prev.latches[bank][name] != v}

    # ---- vistas ------------------------------------------------------------
    def stage_view(self) -> list[StageInfo]:
        if not (self.cur and self.cur.latches):
            return []
        L = self.cur.latches
        out = []
        for stage, latch in STAGES:
            f = L[latch]
            valid = bool(f["valid"])
            if latch == "IF/ID":
                pc, word = f["pc"], f["instruction"]
            elif latch == "ID/EX":
                pc, word = f["pc"], None
            else:
                pc, word = (f["pc4"] - 4) & 0xFFFFFFFF, None
            info = StageInfo(stage, latch, valid, pc if valid else None,
                             self.text_at(pc, word) if valid else "burbuja")
            if valid:
                info.details = self._details(latch, f, word if word is not None else self._word_at(pc))
            out.append(info)
        return out

    def _word_at(self, pc: int | None) -> int | None:
        if self.program and pc is not None and pc % 4 == 0 and 0 <= pc // 4 < len(self.program.words):
            return self.program.words[pc // 4]
        return None

    def _details(self, latch: str, f: dict[str, int], word: int | None = None) -> list[tuple[str, str]]:
        if latch == "IF/ID":
            return [("instrucción", hex32(f["instruction"]))]
        if latch == "ID/EX":
            u1, u2 = uses_rs(word) if word is not None else (True, True)
            d = []
            if u1:
                d.append(("rs1", f"x{f['rs1']} = {hex32(f['rs1_value'])}"))
            if u2:
                d.append(("rs2", f"x{f['rs2']} = {hex32(f['rs2_value'])}"))
            if f["alu_src"] or f["branch_type"] or f["jump"]:
                d.append(("imm", f"{s32(f['immediate'])}"))
            d.append(("ALU", ALU_NAMES[f["alu_op"]] if f["alu_op"] < len(ALU_NAMES) else "?"))
            if f["reg_write"]:
                d.append(("escribe", f"x{f['rd']}"))
            if f["branch_type"]:
                d.append(("branch", BR_NAMES[f["branch_type"]]))
            if f["jump"]:
                d.append(("salto", "jalr" if f["jalr"] else "jal"))
            if f["mem_read"] or f["mem_write"]:
                d.append(("memoria", "lee" if f["mem_read"] else "escribe"))
            return d
        if latch == "EX/MEM":
            d = [("ALU", f"{hex32(f['alu_result'])} ({s32(f['alu_result'])})")]
            if f["mem_read"]:
                d.append(("load de", hex32(f["alu_result"])))
            if f["mem_write"]:
                d.append(("store", f"{hex32(f['store_data'])} → {hex32(f['alu_result'])}"))
            if f["reg_write"]:
                d.append(("destino", f"x{f['rd']}"))
            return d
        # MEM/WB
        sel = f["wb_sel"]
        value = [f["alu_result"], f["memory_data"], f["pc4"], 0][sel & 3]
        d = [("fuente", WB_NAMES[sel & 3])]
        if f["reg_write"] and f["rd"]:
            d.append(("escribe", f"x{f['rd']} ← {hex32(value)} ({s32(value)})"))
        return d

    def program_rows(self) -> list[ProgramRow]:
        if not self.program:
            return []
        where: dict[int, list[str]] = {}
        for st in self.stage_view():
            if st.valid and st.pc is not None:
                where.setdefault(st.pc, []).append(st.stage)
        return [ProgramRow(e.address, e.word, self._text_by_addr.get(e.address, ""), where.get(e.address, []))
                for e in self.program.listing]

    def events(self) -> list[str]:
        """Lo que va a pasar en el próximo flanco, según READ_STATUS."""
        if not self.cur:
            return []
        st = self.cur.status
        ev = []
        if st.memory_wait:
            ev.append("memory_wait: el load lanza la lectura síncrona; el resto del pipeline espera")
        if st.load_use_hazard:
            ev.append("load-use: se congela IF/ID y entra una burbuja en ID/EX")
        if st.redirect:
            ev.append("salto tomado: se redirige el PC y se descartan IF/ID e ID/EX")
        if st.end_pending:
            ev.append("fin de programa detectado: vaciando el pipeline")
        if st.memory_error:
            ev.append("¡error de acceso a memoria (desalineado o fuera de rango)!")
        if st.illegal_instruction:
            ev.append("¡instrucción ilegal en ID!")
        if st.halted:
            ev.append("HALT: el procesador terminó y el pipeline está vacío")
        elif st.program_done:
            ev.append("fin por longitud de programa: el pipeline está vacío")
        return ev

    def verify(self) -> list[str] | None:
        """Diferencias con el simulador de referencia (None si no aplica)."""
        if not (self.expected and self.cur and self.cur.status.finished):
            return None
        diffs = [f"x{i}: placa {hex32(self.cur.regs[i])}, esperado {hex32(self.expected.regs[i])}"
                 for i in range(32) if self.cur.regs[i] != self.expected.regs[i]]
        in_view = range(self.cur.mem_base, self.cur.mem_base + len(self.cur.memory))
        for i in range(iss.DMEM_BYTES // 4):
            exp = self.expected.mem_word(i)
            if exp == self.initial_dmem[i] and i not in in_view:
                continue          # palabra que el programa no modifica
            got = self.cur.memory[i - self.cur.mem_base] if i in in_view else self.board.read_memory(4 * i)
            if got != exp:
                diffs.append(f"MEM[0x{4 * i:03x}]: placa {hex32(got)}, esperado {hex32(exp)}")
        return diffs
