"""
TP final - Modelo ciclo a ciclo del pipeline (espejo del Verilog).

Reproduce en Python, señal por señal, el comportamiento de riscv_pipeline.v y
sus submódulos, para poder usar la interfaz sin la placa:

  if_stage / instruction_memory  lectura síncrona + registros request_pc (D-61)
  hazard_detection_unit          stall load-use (D-53..55)
  id_stage / control_unit        decodificación, banco con bypass WB->ID (D-31)
  ex_stage / forwarding_unit     forwarding EX/MEM y MEM/WB, branch en EX (D-66)
  mem_stage / data_memory        load en dos fases con memory_wait (D-60, D-67)
  wb_stage                       selección ALU / MEM / PC+4
  pipeline_control               prioridades, flush doble por redirect (D-74),
                                 HALT (D-82) y fin por longitud (D-83)

Cada llamada a cycle() equivale a un flanco de clock con run_enable = 1. Con
run_enable = 0 el hardware no cambia de estado, así que no hace falta modelarlo.
Los nombres de los campos coinciden con los de LATCH_FIELDS en protocol.py.
"""

from __future__ import annotations

from dataclasses import dataclass, field, fields

M32 = 0xFFFFFFFF
NOP = 0x00000013
HALT = 0x0000000B

# Códigos internos (control_unit.v / alu_rv32.v)
ALU_ADD, ALU_SUB, ALU_AND, ALU_OR, ALU_XOR, ALU_SLL, ALU_SRL, ALU_SRA, ALU_SLT, ALU_SLTU, ALU_PASS_B = range(11)
ALU_NAMES = ["ADD", "SUB", "AND", "OR", "XOR", "SLL", "SRL", "SRA", "SLT", "SLTU", "PASS_B"]
WB_ALU, WB_MEM, WB_PC4 = 0, 1, 2
WB_NAMES = ["ALU", "MEM", "PC+4", "??"]
BR_NONE, BR_BEQ, BR_BNE = 0, 1, 2
BR_NAMES = ["-", "BEQ", "BNE", "??"]


def s32(v: int) -> int:
    v &= M32
    return v - (1 << 32) if v & 0x80000000 else v


# ---------------------------------------------------------------------------
# Lógica combinacional de ID (control_unit.v + immediate_generator.v)
# ---------------------------------------------------------------------------

@dataclass
class Control:
    reg_write: int = 0
    mem_read: int = 0
    mem_write: int = 0
    alu_src: int = 0
    alu_op: int = ALU_ADD
    wb_sel: int = WB_ALU
    branch_type: int = BR_NONE
    jump: int = 0
    jalr: int = 0
    valid: int = 0


def control_unit(instr: int) -> Control:
    c = Control()
    op = instr & 0x7F
    f3 = (instr >> 12) & 7
    f7 = (instr >> 25) & 0x7F
    if op == 0x33:
        table = {(0, 0x00): ALU_ADD, (0, 0x20): ALU_SUB, (1, 0): ALU_SLL, (2, 0): ALU_SLT,
                 (3, 0): ALU_SLTU, (4, 0): ALU_XOR, (5, 0): ALU_SRL, (5, 0x20): ALU_SRA,
                 (6, 0): ALU_OR, (7, 0): ALU_AND}
        if (f3, f7) in table:
            c.alu_op, c.valid, c.reg_write = table[(f3, f7)], 1, 1
    elif op == 0x13:
        c.alu_src = 1
        if f3 in (0, 2, 3, 4, 6, 7):
            c.alu_op = {0: ALU_ADD, 2: ALU_SLT, 3: ALU_SLTU, 4: ALU_XOR, 6: ALU_OR, 7: ALU_AND}[f3]
            c.valid = 1
        elif f3 == 1 and f7 == 0:
            c.alu_op, c.valid = ALU_SLL, 1
        elif f3 == 5 and f7 == 0:
            c.alu_op, c.valid = ALU_SRL, 1
        elif f3 == 5 and f7 == 0x20:
            c.alu_op, c.valid = ALU_SRA, 1
        if c.valid:
            c.reg_write, c.wb_sel = 1, WB_ALU
        else:
            c.alu_src = 0
    elif op == 0x03:
        if f3 in (0, 1, 2, 4, 5):
            c.valid = c.reg_write = c.mem_read = c.alu_src = 1
            c.alu_op, c.wb_sel = ALU_ADD, WB_MEM
    elif op == 0x23:
        if f3 in (0, 1, 2):
            c.valid = c.mem_write = c.alu_src = 1
            c.alu_op = ALU_ADD
    elif op == 0x63:
        if f3 == 0:
            c.valid, c.branch_type, c.alu_op = 1, BR_BEQ, ALU_SUB
        elif f3 == 1:
            c.valid, c.branch_type, c.alu_op = 1, BR_BNE, ALU_SUB
    elif op == 0x6F:
        c.valid = c.reg_write = c.jump = 1
        c.wb_sel = WB_PC4
    elif op == 0x67:
        if f3 == 0:
            c.valid = c.reg_write = c.jump = c.jalr = 1
            c.wb_sel = WB_PC4
    elif op == 0x0B:
        c.valid = 1
    elif op == 0x37:
        c.valid = c.reg_write = c.alu_src = 1
        c.alu_op, c.wb_sel = ALU_PASS_B, WB_ALU
    return c


def _sx(value: int, bits: int) -> int:
    value &= (1 << bits) - 1
    return (value - (1 << bits)) & M32 if value >> (bits - 1) else value


def immediate_generator(instr: int) -> int:
    op = instr & 0x7F
    if op in (0x03, 0x13, 0x67):
        return _sx(instr >> 20, 12)
    if op == 0x23:
        return _sx(((instr >> 25) << 5) | ((instr >> 7) & 0x1F), 12)
    if op == 0x63:
        return _sx((((instr >> 31) & 1) << 12) | (((instr >> 7) & 1) << 11)
                   | (((instr >> 25) & 0x3F) << 5) | (((instr >> 8) & 0xF) << 1), 13)
    if op == 0x37:
        return instr & 0xFFFFF000
    if op == 0x6F:
        return _sx((((instr >> 31) & 1) << 20) | (((instr >> 12) & 0xFF) << 12)
                   | (((instr >> 20) & 1) << 11) | (((instr >> 21) & 0x3FF) << 1), 21)
    return 0


def alu(a: int, b: int, op: int) -> int:
    sh = b & 31
    if op == ALU_ADD:
        return (a + b) & M32
    if op == ALU_SUB:
        return (a - b) & M32
    if op == ALU_AND:
        return a & b
    if op == ALU_OR:
        return a | b
    if op == ALU_XOR:
        return a ^ b
    if op == ALU_SLL:
        return (a << sh) & M32
    if op == ALU_SRL:
        return a >> sh
    if op == ALU_SRA:
        return (s32(a) >> sh) & M32
    if op == ALU_SLT:
        return int(s32(a) < s32(b))
    if op == ALU_SLTU:
        return int(a < b)
    if op == ALU_PASS_B:
        return b
    return 0


def uses_rs(instr: int) -> tuple[bool, bool]:
    """hazard_detection_unit: qué fuentes lee realmente la instrucción."""
    op = instr & 0x7F
    if op in (0x33, 0x23, 0x63):
        return True, True
    if op in (0x13, 0x03, 0x67):
        return True, False
    return False, False


# ---------------------------------------------------------------------------
# Registros de pipeline
# ---------------------------------------------------------------------------

@dataclass
class IFID:
    valid: int = 0
    pc: int = 0
    pc4: int = 0
    instruction: int = 0


@dataclass
class IDEX:
    valid: int = 0
    pc: int = 0
    pc4: int = 0
    rs1_value: int = 0
    rs2_value: int = 0
    immediate: int = 0
    rs1: int = 0
    rs2: int = 0
    rd: int = 0
    funct3: int = 0
    alu_op: int = 0
    wb_sel: int = 0
    branch_type: int = 0
    reg_write: int = 0
    mem_read: int = 0
    mem_write: int = 0
    alu_src: int = 0
    jump: int = 0
    jalr: int = 0


@dataclass
class EXMEM:
    valid: int = 0
    pc4: int = 0
    alu_result: int = 0
    store_data: int = 0
    rd: int = 0
    funct3: int = 0
    wb_sel: int = 0
    reg_write: int = 0
    mem_read: int = 0
    mem_write: int = 0


@dataclass
class MEMWB:
    valid: int = 0
    pc4: int = 0
    alu_result: int = 0
    memory_data: int = 0
    rd: int = 0
    wb_sel: int = 0
    reg_write: int = 0


def as_dict(latch) -> dict[str, int]:
    return {f.name: getattr(latch, f.name) for f in fields(latch)}


# ---------------------------------------------------------------------------
# Señales combinacionales de un ciclo (útiles también para mostrar)
# ---------------------------------------------------------------------------

@dataclass
class Signals:
    load_use_hazard: bool = False
    memory_wait: bool = False
    redirect_valid: bool = False
    redirect_accept: bool = False
    redirect_target: int = 0
    halt_detect: bool = False
    program_end_detect: bool = False
    pipeline_empty: bool = True
    forward_a: int = 0
    forward_b: int = 0
    fetch_enable: bool = True
    if_id_stall: bool = False
    if_id_flush: bool = False
    id_ex_stall: bool = False
    id_ex_flush: bool = False
    ex_mem_stall: bool = False
    mem_wb_stall: bool = False
    decode_illegal: bool = False
    wb_illegal_sel: bool = False
    wb_reg_write: bool = False
    wb_rd: int = 0
    wb_data: int = 0


# ---------------------------------------------------------------------------
# Pipeline completo
# ---------------------------------------------------------------------------

@dataclass
class Pipeline:
    imem_words: int = 256
    dmem_words: int = 256
    # Correcciones propuestas (ver CORRECCIONES_PIPELINE.md).
    # False reproduce el hardware original; True, el hardware con el parche.
    #   P1 fix_fetch_consume : if_stage.v, la respuesta de la IMEM se consume una sola vez
    #   P2 fix_end_redirect  : pipeline_control.v, un redirect cancela el fin de programa
    #   P3 fix_end_flush     : pipeline_control.v, limpia IF/ID en la fase de fin si
    #                          hay un flush de redirect pendiente
    #   P4 fix_mem_wait_hold : pipeline_control.v, MEM/WB se congela durante memory_wait
    fix_fetch_consume: bool = True
    fix_end_redirect: bool = True
    fix_end_flush: bool = True
    fix_mem_wait_hold: bool = True

    @classmethod
    def original(cls, **kw) -> "Pipeline":
        return cls(fix_fetch_consume=False, fix_end_redirect=False, fix_end_flush=False,
                   fix_mem_wait_hold=False, **kw)

    def __post_init__(self):
        # Memorias: sin reset en el hardware (se conservan en RESET_CPU, D-90)
        self.imem = [NOP] * self.imem_words
        self.dmem = [0] * self.dmem_words
        self.imem_out_instr = 0          # registro de salida de la IMEM síncrona
        self.imem_out_valid = 0
        self.dmem_read_data = 0          # registros de data_memory (sin reset)
        self.dmem_read_valid = 0
        self.dmem_access_error = 0
        self.program_length_valid = 0
        self.program_length = 0
        self.cycles = 0
        self.reset()

    def reset(self):
        """rst = 1 durante un flanco (CMD_RESET_CPU)."""
        self.pc = 0
        self.request_pc = self.request_pc4 = 0
        self.request_valid = 0
        self.if_id, self.id_ex, self.ex_mem, self.mem_wb = IFID(), IDEX(), EXMEM(), MEMWB()
        self.regs = [0] * 32
        self.load_pending = 0
        self.halt_pending = self.halted = 0
        self.program_end_capture_pending = self.program_end_drain_pending = 0
        self.program_done = 0
        self.redirect_flush_pending = 0
        self.cycles = 0
        self.signals = self._combinational()

    # ---- programación ----------------------------------------------------
    def write_instruction(self, byte_address: int, word: int):
        if byte_address % 4 == 0 and byte_address < 4 * self.imem_words:
            self.imem[byte_address // 4] = word & M32

    def set_program_length(self, length_bytes: int, valid: bool = True):
        self.program_length = length_bytes & M32
        self.program_length_valid = int(valid)
        self.signals = self._combinational()

    # ---- lectura de estado (Debug Unit) ----------------------------------
    @property
    def pipeline_empty(self) -> bool:
        return not (self.if_id.valid or self.id_ex.valid or self.ex_mem.valid or self.mem_wb.valid)

    @property
    def program_end_pending(self) -> bool:
        return bool(self.program_end_capture_pending or self.program_end_drain_pending)

    def read_dmem_word(self, byte_address: int) -> int | None:
        if byte_address % 4 or byte_address >= 4 * self.dmem_words:
            return None
        return self.dmem[byte_address // 4]

    # ---- data_memory (comb) ----------------------------------------------
    def _dmem_aligned(self, addr: int, f3: int, read: bool, write: bool) -> bool:
        if addr >> 2 >= self.dmem_words:
            return False
        if read:
            return {0: True, 4: True, 1: addr & 1 == 0, 5: addr & 1 == 0, 2: addr & 3 == 0}.get(f3, False)
        if write:
            return {0: True, 1: addr & 1 == 0, 2: addr & 3 == 0}.get(f3, False)
        return False

    def _load_value(self, addr: int, f3: int) -> int:
        w = self.dmem[(addr >> 2) % self.dmem_words]
        b = (w >> (8 * (addr & 3))) & 0xFF
        h = (w >> 16) & 0xFFFF if addr & 2 else w & 0xFFFF
        if f3 == 0:
            return _sx(b, 8)
        if f3 == 4:
            return b
        if f3 == 1:
            return _sx(h, 16)
        if f3 == 5:
            return h
        if f3 == 2:
            return w
        return 0

    # ---- lógica combinacional --------------------------------------------
    def _combinational(self) -> Signals:
        s = Signals()
        ifid, idex, exmem, memwb = self.if_id, self.id_ex, self.ex_mem, self.mem_wb

        # WB (wb_stage.v)
        s.wb_reg_write = bool(memwb.valid and memwb.reg_write and memwb.rd != 0 and memwb.wb_sel != 3)
        s.wb_rd = memwb.rd
        s.wb_data = [memwb.alu_result, memwb.memory_data, memwb.pc4, 0][memwb.wb_sel & 3]
        s.wb_illegal_sel = bool(memwb.valid and memwb.wb_sel == 3)

        # EX (forwarding_unit.v + ex_stage.v)
        def fwd(rs):
            if exmem.reg_write and exmem.rd != 0 and exmem.rd == rs:
                return 0 if exmem.mem_read else 2
            if memwb.reg_write and memwb.rd != 0 and memwb.rd == rs:
                return 1
            return 0
        s.forward_a, s.forward_b = fwd(idex.rs1), fwd(idex.rs2)
        pick = lambda f, v: exmem.alu_result if f == 2 else (s.wb_data if f == 1 else v)  # noqa: E731
        self._fwd_rs1 = pick(s.forward_a, idex.rs1_value)
        self._fwd_rs2 = pick(s.forward_b, idex.rs2_value)
        operand_b = idex.immediate if idex.alu_src else self._fwd_rs2
        self._alu_result = alu(self._fwd_rs1, operand_b, idex.alu_op)
        equal = self._fwd_rs1 == self._fwd_rs2
        branch_taken = bool(idex.valid and ((idex.branch_type == BR_BEQ and equal)
                                            or (idex.branch_type == BR_BNE and not equal)))
        s.redirect_valid = bool(idex.valid and (idex.jump or branch_taken))
        s.redirect_target = ((self._fwd_rs1 + idex.immediate) & M32 & ~1) if idex.jalr \
            else (idex.pc + idex.immediate) & M32

        # MEM (mem_stage.v)
        s.memory_wait = bool(exmem.valid and exmem.mem_read and not self.load_pending)

        # Hazard load-use (hazard_detection_unit.v)
        u1, u2 = uses_rs(ifid.instruction)
        rs1, rs2 = (ifid.instruction >> 15) & 31, (ifid.instruction >> 20) & 31
        s.load_use_hazard = bool(ifid.valid and idex.valid and idex.mem_read and idex.rd != 0
                                 and ((u1 and rs1 == idex.rd) or (u2 and rs2 == idex.rd)))

        # Decodificación (para la bandera illegal)
        ctrl = control_unit(ifid.instruction)
        s.decode_illegal = bool(ifid.valid and not ctrl.valid)

        # riscv_pipeline.v
        s.halt_detect = bool(ifid.valid and ifid.instruction == HALT)
        s.program_end_detect = bool(self.program_length_valid and self.program_length % 4 == 0
                                    and self.pc >= self.program_length
                                    and not self.halted and not self.program_done)
        s.pipeline_empty = self.pipeline_empty

        # pipeline_control.v (bloque combinacional, en orden de prioridad)
        if s.memory_wait:
            s.fetch_enable, s.if_id_stall, s.id_ex_stall, s.ex_mem_stall = False, True, True, True
            # Corrección 3: congelar también MEM/WB para que la instrucción
            # retenida en ID/EX no pierda el forwarding desde MEM/WB.
            s.mem_wb_stall = self.fix_mem_wait_hold
        elif s.load_use_hazard:
            s.fetch_enable, s.if_id_stall, s.id_ex_flush = False, True, True
        elif s.redirect_valid:
            s.redirect_accept, s.if_id_flush, s.id_ex_flush = True, True, True
        elif self.halted or self.halt_pending or self.program_done or self.program_end_drain_pending:
            s.fetch_enable, s.if_id_flush = False, True
        elif self.program_end_capture_pending or s.program_end_detect:
            s.fetch_enable = False
            if self.fix_end_flush and self.redirect_flush_pending:
                # P3: la respuesta en vuelo es del camino equivocado.
                s.if_id_flush = True
        elif self.redirect_flush_pending:
            s.if_id_flush = True
        elif s.halt_detect:
            s.fetch_enable, s.if_id_flush = False, True
        return s

    # ---- un flanco de clock con run_enable = 1 ---------------------------
    def cycle(self) -> Signals:
        s = self._combinational()
        ifid, idex, exmem, memwb = self.if_id, self.id_ex, self.ex_mem, self.mem_wb

        # --- pipeline_control: registros de estado
        halt_pending, halted = self.halt_pending, self.halted
        if s.halt_detect and not s.memory_wait and not s.load_use_hazard and not s.redirect_valid \
                and not self.redirect_flush_pending:
            halt_pending = 1
        if self.halt_pending and s.pipeline_empty:
            halted = 1

        cap, drain, done = self.program_end_capture_pending, self.program_end_drain_pending, self.program_done
        if s.redirect_accept and self.fix_end_redirect:
            # P2: un salto más viejo redirige el PC; el fin de programa
            # detectado sobre el camino secuencial deja de valer.
            cap, drain = 0, 0
        elif s.program_end_detect and not s.memory_wait and not s.load_use_hazard and not s.redirect_valid \
                and not self.redirect_flush_pending and not self.halt_pending and not self.halted \
                and not self.program_end_capture_pending and not self.program_end_drain_pending:
            cap = 1
        elif self.program_end_capture_pending:
            cap, drain = 0, 1
        if self.program_end_drain_pending and s.pipeline_empty:
            done, drain = 1, 0
        redirect_flush_pending = int(s.redirect_accept)

        # --- IF: PC, IMEM síncrona y etiquetas de la petición
        next_pc = s.redirect_target if s.redirect_accept else (self.pc + 4) & M32
        pc, req_pc, req_pc4, req_valid = self.pc, self.request_pc, self.request_pc4, self.request_valid
        out_instr, out_valid = self.imem_out_instr, self.imem_out_valid
        if s.fetch_enable:
            if self.pc % 4 == 0 and self.pc < 4 * self.imem_words:
                out_instr, out_valid = self.imem[self.pc // 4], 1
            else:
                out_instr, out_valid = NOP, 0
            req_pc, req_pc4, req_valid = self.pc, (self.pc + 4) & M32, 1
            pc = next_pc
        elif self.fix_fetch_consume and not s.if_id_stall:
            # P1: sin petición nueva, la respuesta pendiente ya fue tomada
            # (o descartada) por IF/ID en este flanco.
            req_valid = 0

        # --- IF/ID
        if s.if_id_flush:
            new_ifid = IFID()
        elif s.if_id_stall:
            new_ifid = ifid
        else:
            new_ifid = IFID(int(self.imem_out_valid and self.request_valid), self.request_pc,
                            self.request_pc4, self.imem_out_instr)

        # --- ID: decodificación + banco de registros con bypass WB->ID
        instr = ifid.instruction
        ctrl = control_unit(instr)
        ra1, ra2, rd = (instr >> 15) & 31, (instr >> 20) & 31, (instr >> 7) & 31

        def read_reg(a):
            if a == 0:
                return 0
            return s.wb_data if (s.wb_reg_write and s.wb_rd == a) else self.regs[a]
        decode_valid = int(ifid.valid and ctrl.valid and instr != HALT)
        if s.id_ex_flush:
            new_idex = IDEX()
        elif s.id_ex_stall:
            new_idex = idex
        else:
            new_idex = IDEX(decode_valid, ifid.pc, ifid.pc4, read_reg(ra1), read_reg(ra2),
                            immediate_generator(instr), ra1, ra2, rd, (instr >> 12) & 7,
                            ctrl.alu_op, ctrl.wb_sel, ctrl.branch_type,
                            ctrl.reg_write & decode_valid, ctrl.mem_read & decode_valid,
                            ctrl.mem_write & decode_valid, ctrl.alu_src,
                            ctrl.jump & decode_valid, ctrl.jalr & decode_valid)

        # --- EX/MEM (ex_mem_flush nunca se activa)
        if s.ex_mem_stall:
            new_exmem = exmem
        else:
            new_exmem = EXMEM(idex.valid, idex.pc4, self._alu_result, self._fwd_rs2, idex.rd,
                              idex.funct3, idex.wb_sel, int(idex.reg_write and idex.valid),
                              int(idex.mem_read and idex.valid), int(idex.mem_write and idex.valid))

        # --- MEM: memoria de datos y MEM/WB
        memory_read = bool(exmem.valid and exmem.mem_read and not self.load_pending)
        memory_write = bool(exmem.valid and exmem.mem_write and not self.load_pending)
        in_valid = int(exmem.valid and ((self.load_pending and self.dmem_read_valid) if exmem.mem_read else 1))
        mem_data = self.dmem_read_data if exmem.mem_read else 0
        if s.mem_wb_stall:
            new_memwb = memwb
        else:
            new_memwb = MEMWB(in_valid, exmem.pc4, exmem.alu_result, mem_data, exmem.rd, exmem.wb_sel,
                              int(exmem.reg_write and exmem.valid))

        addr, f3 = exmem.alu_result, exmem.funct3
        read_data, read_valid, access_error = self.dmem_read_data, 0, 0
        if memory_read or memory_write:
            aligned = self._dmem_aligned(addr, f3, memory_read, memory_write)
            access_error = int(not aligned)
            if aligned:
                if memory_write:
                    i, w = addr >> 2, self.dmem[addr >> 2]
                    if f3 == 0:
                        sh = 8 * (addr & 3)
                        w = (w & ~(0xFF << sh)) | ((exmem.store_data & 0xFF) << sh)
                    elif f3 == 1:
                        sh = 16 if addr & 2 else 0
                        w = (w & ~(0xFFFF << sh)) | ((exmem.store_data & 0xFFFF) << sh)
                    elif f3 == 2:
                        w = exmem.store_data
                    self.dmem[i] = w & M32
                else:
                    read_data, read_valid = self._load_value(addr, f3), 1

        if memory_read:
            load_pending = 1
        else:
            load_pending = 0

        # --- WB: escritura en el banco de registros
        if s.wb_reg_write:
            self.regs[s.wb_rd] = s.wb_data

        # --- actualizar todo el estado (flanco)
        self.pc, self.request_pc, self.request_pc4, self.request_valid = pc, req_pc, req_pc4, req_valid
        self.imem_out_instr, self.imem_out_valid = out_instr, out_valid
        self.if_id, self.id_ex, self.ex_mem, self.mem_wb = new_ifid, new_idex, new_exmem, new_memwb
        self.dmem_read_data, self.dmem_read_valid, self.dmem_access_error = read_data, read_valid, access_error
        self.load_pending = load_pending
        self.halt_pending, self.halted = halt_pending, halted
        self.program_end_capture_pending, self.program_end_drain_pending = cap, drain
        self.program_done = done
        self.redirect_flush_pending = redirect_flush_pending
        self.cycles += 1
        self.signals = self._combinational()
        return s

    @property
    def finished(self) -> bool:
        return bool(self.halted or self.program_done)

    def run(self, max_cycles: int = 1_000_000) -> int:
        start = self.cycles
        while not self.finished and self.cycles - start < max_cycles:
            self.cycle()
        return self.cycles - start

    def latches(self) -> dict[str, dict[str, int]]:
        return {"IF/ID": as_dict(self.if_id), "ID/EX": as_dict(self.id_ex),
                "EX/MEM": as_dict(self.ex_mem), "MEM/WB": as_dict(self.mem_wb)}
