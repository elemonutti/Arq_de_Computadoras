"""
TP final - Consola de depuración (CLI).

Interfaz de texto simple, sin dependencias. Útil como respaldo de la TUI y
para scripts.

    python consola.py --sim                       # placa simulada
    python consola.py COM5                        # placa real
    python consola.py --sim ejemplos/02_memoria.asm

Comandos: cargar <archivo>, s [n], run, reset, regs, pipe, mem [dirección],
prog, verificar, ayuda, salir.
"""

from __future__ import annotations

import argparse
import os
import shlex
import sys

import assembler as A
from protocol import Board, ProtocolError
from session import Session, SessionError, hex32
from pipeline_model import s32

if os.name == "nt":
    os.system("")  # habilita colores ANSI en la consola de Windows

USE_COLOR = sys.stdout.isatty()


def c(text: str, code: str) -> str:
    return f"\033[{code}m{text}\033[0m" if USE_COLOR else text


STAGE_COLOR = {"ID": "36", "EX": "33", "MEM": "35", "WB": "32"}

HELP = """\
  cargar <archivo>   ensambla y carga un programa (.asm)
  s [n]              avanza n ciclos de clock (paso a paso, por defecto 1)
  run                ejecución continua hasta HALT o fin de programa
  reset              RESET_CPU (conserva las memorias) y vuelve a fijar la longitud
  regs               muestra los 32 registros (en amarillo los que cambiaron)
  pipe               muestra las etapas del pipeline y sus latches
  mem [dirección]    muestra la memoria de datos desde esa dirección (ej. mem 0x40)
  prog               muestra el programa con la etapa de cada instrucción
  verificar          compara el resultado con el simulador de referencia
  ayuda              esta ayuda
  salir              termina"""


def show_regs(s: Session):
    ch = s.changed_regs()
    rows = []
    for i in range(32):
        v = s.cur.regs[i]
        txt = f"x{i:<2} {A.REG_ABI[i]:>4} {hex32(v)} {s32(v):>11}"
        rows.append(c(txt, "1;33") if i in ch else (txt if v else c(txt, "2")))
    for i in range(16):
        print(f"  {rows[i]}    {rows[i + 16]}")


def show_pipe(s: Session):
    for st in s.stage_view():
        head = c(f"{st.stage:>3}", STAGE_COLOR[st.stage] + ";1")
        if not st.valid:
            print(f"  {head} │ {c('burbuja', '2')}")
            continue
        print(f"  {head} │ 0x{st.pc:04x}  {c(st.text, '1')}")
        if st.details:
            print("      │   " + c("  ·  ".join(f"{k}: {v}" for k, v in st.details), "2"))
    for e in s.events():
        print("  " + c("» " + e, "36"))


def show_mem(s: Session):
    ch = s.changed_mem()
    for i, v in enumerate(s.cur.memory):
        addr = 4 * (s.cur.mem_base + i)
        txt = f"[0x{addr:03x}] {hex32(v)} {s32(v):>11}"
        print("  " + (c(txt, "1;33") if i in ch else (txt if v else c(txt, "2"))))


def show_prog(s: Session):
    for r in s.program_rows():
        plain = " ".join(r.stages)
        mark = " ".join(c(st, STAGE_COLOR[st] + ";1") for st in r.stages)
        pad = " " * max(0, 7 - len(plain))
        print(f"  {pad}{mark} 0x{r.address:04x}  {r.word:08x}  {r.text}")


def show_status(s: Session):
    st = s.cur.status
    state = "terminado (HALT)" if st.halted else "terminado (longitud)" if st.program_done else "pausado"
    print(c(f"  pasos: {s.steps}   estado: {state}   flags: {', '.join(st.flags()) or '-'}", "2"))


def flush_log(s: Session, start: int) -> int:
    for msg in s.log[start:]:
        print(c("  " + msg, "36"))
    return len(s.log)


def repl(session: Session, script=None):
    seen = flush_log(session, 0)
    lines = iter(script) if script is not None else None
    while True:
        try:
            line = next(lines) if lines else input(c("riscv> ", "1;34"))
        except (EOFError, StopIteration):
            break
        if lines:
            print(c("riscv> ", "1;34") + line)
        try:
            args = shlex.split(line)
        except ValueError as exc:
            print(f"  {exc}")
            continue
        if not args:
            continue
        cmd, rest = args[0].lower(), args[1:]
        try:
            if cmd in ("salir", "exit", "quit", "q"):
                break
            elif cmd in ("ayuda", "help", "?"):
                print(HELP)
            elif cmd in ("cargar", "load", "l"):
                if not rest:
                    print("  uso: cargar <archivo.asm>")
                    continue
                session.load_file(rest[0], progress=lambda i, n: print(f"\r  cargando {i}/{n}", end=""))
                print()
                seen = flush_log(session, seen)
                show_pipe(session)
            elif cmd in ("s", "step", "paso"):
                session.step(int(rest[0], 0) if rest else 1)
                seen = flush_log(session, seen)
                show_pipe(session)
                if session.changed_regs():
                    print("  " + c("registros: " + ", ".join(
                        f"x{i}={s32(session.cur.regs[i])}" for i in sorted(session.changed_regs())), "33"))
                show_status(session)
            elif cmd in ("run", "r", "continuo"):
                session.run()
                seen = flush_log(session, seen)
                show_regs(session)
                show_status(session)
            elif cmd == "reset":
                session.reset()
                seen = flush_log(session, seen)
                show_status(session)
            elif cmd == "regs":
                show_regs(session)
            elif cmd == "pipe":
                show_pipe(session)
            elif cmd == "mem":
                if rest:
                    session.set_memory_base(int(rest[0], 0))
                show_mem(session)
            elif cmd == "prog":
                show_prog(session)
            elif cmd == "verificar":
                d = session.verify()
                if d is None:
                    print("  el programa todavía no terminó")
                elif not d:
                    print(c("  ✓ registros y memoria coinciden con el simulador de referencia", "32"))
                else:
                    for line_ in d:
                        print(c("  ✗ " + line_, "31"))
            else:
                print(f"  comando desconocido '{cmd}' (escribí 'ayuda')")
        except (SessionError, ProtocolError, ValueError) as exc:
            seen = flush_log(session, seen)
            print(c(f"  error: {exc}", "31"))


def open_board(args) -> Board:
    if args.sim or not args.puerto:
        from sim_board import SimPort
        return Board(SimPort(original=args.original, realtime=args.lento))
    return Board.open_serial(args.puerto)


def build_parser(desc: str) -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(description=desc)
    p.add_argument("puerto", nargs="?", help="puerto serie de la placa (COM5, /dev/ttyUSB1). Sin puerto: --sim")
    p.add_argument("programa", nargs="?", help="programa .asm para cargar al iniciar")
    p.add_argument("--sim", action="store_true", help="usar la placa simulada")
    p.add_argument("--original", action="store_true", help="simular el hardware sin los parches P1..P4")
    p.add_argument("--lento", action="store_true", help="simular la demora real de la UART a 19200 baudios")
    return p


def parse_args(parser: argparse.ArgumentParser, argv=None):
    args = parser.parse_args(argv)
    # "--sim archivo.asm": el primer posicional es el programa, no el puerto
    if args.puerto and args.puerto.lower().endswith(".asm") and not args.programa:
        args.programa, args.puerto = args.puerto, None
    if not args.puerto:
        args.sim = True
    return args


def main(argv=None) -> int:
    args = parse_args(build_parser("Consola de depuración del procesador RISC-V"), argv)
    try:
        board = open_board(args)
    except Exception as exc:  # noqa: BLE001
        print(f"No se pudo abrir {args.puerto}: {exc}", file=sys.stderr)
        return 1
    session = Session(board)
    print(c(f"Depurador RISC-V · {'placa simulada' + (' (hardware original)' if args.original else '') if args.sim else args.puerto}", "1"))
    print("Escribí 'ayuda' para ver los comandos.")
    if args.programa:
        try:
            session.load_file(args.programa)
        except SessionError as exc:
            print(c(f"  error: {exc}", "31"))
    repl(session)
    board.close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
