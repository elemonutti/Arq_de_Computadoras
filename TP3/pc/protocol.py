"""
TP final - Comunicación con la Debug Unit por UART.

Implementa el protocolo de D-87:
    PC -> FPGA:  A5 | CMD | LEN | PAYLOAD... | XOR(CMD, LEN, PAYLOAD)
    FPGA -> PC:  A5 | CMD|0x80 | LEN | STATUS [| DATA x4] | XOR(...)
Todos los valores de 32 bits viajan en little-endian.

La clase Board funciona con cualquier objeto que tenga write(bytes),
read(n) y un atributo timeout: un serial.Serial real o una placa simulada.
"""

from __future__ import annotations

import time
from dataclasses import dataclass

BAUD_RATE = 19200
SYNC = 0xA5

CMD_WRITE_INSTRUCTION = 0x01
CMD_SET_PROGRAM_LENGTH = 0x02
CMD_RUN = 0x03
CMD_STEP = 0x04
CMD_READ_REGISTER = 0x05
CMD_READ_LATCH = 0x06
CMD_READ_MEMORY = 0x07
CMD_READ_STATUS = 0x08
CMD_RESET_CPU = 0x09

STATUS_NAMES = {
    0x00: "OK",
    0x01: "comando desconocido",
    0x02: "longitud inválida",
    0x03: "checksum inválido",
    0x04: "ocupado",
    0x05: "dirección inválida",
    0x06: "error de debug",
}

# Bits de READ_STATUS (riscv_command_executor.v, pack_status)
STATUS_BITS = [
    "halted", "pipeline_empty", "program_done", "end_pending",
    "memory_error", "illegal_instruction", "load_use_hazard",
    "memory_wait", "redirect",
]

# Campos de los latches (riscv_pipeline.v). Índice = banco * 32 + campo.
LATCH_FIELDS = {
    "IF/ID": ["valid", "pc", "pc4", "instruction"],
    "ID/EX": ["valid", "pc", "pc4", "rs1_value", "rs2_value", "immediate", "rs1", "rs2",
              "rd", "funct3", "alu_op", "wb_sel", "branch_type", "reg_write", "mem_read",
              "mem_write", "alu_src", "jump", "jalr"],
    "EX/MEM": ["valid", "pc4", "alu_result", "store_data", "rd", "funct3", "wb_sel",
               "reg_write", "mem_read", "mem_write"],
    "MEM/WB": ["valid", "pc4", "alu_result", "memory_data", "rd", "wb_sel", "reg_write"],
}
LATCH_BANKS = list(LATCH_FIELDS)

DMEM_WORDS = 256
IMEM_WORDS = 256


class ProtocolError(Exception):
    pass


class CommandError(ProtocolError):
    """La placa respondió con un STATUS distinto de OK."""

    def __init__(self, cmd: int, status: int):
        self.cmd, self.status = cmd, status
        super().__init__(f"comando 0x{cmd:02x}: {STATUS_NAMES.get(status, f'0x{status:02x}')}")


@dataclass
class Status:
    raw: int

    def __getattr__(self, name):
        if name in STATUS_BITS:
            return bool(self.raw >> STATUS_BITS.index(name) & 1)
        raise AttributeError(name)

    @property
    def finished(self) -> bool:
        return self.halted or self.program_done

    def flags(self) -> list[str]:
        return [n for i, n in enumerate(STATUS_BITS) if self.raw >> i & 1]


def u32_le(value: int) -> list[int]:
    return list((value & 0xFFFFFFFF).to_bytes(4, "little"))


def build_packet(cmd: int, payload=()) -> bytes:
    payload = list(payload)
    checksum = cmd ^ len(payload)
    for b in payload:
        checksum ^= b
    return bytes([SYNC, cmd, len(payload), *payload, checksum])


class Board:
    """Cliente de la Debug Unit."""

    def __init__(self, port):
        self.port = port
        self.bytes_sent = 0
        self.bytes_received = 0

    @classmethod
    def open_serial(cls, device: str, baud: int = BAUD_RATE, timeout: float = 1.0) -> "Board":
        import serial  # pyserial
        return cls(serial.Serial(device, baud, bytesize=8, parity="N", stopbits=1, timeout=timeout, write_timeout=2))

    def close(self):
        if hasattr(self.port, "close"):
            self.port.close()

    # ---- transporte ------------------------------------------------------
    def _read_exact(self, n: int) -> bytes:
        data = self.port.read(n)
        if len(data) != n:
            raise ProtocolError("timeout esperando respuesta de la placa")
        self.bytes_received += n
        return data

    def _read_response(self, cmd: int) -> tuple[int, int | None]:
        deadline = time.monotonic() + max(getattr(self.port, "timeout", 1.0) or 1.0, 0.1)
        while True:
            b = self._read_exact(1)
            if b[0] == SYNC:
                break
            if time.monotonic() > deadline:
                raise ProtocolError("no llegó el byte de sincronización")
        resp_cmd, length = self._read_exact(2)
        body = self._read_exact(length + 1)
        content, checksum = body[:-1], body[-1]
        expected = resp_cmd ^ length
        for b in content:
            expected ^= b
        if checksum != expected:
            raise ProtocolError(f"checksum de respuesta inválido ({checksum:#04x} != {expected:#04x})")
        if resp_cmd != (cmd | 0x80):
            raise ProtocolError(f"respuesta a otro comando ({resp_cmd:#04x})")
        if length not in (1, 5):
            raise ProtocolError(f"largo de respuesta inesperado ({length})")
        data = int.from_bytes(content[1:5], "little") if length == 5 else None
        return content[0], data

    def command(self, cmd: int, payload=()) -> int | None:
        packet = build_packet(cmd, payload)
        self.port.write(packet)
        self.bytes_sent += len(packet)
        status, data = self._read_response(cmd)
        if status != 0x00:
            raise CommandError(cmd, status)
        return data

    # ---- comandos --------------------------------------------------------
    def reset_cpu(self):
        self.command(CMD_RESET_CPU)

    def write_instruction(self, address: int, word: int):
        self.command(CMD_WRITE_INSTRUCTION, u32_le(address) + u32_le(word))

    def set_program_length(self, length_bytes: int):
        self.command(CMD_SET_PROGRAM_LENGTH, u32_le(length_bytes))

    def run(self):
        self.command(CMD_RUN)

    def step(self):
        self.command(CMD_STEP)

    def status(self) -> Status:
        return Status(self.command(CMD_READ_STATUS))

    def read_register(self, index: int) -> int:
        return self.command(CMD_READ_REGISTER, [index])

    def read_latch(self, bank: str | int, field: str | int) -> int:
        b = LATCH_BANKS.index(bank) if isinstance(bank, str) else bank
        f = LATCH_FIELDS[LATCH_BANKS[b]].index(field) if isinstance(field, str) else field
        return self.command(CMD_READ_LATCH, [(b << 5) | f])

    def read_memory(self, byte_address: int) -> int:
        return self.command(CMD_READ_MEMORY, u32_le(byte_address))

    # ---- operaciones compuestas -----------------------------------------
    def load_program(self, words: list[int], progress=None):
        """Reprograma el procesador (D-90): reset, escribir IMEM y fijar la longitud."""
        if len(words) > IMEM_WORDS:
            raise ValueError(f"el programa tiene {len(words)} instrucciones (máximo {IMEM_WORDS})")
        self.reset_cpu()
        for i, w in enumerate(words):
            self.write_instruction(4 * i, w)
            if progress:
                progress(i + 1, len(words))
        self.set_program_length(4 * len(words))

    def run_until_done(self, timeout: float = 5.0) -> Status:
        self.run()
        deadline = time.monotonic() + timeout
        while True:
            st = self.status()
            if st.finished:
                return st
            if time.monotonic() > deadline:
                raise ProtocolError("el programa no terminó (¿bucle infinito? usar reset)")
            time.sleep(0.01)

    def read_registers(self) -> list[int]:
        return [self.read_register(i) for i in range(32)]

    def read_latches(self) -> dict[str, dict[str, int]]:
        return {bank: {name: self.read_latch(bank, name) for name in fields}
                for bank, fields in LATCH_FIELDS.items()}

    def read_memory_range(self, first_word: int, count: int) -> list[int]:
        return [self.read_memory(4 * (first_word + i)) for i in range(count)]
