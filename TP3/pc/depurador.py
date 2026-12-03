"""
TP final - Depurador RISC-V (TUI con Textual).

    pip install textual pyserial
    python depurador.py --sim                          # placa simulada
    python depurador.py --sim ejemplos/03_saltos.asm   # y carga un programa
    python depurador.py COM5 ejemplos/03_saltos.asm    # placa real

Teclas: L cargar · S paso · N 10 pasos · R ejecución continua · X reset ·
        M memoria · V verificar · Q salir   (también hay botones)
"""

from __future__ import annotations

import sys

try:
    from rich.text import Text
    from textual import on
    from textual.app import App, ComposeResult
    from textual.binding import Binding
    from textual.containers import Horizontal, Vertical
    from textual.widgets import Button, DataTable, Footer, Header, Input, RichLog, Static
except ImportError:
    print("Falta la librería Textual. Instalala con:  pip install textual\n"
          "Mientras tanto podés usar la consola:   python consola.py --sim", file=sys.stderr)
    sys.exit(1)

import assembler as A
from consola import build_parser, open_board, parse_args
from pipeline_model import s32
from protocol import ProtocolError
from session import Session, SessionError, hex32

STAGE_STYLE = {"ID": "cyan", "EX": "yellow", "MEM": "magenta", "WB": "green"}
CHANGED = "bold black on yellow"


class Depurador(App):
    TITLE = "Depurador RISC-V"

    CSS = """
    Screen { layout: vertical; }
    #main { height: 1fr; }
    #col-regs { width: 42; }
    #col-mem { width: 36; }
    #col-centro { width: 1fr; }
    .panel { border: round $primary; padding: 0 1; }
    .titulo { text-style: bold; color: $accent; }
    #regs, #mem { height: 1fr; }
    #etapas { height: 10; }
    .etapa { width: 1fr; height: 100%; border: round $panel-lighten-2; padding: 0 1; }
    .etapa.valida { border: round $success; }
    #eventos { height: auto; min-height: 1; padding: 0 1; text-style: italic; }
    #prog { height: 1fr; }
    #barra { height: 3; }
    #barra Button { min-width: 10; margin: 0 1 0 0; }
    #estado { height: 1; padding: 0 1; background: $boost; }
    #log { height: 6; border: round $panel-lighten-1; }
    #entrada { display: none; }
    #entrada.visible { display: block; }
    """

    BINDINGS = [
        Binding("l", "cargar", "Cargar"),
        Binding("s", "paso", "Paso"),
        Binding("n", "paso10", "10 pasos"),
        Binding("r", "continuo", "Continuo"),
        Binding("x", "reset", "Reset"),
        Binding("m", "memoria", "Memoria"),
        Binding("v", "verificar", "Verificar"),
        Binding("escape", "cancelar", "Cancelar", show=False),
        Binding("q", "quit", "Salir"),
    ]

    def __init__(self, session: Session, origen: str, programa: str | None = None):
        super().__init__()
        self.session = session
        self.origen = origen
        self.programa_inicial = programa
        self.ocupado = False
        self.modo_entrada: str | None = None
        self._log_visto = 0

    # ---- construcción de la pantalla --------------------------------------
    def compose(self) -> ComposeResult:
        yield Header(show_clock=False)
        with Horizontal(id="main"):
            with Vertical(id="col-regs", classes="panel"):
                yield Static("Registros", classes="titulo")
                yield DataTable(id="regs", zebra_stripes=True, cursor_type="none")
            with Vertical(id="col-centro"):
                with Horizontal(id="etapas"):
                    for etapa in ("ID", "EX", "MEM", "WB"):
                        yield Static(id=f"etapa-{etapa}", classes="etapa")
                yield Static(id="eventos")
                with Vertical(classes="panel", id="col-prog"):
                    yield Static("Programa", classes="titulo")
                    yield DataTable(id="prog", zebra_stripes=True, cursor_type="none")
            with Vertical(id="col-mem", classes="panel"):
                yield Static("Memoria de datos", classes="titulo")
                yield DataTable(id="mem", zebra_stripes=True, cursor_type="none")
        with Horizontal(id="barra"):
            yield Button("Cargar", id="b-cargar")
            yield Button("Paso", id="b-paso", variant="primary")
            yield Button("×10", id="b-paso10")
            yield Button("Continuo", id="b-continuo", variant="success")
            yield Button("Reset", id="b-reset", variant="warning")
            yield Button("Verificar", id="b-verificar")
        yield Static(id="estado")
        yield Input(id="entrada")
        yield RichLog(id="log", markup=False, wrap=True)
        yield Footer()

    def on_mount(self):
        self.sub_title = self.origen
        self.query_one("#regs", DataTable).add_columns("reg", "abi", "hex", "decimal")
        self.query_one("#mem", DataTable).add_columns("dir", "hex", "decimal")
        self.query_one("#prog", DataTable).add_columns("etapa", "dir", "código", "instrucción")
        for etapa in ("ID", "EX", "MEM", "WB"):
            w = self.query_one(f"#etapa-{etapa}", Static)
            w.border_title = etapa
        self.escribir_log("Bienvenido. Cargá un programa con L (por ejemplo ejemplos/03_saltos.asm).")
        if self.programa_inicial:
            self.ejecutar(lambda: self.session.load_file(self.programa_inicial), "cargando programa…")
        else:
            self.actualizar_vista()

    # ---- ejecución de comandos en segundo plano ---------------------------
    def ejecutar(self, accion, mensaje: str = ""):
        """Corre la acción en un hilo (la UART real es lenta) y después refresca."""
        if self.ocupado:
            return
        self.ocupado = True
        self.query_one("#estado", Static).update(Text(f" ⏳ {mensaje}", style="bold"))

        def trabajo():
            error = None
            try:
                accion()
            except (SessionError, ProtocolError, ValueError, OSError) as exc:
                error = str(exc)
            self.call_from_thread(self._fin_trabajo, error)

        self.run_worker(trabajo, thread=True, exclusive=True, group="placa")

    def _fin_trabajo(self, error: str | None):
        self.ocupado = False
        if error:
            self.notify(error, severity="error", timeout=6)
        self.actualizar_vista()

    # ---- acciones -----------------------------------------------------------
    def action_cargar(self):
        self.pedir("cargar", "ruta del programa .asm y Enter (Esc cancela)",
                   self.session.source_path or "ejemplos/")

    def action_memoria(self):
        self.pedir("memoria", "dirección inicial de la memoria a mostrar (ej. 0x40)",
                   hex(4 * self.session.mem_base))

    def action_paso(self):
        self.ejecutar(lambda: self.session.step(1), "paso…")

    def action_paso10(self):
        self.ejecutar(lambda: self.session.step(10), "10 pasos…")

    def action_continuo(self):
        self.ejecutar(self.session.run, "ejecución continua…")

    def action_reset(self):
        self.ejecutar(self.session.reset, "reset…")

    def action_verificar(self):
        def verificar():
            d = self.session.verify()
            if d is None:
                self.session.log.append("el programa todavía no terminó: no hay nada que verificar")
            elif not d:
                self.session.log.append("✓ registros y memoria coinciden con el simulador de referencia")
            else:
                self.session.log.extend("✗ " + x for x in d)
        self.ejecutar(verificar, "verificando…")

    def action_cancelar(self):
        self.ocultar_entrada()

    @on(Button.Pressed)
    def boton(self, event: Button.Pressed):
        {"b-cargar": self.action_cargar, "b-paso": self.action_paso, "b-paso10": self.action_paso10,
         "b-continuo": self.action_continuo, "b-reset": self.action_reset,
         "b-verificar": self.action_verificar}[event.button.id]()

    # ---- entrada de texto (ruta del programa / dirección de memoria) ------
    def pedir(self, modo: str, ayuda: str, valor: str):
        entrada = self.query_one("#entrada", Input)
        self.modo_entrada = modo
        entrada.placeholder = ayuda
        entrada.value = valor
        entrada.add_class("visible")
        entrada.focus()

    def ocultar_entrada(self):
        entrada = self.query_one("#entrada", Input)
        entrada.remove_class("visible")
        self.modo_entrada = None
        self.set_focus(None)

    @on(Input.Submitted)
    def entrada_lista(self, event: Input.Submitted):
        valor, modo = event.value.strip(), self.modo_entrada
        self.ocultar_entrada()
        if not valor:
            return
        if modo == "cargar":
            self.ejecutar(lambda: self.session.load_file(valor), f"cargando {valor}…")
        elif modo == "memoria":
            self.ejecutar(lambda: self.session.set_memory_base(int(valor, 0)), "leyendo memoria…")

    # ---- dibujo -------------------------------------------------------------
    def escribir_log(self, msg: str):
        style = "red" if msg.startswith("✗") or "error" in msg else ("green" if "✓" in msg else "")
        self.query_one("#log", RichLog).write(Text(msg, style=style))

    def actualizar_vista(self):
        s = self.session
        for msg in s.log[self._log_visto:]:
            self.escribir_log(msg)
        self._log_visto = len(s.log)
        if s.source_path:
            self.sub_title = f"{s.source_path} · {self.origen}"
        if not s.cur:
            self.query_one("#estado", Static).update(Text(" sin programa cargado", style="dim"))
            return
        self.dibujar_registros()
        self.dibujar_etapas()
        self.dibujar_programa()
        self.dibujar_memoria()
        self.dibujar_estado()

    def dibujar_registros(self):
        s, tabla = self.session, self.query_one("#regs", DataTable)
        cambiados = s.changed_regs()
        tabla.clear()
        for i, v in enumerate(s.cur.regs):
            style = CHANGED if i in cambiados else ("" if v else "dim")
            tabla.add_row(Text(f"x{i}", style=style), Text(A.REG_ABI[i], style=style),
                          Text(hex32(v), style=style), Text(str(s32(v)), style=style, justify="right"))

    def dibujar_memoria(self):
        s, tabla = self.session, self.query_one("#mem", DataTable)
        cambiados = s.changed_mem()
        tabla.clear()
        for i, v in enumerate(s.cur.memory):
            style = CHANGED if i in cambiados else ("" if v else "dim")
            addr = 4 * (s.cur.mem_base + i)
            tabla.add_row(Text(f"0x{addr:03x}", style=style), Text(hex32(v), style=style),
                          Text(str(s32(v)), style=style, justify="right"))

    def dibujar_etapas(self):
        cambiados = self.session.changed_latch_fields()
        for info in self.session.stage_view():
            w = self.query_one(f"#etapa-{info.stage}", Static)
            w.border_title = f"{info.stage} · {info.latch}"
            color = STAGE_STYLE[info.stage]
            if not info.valid:
                w.remove_class("valida")
                w.update(Text("burbuja", style="dim italic"))
                continue
            w.add_class("valida")
            t = Text()
            t.append(f"0x{info.pc:04x}  ", style="dim")
            t.append(info.text + "\n", style=f"bold {color}")
            for clave, valor in info.details:
                t.append(f"{clave}: ", style="dim")
                t.append(valor + "\n")
            if any(bank == info.latch for bank, _ in cambiados):
                w.border_subtitle = "actualizado"
            else:
                w.border_subtitle = ""
            w.update(t)
        eventos = self.session.events()
        texto = Text()
        for e in eventos:
            texto.append("» " + e + "\n", style="italic")
        self.query_one("#eventos", Static).update(texto if eventos else Text(" ", style="dim"))

    def dibujar_programa(self):
        tabla = self.query_one("#prog", DataTable)
        tabla.clear()
        for fila in self.session.program_rows():
            marca = Text()
            for etapa in fila.stages:
                marca.append(f"{etapa} ", style=f"bold {STAGE_STYLE[etapa]}")
            style = f"bold {STAGE_STYLE[fila.stages[-1]]}" if fila.stages else ""
            tabla.add_row(marca, Text(f"0x{fila.address:04x}", style="dim"),
                          Text(f"{fila.word:08x}", style="dim"), Text(fila.text, style=style))

    def dibujar_estado(self):
        s = self.session
        st = s.cur.status
        if st.halted:
            estado, style = "TERMINADO (HALT)", "bold green"
        elif st.program_done:
            estado, style = "TERMINADO (longitud de programa)", "bold green"
        else:
            estado, style = "pausado", "bold"
        t = Text(" ")
        t.append(estado, style=style)
        t.append(f"   pasos: {s.steps}" + ("  (+ ejecución continua)" if s.ran_continuous else ""), style="dim")
        t.append(f"   flags: {', '.join(st.flags()) or '-'}", style="dim")
        self.query_one("#estado", Static).update(t)


def main(argv=None) -> int:
    args = parse_args(build_parser("Depurador RISC-V (TUI)"), argv)
    try:
        board = open_board(args)
    except Exception as exc:  # noqa: BLE001
        print(f"No se pudo abrir {args.puerto}: {exc}", file=sys.stderr)
        return 1
    if args.sim:
        origen = "placa simulada" + (" (hardware original)" if args.original else "")
    else:
        origen = f"placa en {args.puerto}"
    Depurador(Session(board), origen, args.programa).run()
    board.close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
