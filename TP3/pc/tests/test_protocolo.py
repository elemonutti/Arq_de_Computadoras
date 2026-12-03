"""Prueba protocol.Board contra una placa falsa que imita al hardware (sin pipeline)."""
import os, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, ".."))
import assembler as A, iss, protocol as P
import cargar

EXPECTED_LEN = {1: 8, 2: 4, 3: 0, 4: 0, 5: 1, 6: 1, 7: 4, 8: 0, 9: 0}

class FakePort:
    """Responde como uart_command_controller + riscv_command_executor."""
    timeout = 1.0
    def __init__(self):
        self.out = bytearray(); self.imem = [0x13] * 256; self.length = None; self.sim = None
        self.packets = 0
    def write(self, data):
        assert data[0] == 0xA5
        cmd, ln, payload, cs = data[1], data[2], data[3:-1], data[-1]
        x = cmd ^ ln
        for b in payload: x ^= b
        self.packets += 1
        if x != cs: return self._resp(cmd, 3)
        if cmd not in EXPECTED_LEN: return self._resp(cmd, 1)
        if ln != EXPECTED_LEN[cmd]: return self._resp(cmd, 2)
        u = lambda o: int.from_bytes(payload[o:o+4], "little")
        if cmd == 1:
            addr = u(0)
            if addr % 4 or addr >= 1024: return self._resp(cmd, 5)
            self.imem[addr // 4] = u(4); return self._resp(cmd, 0)
        if cmd == 2:
            self.length = u(0); return self._resp(cmd, 0)
        if cmd == 9:
            self.length = None; self.sim = None; return self._resp(cmd, 0)
        if cmd == 3:
            self.sim = iss.ISS(self.imem[: self.length // 4]); self.sim.run(); return self._resp(cmd, 0)
        if cmd == 8:
            st = 0 if self.sim is None else (0b11 if self.sim.halted else 0b110)
            return self._resp(cmd, 0, st)
        if cmd == 5:
            return self._resp(cmd, 0, self.sim.regs[payload[0]] if self.sim else 0)
        if cmd == 7:
            a = u(0)
            if a >= 1024: return self._resp(cmd, 6)
            return self._resp(cmd, 0, self.sim.mem_word(a // 4) if self.sim else 0)
        if cmd == 6:
            bank, field = payload[0] >> 5, payload[0] & 31
            if field >= len(P.LATCH_FIELDS[P.LATCH_BANKS[bank]]): return self._resp(cmd, 6)
            return self._resp(cmd, 0, 0)
        return self._resp(cmd, 0)
    def _resp(self, cmd, status, data=None):
        body = [status] + (list(data.to_bytes(4, "little")) if data is not None else [])
        c = (cmd | 0x80) ^ len(body)
        for b in body: c ^= b
        self.out += bytes([0x00, 0xA5, cmd | 0x80, len(body), *body, c])  # 0x00: basura previa
    def read(self, n):
        r = bytes(self.out[:n]); del self.out[:n]; return r

ok = True
for name in sorted(os.listdir(os.path.join(HERE, "..", "ejemplos"))):
    if not name.endswith(".asm"): continue
    prog = A.assemble_file(os.path.join(HERE, "..", "ejemplos", name))
    port = FakePort(); board = P.Board(port)
    board.load_program(prog.words)
    st = board.run_until_done()
    sim = iss.run_program(prog.words)
    import io, contextlib
    with contextlib.redirect_stdout(io.StringIO()):
        diffs = cargar.compare(board, sim)
    regs = board.read_registers()
    good = regs == sim.regs and st.finished and diffs == 0
    print(f"[{name}] {'OK' if good else 'FALLA'}  ({board.bytes_sent} bytes enviados, {board.bytes_received} recibidos, flags={st.flags()})")
    ok &= good

# Errores del protocolo
board = P.Board(FakePort())
for desc, fn in [("dirección desalineada", lambda: board.write_instruction(2, 0)),
                 ("campo de latch inválido", lambda: board.read_latch("IF/ID", 10)),
                 ("memoria fuera de rango", lambda: board.read_memory(4096))]:
    try: fn(); print("NO FALLÓ:", desc); ok = False
    except P.CommandError as e: print(f"[error esperado] {desc}: {e}")
port = FakePort(); board = P.Board(port)
port.write(bytes([0xA5, 0x08, 0x00, 0xFF]))   # checksum malo a mano
status, _ = board._read_response(0x08)
print(f"[checksum] paquete corrupto -> status 0x{status:02x} ({P.STATUS_NAMES[status]})")
ok &= status == 0x03
print("latches:", board.read_latches()["IF/ID"])
sys.exit(0 if ok else 1)
