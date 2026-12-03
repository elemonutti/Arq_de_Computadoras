"""
TP final - Placa simulada.

Se comporta como la Basys 3 vista desde el puerto serie: recibe los mismos
paquetes que uart_command_controller.v, aplica las mismas reglas que
riscv_command_executor.v (longitudes, códigos de error, estados "ocupado") y
ejecuta el programa en el modelo ciclo a ciclo del pipeline.

    from protocol import Board
    from sim_board import SimPort
    board = Board(SimPort())          # en vez de Board.open_serial("COM5")

Con original=True reproduce el hardware sin los parches P1..P4.
Con realtime=True agrega la demora de transmitir a 19200 baudios.
"""

from __future__ import annotations

import time

from pipeline_model import Pipeline
import protocol as P

EXPECTED_LEN = {0x01: 8, 0x02: 4, 0x03: 0, 0x04: 0, 0x05: 1, 0x06: 1, 0x07: 4, 0x08: 0, 0x09: 0}
OK, UNKNOWN, BAD_LENGTH, BAD_CHECKSUM, BUSY, BAD_ADDRESS, DEBUG_ERROR = 0, 1, 2, 3, 4, 5, 6
RUN_SLICE = 20_000    # ciclos que avanza la placa "por cada consulta" en modo continuo


class SimPort:
    timeout = 1.0

    def __init__(self, original: bool = False, realtime: bool = False, baud: int = P.BAUD_RATE):
        self.cpu = Pipeline.original() if original else Pipeline()
        self.original = original
        self.realtime = realtime
        self.byte_time = 10 / baud
        self._rx = bytearray()     # bytes recibidos de la PC, todavía sin procesar
        self._tx = bytearray()     # respuesta pendiente hacia la PC
        self.run_active = False
        self.max_run_cycles = 50_000_000

    # ---- interfaz tipo serial.Serial -------------------------------------
    def write(self, data: bytes) -> int:
        if self.realtime:
            time.sleep(len(data) * self.byte_time)
        self._rx += data
        self._parse()
        return len(data)

    def read(self, n: int) -> bytes:
        out = bytes(self._tx[:n])
        del self._tx[:n]
        if self.realtime and out:
            time.sleep(len(out) * self.byte_time)
        return out

    def close(self):
        pass

    def reset_input_buffer(self):
        self._tx.clear()

    # ---- uart_command_controller -----------------------------------------
    def _parse(self):
        while True:
            # Descarta todo hasta el byte de sincronización
            while self._rx and self._rx[0] != P.SYNC:
                del self._rx[0]
            if len(self._rx) < 3:
                return
            cmd, length = self._rx[1], self._rx[2]
            if length > 8:
                if len(self._rx) < 3 + length + 1:
                    return
                del self._rx[:3 + length + 1]
                self._respond(cmd, BAD_LENGTH)
                continue
            if len(self._rx) < 3 + length + 1:
                return
            payload = bytes(self._rx[3:3 + length])
            checksum = self._rx[3 + length]
            del self._rx[:3 + length + 1]
            x = cmd ^ length
            for b in payload:
                x ^= b
            if x != checksum:
                self._respond(cmd, BAD_CHECKSUM)
            elif cmd not in EXPECTED_LEN:
                self._respond(cmd, UNKNOWN)
            elif length != EXPECTED_LEN[cmd]:
                self._respond(cmd, BAD_LENGTH)
            else:
                self._execute(cmd, payload)

    def _respond(self, cmd: int, status: int, data: int | None = None):
        body = [status] + (list((data & 0xFFFFFFFF).to_bytes(4, "little")) if data is not None else [])
        x = (cmd | 0x80) ^ len(body)
        for b in body:
            x ^= b
        self._tx += bytes([P.SYNC, cmd | 0x80, len(body), *body, x])

    # ---- riscv_command_executor ------------------------------------------
    def _advance_run(self):
        """Modo continuo: la placa sigue ejecutando mientras la PC espera."""
        if self.run_active:
            self.cpu.run(RUN_SLICE)
            if self.cpu.finished:
                self.run_active = False

    def _status_word(self) -> int:
        c, s = self.cpu, self.cpu.signals
        bits = [c.halted, c.pipeline_empty, c.program_done, c.program_end_pending,
                c.dmem_access_error, s.decode_illegal or s.wb_illegal_sel,
                s.load_use_hazard, s.memory_wait, s.redirect_accept]
        return sum(int(bool(b)) << i for i, b in enumerate(bits))

    def _execute(self, cmd: int, payload: bytes):
        self._advance_run()
        cpu = self.cpu
        u32 = int.from_bytes(payload[:4], "little") if len(payload) >= 4 else 0
        busy = self.run_active

        if cmd == P.CMD_WRITE_INSTRUCTION:
            if busy:
                return self._respond(cmd, BUSY)
            if u32 % 4 or u32 >= 4 * cpu.imem_words:
                return self._respond(cmd, BAD_ADDRESS)
            cpu.write_instruction(u32, int.from_bytes(payload[4:8], "little"))
            return self._respond(cmd, OK)

        if cmd == P.CMD_SET_PROGRAM_LENGTH:
            if busy:
                return self._respond(cmd, BUSY)
            if u32 % 4 or u32 > 4 * cpu.imem_words:
                return self._respond(cmd, BAD_ADDRESS)
            cpu.set_program_length(u32)
            return self._respond(cmd, OK)

        if cmd in (P.CMD_RUN, P.CMD_STEP):
            if busy or cpu.finished:
                return self._respond(cmd, BUSY)
            if cmd == P.CMD_STEP:
                cpu.cycle()
            else:
                self.run_active = True
                self._advance_run()
            return self._respond(cmd, OK)

        if cmd == P.CMD_READ_REGISTER:
            if payload[0] > 31:
                return self._respond(cmd, BAD_ADDRESS)
            if busy:
                return self._respond(cmd, BUSY)
            return self._respond(cmd, OK, cpu.regs[payload[0]])

        if cmd == P.CMD_READ_LATCH:
            if payload[0] > 0x7F:
                return self._respond(cmd, BAD_ADDRESS)
            if busy:
                return self._respond(cmd, BUSY)
            bank, fld = P.LATCH_BANKS[payload[0] >> 5], payload[0] & 31
            names = P.LATCH_FIELDS[bank]
            if fld >= len(names):
                return self._respond(cmd, DEBUG_ERROR, None)
            return self._respond(cmd, OK, cpu.latches()[bank][names[fld]])

        if cmd == P.CMD_READ_MEMORY:
            if busy:
                return self._respond(cmd, BUSY)
            value = cpu.read_dmem_word(u32)
            if value is None:
                return self._respond(cmd, DEBUG_ERROR)
            return self._respond(cmd, OK, value)

        if cmd == P.CMD_READ_STATUS:
            return self._respond(cmd, OK, self._status_word())

        if cmd == P.CMD_RESET_CPU:
            cpu.reset()
            cpu.program_length_valid = 0
            cpu.signals = cpu._combinational()
            self.run_active = False
            return self._respond(cmd, OK)
