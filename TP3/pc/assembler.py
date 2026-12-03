"""
TP final - Ensamblador RISC-V (subconjunto RV32I del trabajo).

Traduce un programa en ensamblador a palabras de 32 bits listas para cargar
en la memoria de instrucciones por UART (o para $readmemh en simulación).

Instrucciones soportadas (las que pide la consigna):
    R: add sub sll srl sra and or xor slt sltu
    I: addi andi ori xori slti sltiu slli srli srai
       lb lh lw lbu lhu jalr
    S: sb sh sw
    B: beq bne
    J: jal
    U: lui
    halt  -> 0x0000000B (opcode custom-0, D-82)

Pseudo-instrucciones (se expanden a instrucciones reales del subconjunto):
    nop             -> addi x0, x0, 0
    mv   rd, rs     -> addi rd, rs, 0
    not  rd, rs     -> xori rd, rs, -1
    neg  rd, rs     -> sub  rd, x0, rs
    li   rd, imm    -> addi (si entra en 12 bits) o lui + addi
    j    label      -> jal  x0, label
    jr   rs         -> jalr x0, 0(rs)
    ret             -> jalr x0, 0(ra)
    beqz rs, label  -> beq  rs, x0, label
    bnez rs, label  -> bne  rs, x0, label

Sintaxis:
    - Comentarios con '#', ';' o '//'.
    - Etiquetas 'nombre:' (solas en la línea o antes de una instrucción).
    - Registros x0..x31 o nombres ABI (zero, ra, sp, gp, tp, t0-t6, s0-s11, fp, a0-a7).
    - Inmediatos en decimal, hexadecimal (0x..) o binario (0b..), con signo.
    - Loads/stores: 'lw rd, offset(rs1)'.
    - Branches y jal aceptan una etiqueta o un desplazamiento numérico en bytes.

Uso:
    python assembler.py programa.asm                 # escribe programa.hex
    python assembler.py programa.asm -o salida.hex
    python assembler.py programa.asm --listing       # muestra dirección, código y fuente
"""

from __future__ import annotations

import argparse
import re
import sys
from dataclasses import dataclass, field
from pathlib import Path

HALT_WORD = 0x0000000B
IMEM_WORDS = 256  # IMEM_ADDR_WIDTH = 8 en el hardware

# ---------------------------------------------------------------------------
# Registros
# ---------------------------------------------------------------------------

ABI_NAMES = {
    "zero": 0, "ra": 1, "sp": 2, "gp": 3, "tp": 4,
    "t0": 5, "t1": 6, "t2": 7,
    "s0": 8, "fp": 8, "s1": 9,
    "a0": 10, "a1": 11, "a2": 12, "a3": 13, "a4": 14, "a5": 15, "a6": 16, "a7": 17,
    "s2": 18, "s3": 19, "s4": 20, "s5": 21, "s6": 22, "s7": 23,
    "s8": 24, "s9": 25, "s10": 26, "s11": 27,
    "t3": 28, "t4": 29, "t5": 30, "t6": 31,
}

# Nombres ABI para mostrar registros (usados también por la interfaz).
REG_ABI = ["zero", "ra", "sp", "gp", "tp", "t0", "t1", "t2",
           "s0", "s1", "a0", "a1", "a2", "a3", "a4", "a5",
           "a6", "a7", "s2", "s3", "s4", "s5", "s6", "s7",
           "s8", "s9", "s10", "s11", "t3", "t4", "t5", "t6"]

# ---------------------------------------------------------------------------
# Tablas de codificación
# ---------------------------------------------------------------------------

OP_R, OP_I, OP_LOAD, OP_STORE, OP_BRANCH = 0x33, 0x13, 0x03, 0x23, 0x63
OP_JAL, OP_JALR, OP_LUI = 0x6F, 0x67, 0x37

R_TYPE = {  # mnemónico: (funct3, funct7)
    "add": (0, 0x00), "sub": (0, 0x20), "sll": (1, 0x00), "slt": (2, 0x00),
    "sltu": (3, 0x00), "xor": (4, 0x00), "srl": (5, 0x00), "sra": (5, 0x20),
    "or": (6, 0x00), "and": (7, 0x00),
}
I_ARITH = {"addi": 0, "slti": 2, "sltiu": 3, "xori": 4, "ori": 6, "andi": 7}
I_SHIFT = {"slli": (1, 0x00), "srli": (5, 0x00), "srai": (5, 0x20)}
LOADS = {"lb": 0, "lh": 1, "lw": 2, "lbu": 4, "lhu": 5}
STORES = {"sb": 0, "sh": 1, "sw": 2}
BRANCHES = {"beq": 0, "bne": 1}

# Instrucciones RV32I conocidas que el hardware NO implementa: error claro.
NOT_SUPPORTED = {
    "blt", "bge", "bltu", "bgeu", "bgt", "ble", "bgtu", "bleu", "bltz", "bgez",
    "blez", "bgtz", "auipc", "ecall", "ebreak", "fence", "fence.i", "call", "tail",
    "la", "mul", "mulh", "div", "rem", "csrrw", "csrrs", "csrrc", "seqz", "snez",
}


class AsmError(Exception):
    """Error de ensamblado con número de línea."""

    def __init__(self, line_no: int, message: str, source: str = ""):
        self.line_no = line_no
        self.message = message
        self.source = source
        text = f"línea {line_no}: {message}"
        if source:
            text += f"\n    {source.strip()}"
        super().__init__(text)


@dataclass
class Statement:
    line_no: int
    source: str
    mnemonic: str
    operands: list[str]
    address: int = 0
    size: int = 1  # en palabras


@dataclass
class ListingEntry:
    address: int
    word: int
    line_no: int
    source: str  # texto de la fuente (vacío para la 2.ª palabra de un 'li')


@dataclass
class Program:
    words: list[int]
    listing: list[ListingEntry]
    labels: dict[str, int]
    warnings: list[str] = field(default_factory=list)

    @property
    def length_bytes(self) -> int:
        return 4 * len(self.words)

    def to_hex(self) -> str:
        """Formato para $readmemh: una palabra de 8 dígitos por línea."""
        return "".join(f"{w:08x}\n" for w in self.words)

    def listing_text(self) -> str:
        lines = []
        addr_to_labels: dict[int, list[str]] = {}
        for name, addr in self.labels.items():
            addr_to_labels.setdefault(addr, []).append(name)
        for entry in self.listing:
            if entry.source:
                for name in addr_to_labels.get(entry.address, []):
                    if not re.match(rf"\s*{re.escape(name)}\s*:", entry.source):
                        lines.append(f"{'':21}{name}:")
            src = entry.source.strip() if entry.source else "    (cont.)"
            lines.append(f"0x{entry.address:04x}  {entry.word:08x}    {src}")
        return "\n".join(lines)


# ---------------------------------------------------------------------------
# Parsing de operandos
# ---------------------------------------------------------------------------

LABEL_RE = re.compile(r"^[A-Za-z_.][A-Za-z0-9_.]*$")
MEM_RE = re.compile(r"^(.*)\(\s*([A-Za-z0-9]+)\s*\)$")


def strip_comment(line: str) -> str:
    for marker in ("#", ";", "//"):
        idx = line.find(marker)
        if idx >= 0:
            line = line[:idx]
    return line


def parse_register(text: str, st: Statement) -> int:
    name = text.strip().lower()
    if name in ABI_NAMES:
        return ABI_NAMES[name]
    if re.fullmatch(r"x([0-9]|[12][0-9]|3[01])", name):
        return int(name[1:])
    raise AsmError(st.line_no, f"registro inválido '{text.strip()}'", st.source)


def parse_int(text: str, st: Statement) -> int:
    t = text.strip().replace("_", "")
    try:
        return int(t, 0)
    except ValueError:
        raise AsmError(st.line_no, f"inmediato inválido '{text.strip()}'", st.source) from None


def check_range(value: int, lo: int, hi: int, what: str, st: Statement) -> int:
    if not lo <= value <= hi:
        raise AsmError(st.line_no, f"{what} fuera de rango: {value} (permitido {lo}..{hi})", st.source)
    return value


def expect_operands(st: Statement, count: int, form: str):
    if len(st.operands) != count:
        raise AsmError(st.line_no, f"'{st.mnemonic}' espera {count} operando(s): {form}", st.source)


def parse_mem(text: str, st: Statement) -> tuple[int, int]:
    """'offset(rs1)' -> (offset, rs1). El offset puede omitirse: '(rs1)'."""
    m = MEM_RE.match(text.strip())
    if not m:
        raise AsmError(st.line_no, f"se esperaba 'offset(registro)', se encontró '{text.strip()}'", st.source)
    off_txt, reg_txt = m.group(1).strip(), m.group(2)
    offset = parse_int(off_txt, st) if off_txt else 0
    return check_range(offset, -2048, 2047, "offset", st), parse_register(reg_txt, st)


def resolve_target(text: str, st: Statement, labels: dict[str, int]) -> int:
    """Devuelve el desplazamiento relativo al PC de la instrucción."""
    t = text.strip()
    if LABEL_RE.match(t) and not re.fullmatch(r"[0-9].*", t):
        if t not in labels:
            raise AsmError(st.line_no, f"etiqueta no definida '{t}'", st.source)
        return labels[t] - st.address
    return parse_int(t, st)


# ---------------------------------------------------------------------------
# Codificadores por formato
# ---------------------------------------------------------------------------

def enc_r(f7, rs2, rs1, f3, rd, op):
    return (f7 << 25) | (rs2 << 20) | (rs1 << 15) | (f3 << 12) | (rd << 7) | op


def enc_i(imm, rs1, f3, rd, op):
    return ((imm & 0xFFF) << 20) | (rs1 << 15) | (f3 << 12) | (rd << 7) | op


def enc_s(imm, rs2, rs1, f3, op):
    imm &= 0xFFF
    return ((imm >> 5) << 25) | (rs2 << 20) | (rs1 << 15) | (f3 << 12) | ((imm & 0x1F) << 7) | op


def enc_b(imm, rs2, rs1, f3, op):
    imm &= 0x1FFF
    return (((imm >> 12) & 1) << 31) | (((imm >> 5) & 0x3F) << 25) | (rs2 << 20) | (rs1 << 15) \
        | (f3 << 12) | (((imm >> 1) & 0xF) << 8) | (((imm >> 11) & 1) << 7) | op


def enc_u(imm20, rd, op):
    return ((imm20 & 0xFFFFF) << 12) | (rd << 7) | op


def enc_j(imm, rd, op):
    imm &= 0x1FFFFF
    return (((imm >> 20) & 1) << 31) | (((imm >> 1) & 0x3FF) << 21) | (((imm >> 11) & 1) << 20) \
        | (((imm >> 12) & 0xFF) << 12) | (rd << 7) | op


def split_li(value: int) -> tuple[int, int]:
    """Divide un valor de 32 bits en (hi20, lo12) para lui + addi."""
    value &= 0xFFFFFFFF
    lo = value & 0xFFF
    if lo >= 0x800:
        lo -= 0x1000
    hi = ((value - lo) >> 12) & 0xFFFFF
    return hi, lo


def li_size(st: Statement) -> int:
    expect_operands(st, 2, "li rd, inmediato")
    value = parse_int(st.operands[1], st)
    check_range(value, -(1 << 31), (1 << 32) - 1, "inmediato de li", st)
    if -2048 <= value <= 2047:
        return 1
    _, lo = split_li(value)
    return 1 if lo == 0 else 2


# ---------------------------------------------------------------------------
# Codificación de una sentencia
# ---------------------------------------------------------------------------

def encode(st: Statement, labels: dict[str, int]) -> list[int]:
    m, ops = st.mnemonic, st.operands

    # ---- pseudo-instrucciones -------------------------------------------
    if m == "nop":
        expect_operands(st, 0, "nop")
        return [enc_i(0, 0, 0, 0, OP_I)]
    if m == "halt":
        expect_operands(st, 0, "halt")
        return [HALT_WORD]
    if m == "mv":
        expect_operands(st, 2, "mv rd, rs")
        return [enc_i(0, parse_register(ops[1], st), 0, parse_register(ops[0], st), OP_I)]
    if m == "not":
        expect_operands(st, 2, "not rd, rs")
        return [enc_i(-1, parse_register(ops[1], st), 4, parse_register(ops[0], st), OP_I)]
    if m == "neg":
        expect_operands(st, 2, "neg rd, rs")
        return [enc_r(0x20, parse_register(ops[1], st), 0, 0, parse_register(ops[0], st), OP_R)]
    if m == "li":
        rd = parse_register(ops[0], st)
        value = parse_int(ops[1], st)
        if -2048 <= value <= 2047:
            return [enc_i(value, 0, 0, rd, OP_I)]
        hi, lo = split_li(value)
        words = [enc_u(hi, rd, OP_LUI)]
        if lo != 0:
            words.append(enc_i(lo, rd, 0, rd, OP_I))
        return words
    if m == "j":
        expect_operands(st, 1, "j etiqueta")
        return [encode(Statement(st.line_no, st.source, "jal", ["x0", ops[0]], st.address), labels)[0]]
    if m == "jr":
        expect_operands(st, 1, "jr rs")
        return [enc_i(0, parse_register(ops[0], st), 0, 0, OP_JALR)]
    if m == "ret":
        expect_operands(st, 0, "ret")
        return [enc_i(0, 1, 0, 0, OP_JALR)]
    if m in ("beqz", "bnez"):
        expect_operands(st, 2, f"{m} rs, etiqueta")
        real = "beq" if m == "beqz" else "bne"
        return encode(Statement(st.line_no, st.source, real, [ops[0], "x0", ops[1]], st.address), labels)

    # ---- instrucciones reales -------------------------------------------
    if m in R_TYPE:
        expect_operands(st, 3, f"{m} rd, rs1, rs2")
        f3, f7 = R_TYPE[m]
        rd, rs1, rs2 = (parse_register(o, st) for o in ops)
        return [enc_r(f7, rs2, rs1, f3, rd, OP_R)]

    if m in I_ARITH:
        expect_operands(st, 3, f"{m} rd, rs1, inmediato")
        rd, rs1 = parse_register(ops[0], st), parse_register(ops[1], st)
        imm = check_range(parse_int(ops[2], st), -2048, 2047, "inmediato", st)
        return [enc_i(imm, rs1, I_ARITH[m], rd, OP_I)]

    if m in I_SHIFT:
        expect_operands(st, 3, f"{m} rd, rs1, shamt")
        f3, f7 = I_SHIFT[m]
        rd, rs1 = parse_register(ops[0], st), parse_register(ops[1], st)
        shamt = check_range(parse_int(ops[2], st), 0, 31, "shamt", st)
        return [enc_r(f7, shamt, rs1, f3, rd, OP_I)]

    if m in LOADS:
        expect_operands(st, 2, f"{m} rd, offset(rs1)")
        rd = parse_register(ops[0], st)
        offset, rs1 = parse_mem(ops[1], st)
        return [enc_i(offset, rs1, LOADS[m], rd, OP_LOAD)]

    if m in STORES:
        expect_operands(st, 2, f"{m} rs2, offset(rs1)")
        rs2 = parse_register(ops[0], st)
        offset, rs1 = parse_mem(ops[1], st)
        return [enc_s(offset, rs2, rs1, STORES[m], OP_STORE)]

    if m in BRANCHES:
        expect_operands(st, 3, f"{m} rs1, rs2, etiqueta")
        rs1, rs2 = parse_register(ops[0], st), parse_register(ops[1], st)
        off = resolve_target(ops[2], st, labels)
        if off % 2:
            raise AsmError(st.line_no, f"desplazamiento de branch impar: {off}", st.source)
        check_range(off, -4096, 4094, "desplazamiento de branch", st)
        return [enc_b(off, rs2, rs1, BRANCHES[m], OP_BRANCH)]

    if m == "jal":
        if len(ops) == 1:          # jal etiqueta  -> rd = ra
            rd, target = 1, ops[0]
        else:
            expect_operands(st, 2, "jal rd, etiqueta")
            rd, target = parse_register(ops[0], st), ops[1]
        off = resolve_target(target, st, labels)
        if off % 2:
            raise AsmError(st.line_no, f"desplazamiento de jal impar: {off}", st.source)
        check_range(off, -(1 << 20), (1 << 20) - 2, "desplazamiento de jal", st)
        return [enc_j(off, rd, OP_JAL)]

    if m == "jalr":
        # Formas: jalr rs1 | jalr rd, offset(rs1) | jalr rd, rs1, imm | jalr rd, rs1
        if len(ops) == 1:
            return [enc_i(0, parse_register(ops[0], st), 0, 1, OP_JALR)]
        rd = parse_register(ops[0], st)
        if len(ops) == 2 and "(" in ops[1]:
            offset, rs1 = parse_mem(ops[1], st)
        elif len(ops) == 2:
            offset, rs1 = 0, parse_register(ops[1], st)
        else:
            expect_operands(st, 3, "jalr rd, rs1, inmediato")
            rs1 = parse_register(ops[1], st)
            offset = check_range(parse_int(ops[2], st), -2048, 2047, "inmediato", st)
        return [enc_i(offset, rs1, 0, rd, OP_JALR)]

    if m == "lui":
        expect_operands(st, 2, "lui rd, inmediato20")
        rd = parse_register(ops[0], st)
        imm = check_range(parse_int(ops[1], st), 0, 0xFFFFF, "inmediato de lui", st)
        return [enc_u(imm, rd, OP_LUI)]

    if m in NOT_SUPPORTED:
        raise AsmError(st.line_no, f"'{m}' no está implementada en este procesador", st.source)
    raise AsmError(st.line_no, f"instrucción desconocida '{m}'", st.source)


# ---------------------------------------------------------------------------
# Ensamblado en dos pasadas
# ---------------------------------------------------------------------------

def split_operands(text: str) -> list[str]:
    text = text.strip()
    if not text:
        return []
    return [o.strip() for o in text.split(",")]


def parse_source(source: str) -> tuple[list[Statement], dict[str, int]]:
    """Primera pasada: etiquetas, sentencias y direcciones."""
    statements: list[Statement] = []
    labels: dict[str, int] = {}
    address = 0
    for line_no, raw in enumerate(source.splitlines(), start=1):
        line = strip_comment(raw).strip()
        while line:
            m = re.match(r"^([A-Za-z_.][A-Za-z0-9_.]*)\s*:(.*)$", line)
            if not m:
                break
            name = m.group(1)
            if name.lower() in ABI_NAMES or re.fullmatch(r"x\d+", name.lower()):
                raise AsmError(line_no, f"'{name}' es un nombre de registro, no puede ser etiqueta", raw)
            if name in labels:
                raise AsmError(line_no, f"etiqueta duplicada '{name}'", raw)
            labels[name] = address
            line = m.group(2).strip()
        if not line:
            continue
        parts = line.split(None, 1)
        mnemonic = parts[0].lower()
        if mnemonic.startswith("."):
            raise AsmError(line_no, f"directiva no soportada '{parts[0]}'", raw)
        st = Statement(line_no, raw, mnemonic, split_operands(parts[1] if len(parts) > 1 else ""), address)
        if any(o == "" for o in st.operands):
            raise AsmError(line_no, "operando vacío (¿coma de más?)", raw)
        st.size = li_size(st) if mnemonic == "li" else 1
        statements.append(st)
        address += 4 * st.size
    return statements, labels


def assemble(source: str, max_words: int = IMEM_WORDS) -> Program:
    statements, labels = parse_source(source)
    words: list[int] = []
    listing: list[ListingEntry] = []
    for st in statements:
        encoded = encode(st, labels)
        assert len(encoded) == st.size, (st, encoded)
        for i, w in enumerate(encoded):
            listing.append(ListingEntry(st.address + 4 * i, w, st.line_no, st.source if i == 0 else ""))
            words.append(w)

    if len(words) > max_words:
        raise AsmError(statements[-1].line_no,
                       f"el programa ocupa {len(words)} instrucciones y la memoria tiene {max_words}")

    warnings = []
    if not words:
        warnings.append("el programa está vacío")
    elif HALT_WORD not in words:
        warnings.append("el programa no tiene 'halt': terminará por longitud de programa (D-83)")
    return Program(words, listing, labels, warnings)


def assemble_file(path: str | Path) -> Program:
    return assemble(Path(path).read_text(encoding="utf-8"))


# ---------------------------------------------------------------------------
# Desensamblador (para mostrar instrucciones en la interfaz / latches)
# ---------------------------------------------------------------------------

def _sext(value: int, bits: int) -> int:
    value &= (1 << bits) - 1
    return value - (1 << bits) if value & (1 << (bits - 1)) else value


def disassemble(word: int) -> str:
    """Convierte una palabra de 32 bits en texto. Devuelve '??' si no la reconoce."""
    word &= 0xFFFFFFFF
    if word == HALT_WORD:
        return "halt"
    if word == 0x00000013:
        return "nop"
    op = word & 0x7F
    rd = (word >> 7) & 0x1F
    f3 = (word >> 12) & 0x7
    rs1 = (word >> 15) & 0x1F
    rs2 = (word >> 20) & 0x1F
    f7 = word >> 25
    r = lambda n: f"x{n}"  # noqa: E731

    if op == OP_R:
        for name, (a, b) in R_TYPE.items():
            if (a, b) == (f3, f7):
                return f"{name} {r(rd)}, {r(rs1)}, {r(rs2)}"
    elif op == OP_I:
        if f3 in (1, 5):
            for name, (a, b) in I_SHIFT.items():
                if (a, b) == (f3, f7):
                    return f"{name} {r(rd)}, {r(rs1)}, {rs2}"
        else:
            for name, a in I_ARITH.items():
                if a == f3:
                    return f"{name} {r(rd)}, {r(rs1)}, {_sext(word >> 20, 12)}"
    elif op == OP_LOAD:
        for name, a in LOADS.items():
            if a == f3:
                return f"{name} {r(rd)}, {_sext(word >> 20, 12)}({r(rs1)})"
    elif op == OP_STORE:
        imm = _sext(((word >> 25) << 5) | ((word >> 7) & 0x1F), 12)
        for name, a in STORES.items():
            if a == f3:
                return f"{name} {r(rs2)}, {imm}({r(rs1)})"
    elif op == OP_BRANCH:
        imm = _sext((((word >> 31) & 1) << 12) | (((word >> 7) & 1) << 11)
                    | (((word >> 25) & 0x3F) << 5) | (((word >> 8) & 0xF) << 1), 13)
        for name, a in BRANCHES.items():
            if a == f3:
                return f"{name} {r(rs1)}, {r(rs2)}, {imm:+d}"
    elif op == OP_JAL:
        imm = _sext((((word >> 31) & 1) << 20) | (((word >> 12) & 0xFF) << 12)
                    | (((word >> 20) & 1) << 11) | (((word >> 21) & 0x3FF) << 1), 21)
        return f"jal {r(rd)}, {imm:+d}"
    elif op == OP_JALR and f3 == 0:
        return f"jalr {r(rd)}, {_sext(word >> 20, 12)}({r(rs1)})"
    elif op == OP_LUI:
        return f"lui {r(rd)}, 0x{word >> 12:x}"
    return "??"


# ---------------------------------------------------------------------------
# Línea de comandos
# ---------------------------------------------------------------------------

def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description="Ensamblador RISC-V del TP final")
    parser.add_argument("source", help="archivo .asm")
    parser.add_argument("-o", "--output", help="archivo .hex de salida (por defecto, mismo nombre)")
    parser.add_argument("--listing", action="store_true", help="mostrar el listado ensamblado")
    args = parser.parse_args(argv)

    try:
        program = assemble_file(args.source)
    except AsmError as exc:
        print(f"{args.source}: error en {exc}", file=sys.stderr)
        return 1
    except OSError as exc:
        print(f"No se pudo leer {args.source}: {exc}", file=sys.stderr)
        return 1

    out = Path(args.output) if args.output else Path(args.source).with_suffix(".hex")
    out.write_text(program.to_hex(), encoding="ascii")

    for w in program.warnings:
        print(f"aviso: {w}", file=sys.stderr)
    if args.listing:
        print(program.listing_text())
    print(f"{len(program.words)} instrucciones ({program.length_bytes} bytes) -> {out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
