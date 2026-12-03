"""Genera tb_riscv_pipeline_regresion.v con encodings del ensamblador y valores del ISS."""
import os, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, ".."))
import assembler as A, iss
from pipeline_model import Pipeline

TESTS = [
 ("T1 ultima instruccion acumulativa, fin por longitud (P1)",
  "addi x1, x0, 10\naddi x2, x0, 20\nadd x3, x1, x2\naddi x1, x1, 1\n", [1, 2, 3, 6], []),
 ("T2 bucle al final del programa, fin por longitud (P2)",
  "addi x1, x0, 3\nloop: addi x2, x2, 10\naddi x1, x1, -1\nbne x1, x0, loop\n", [1, 2, 6], []),
 ("T3 funcion ubicada despues de HALT, con longitud configurada (P2)",
  open(os.path.join(HERE, "..", "ejemplos", "03_saltos.asm")).read(), [2, 3, 4, 10], [16]),
 ("T4 productor -> load -> consumidor (P4)",
  "addi x9, x0, 3\nlw x5, 12(x0)\naddi x9, x9, -1\nhalt\n", [5, 9], []),
 ("T5 salto al final del programa como ultima instruccion (control de P2+P3)",
  "addi x5, x0, 1\nbeq x5, x5, fin\nfin:\n", [5, 6], []),
]
STALE = 0x06300313   # addi x6, x0, 99: instrucción vieja después del programa


def model_result(words, regs, mems, sim, **kw):
    p = Pipeline(**kw)
    for i, w in enumerate(words):
        p.write_instruction(4 * i, w)
    p.write_instruction(4 * len(words), STALE)
    p.set_program_length(4 * len(words))
    p.run(500)
    return p.finished and all(p.regs[r] == sim.regs[r] for r in regs) \
        and all(p.dmem[m // 4] == sim.mem_word(m // 4) for m in mems)


def main(out):
    blocks = []
    for name, src, regs, mems in TESTS:
        prog = A.assemble(src)
        sim = iss.run_program(prog.words)
        orig = model_result(prog.words, regs, mems, sim, fix_fetch_consume=False, fix_end_redirect=False,
                            fix_end_flush=False, fix_mem_wait_hold=False)
        fixed = model_result(prog.words, regs, mems, sim)
        print(f"{name}: original {'pasa' if orig else 'FALLA'} | corregido {'pasa' if fixed else 'FALLA'}")
        L = [f'        // {name}', f'        $display("\\n{name}");', '        clear_program();']
        for i, w in enumerate(prog.words):
            L.append(f"        dut.if_inst.imem_inst.mem[{i}] = 32'h{w:08X};  // {A.disassemble(w)}")
        L.append(f"        dut.if_inst.imem_inst.mem[{len(prog.words)}] = 32'h{STALE:08X};  "
                 "// instruccion vieja: NO debe ejecutarse")
        L.append(f"        run_program(32'd{4 * len(prog.words)});")
        for r in regs:
            L.append(f"        check(dut.id_inst.register_file_inst.regs[{r}] === 32'h{sim.regs[r]:08X}, "
                     f"\"x{r} = 0x{sim.regs[r]:08X}\");")
        for m in mems:
            v = sim.mem_word(m // 4)
            L.append(f"        check(dut.mem_inst.data_mem_inst.mem[{m // 4}] === 32'h{v:08X}, "
                     f"\"MEM[0x{m:03X}] = 0x{v:08X}\");")
        blocks.append("\n".join(L))
    template = open(os.path.join(HERE, "tb_regresion_template.v")).read()
    open(out, "w").write(template.replace("__TESTS__", "\n\n".join(blocks)))
    print("escrito", out)


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "tb_riscv_pipeline_regresion.v")
