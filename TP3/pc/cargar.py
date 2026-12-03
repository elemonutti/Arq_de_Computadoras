"""
TP final - Carga un programa .asm en la placa, lo ejecuta y compara el
resultado con el simulador de referencia (iss.py).

Uso:
    python cargar.py ejemplos/04_todas.asm COM5
    python cargar.py programa.asm COM5 --no-run     # solo cargar

Imprime una tabla con los registros y la memoria que difieren del valor
esperado. Si todo coincide, el procesador ejecutó el programa correctamente.
"""

from __future__ import annotations

import argparse
import sys

import assembler as A
import iss
from protocol import Board, ProtocolError


def compare(board: Board, sim: iss.ISS) -> int:
    regs = board.read_registers()
    errors = 0
    print("\nRegistros:")
    for i in range(32):
        mark = "  " if regs[i] == sim.regs[i] else "❌"
        if regs[i] or sim.regs[i]:
            print(f"  {mark} x{i:<2} ({A.REG_ABI[i]:>4}) placa=0x{regs[i]:08x}  esperado=0x{sim.regs[i]:08x}")
        errors += regs[i] != sim.regs[i]

    used = [i for i in range(iss.DMEM_BYTES // 4) if sim.mem_word(i)]
    if used:
        print("\nMemoria de datos:")
        for i in used:
            value = board.read_memory(4 * i)
            mark = "  " if value == sim.mem_word(i) else "❌"
            print(f"  {mark} [0x{4 * i:03x}] placa=0x{value:08x}  esperado=0x{sim.mem_word(i):08x}")
            errors += value != sim.mem_word(i)
    return errors


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description="Cargar y verificar un programa en la Basys 3")
    parser.add_argument("source", help="programa .asm")
    parser.add_argument("port", help="puerto serie (COM5, /dev/ttyUSB1, ...)")
    parser.add_argument("--no-run", action="store_true", help="cargar sin ejecutar")
    args = parser.parse_args(argv)

    try:
        program = A.assemble_file(args.source)
        sim = iss.run_program(program.words)
    except (A.AsmError, iss.ExecError) as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 1
    for w in program.warnings:
        print(f"aviso: {w}")

    try:
        board = Board.open_serial(args.port)
    except Exception as exc:  # noqa: BLE001 - error de pyserial o puerto inexistente
        print(f"No se pudo abrir {args.port}: {exc}", file=sys.stderr)
        return 1

    try:
        print(f"Cargando {len(program.words)} instrucciones...")
        board.load_program(program.words,
                           progress=lambda i, n: print(f"\r  {i}/{n}", end="", flush=True))
        print()
        if args.no_run:
            print("Programa cargado (sin ejecutar).")
            return 0
        st = board.run_until_done()
        print(f"Terminó: {', '.join(st.flags())}")
        errors = compare(board, sim)
    except ProtocolError as exc:
        print(f"\nError de comunicación: {exc}", file=sys.stderr)
        return 1
    finally:
        board.close()

    print("\nRESULTADO:", "PASÓ ✔" if errors == 0 else f"FALLÓ ({errors} diferencias)")
    return 0 if errors == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
