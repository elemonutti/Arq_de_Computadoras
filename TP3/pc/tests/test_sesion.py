"""Sesión + placa simulada: paso a paso, continuo, reset y verificación de cada ejemplo."""
import io, os, sys, contextlib
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, ".."))
from protocol import Board
from sim_board import SimPort
from session import Session, SessionError
import consola

EJ = os.path.join(HERE, "..", "ejemplos")
ok = True
for name in sorted(f for f in os.listdir(EJ) if f.endswith(".asm")):
    s = Session(Board(SimPort()))
    s.load_file(os.path.join(EJ, name))
    n = 0
    while not s.finished and n < 1000:
        s.step(); n += 1
    a = s.verify()
    s.reset(); s.run()
    b = s.verify()
    good = a == [] and b == []
    ok &= good
    print(f"[{name}] {'OK' if good else 'FALLA'}  ({n} ciclos paso a paso)")

# El hardware original falla en 03_saltos (función al final) y la verificación lo detecta
s = Session(Board(SimPort(original=True)))
s.load_file(os.path.join(EJ, "03_saltos.asm")); s.run()
detected = bool(s.verify())
print("[hardware original] verificación detecta el error de 03_saltos:", "OK" if detected else "FALLA")
ok &= detected

# Consola: secuencia de comandos sin errores inesperados
out = io.StringIO()
with contextlib.redirect_stdout(out):
    consola.repl(Session(Board(SimPort())), ["cargar " + os.path.join(EJ, "02_memoria.asm"), "s 5", "pipe",
                                             "regs", "mem 0x0", "prog", "run", "verificar", "reset", "salir"])
text = out.getvalue()
good = "verificado" in text and "Traceback" not in text and "error:" not in text
print("[consola] OK" if good else "[consola] FALLA"); ok &= good
sys.exit(0 if ok else 1)
