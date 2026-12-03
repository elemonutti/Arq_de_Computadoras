# Loads y stores de byte, halfword y word; dependencia load-use.
# Esperado en memoria: [0x000]=0x80FF1234  [0x004]=0x80FF1234
# Esperado en registros:
#   x1=0x80FF1234  x2=0x80FF1234  x3=0x34 (lbu)  x4=0xFFFFFF80 (lb, signo)
#   x5=0x1234 (lhu)  x6=0xFFFF80FF (lh)  x7=0x80FF1235 (load-use: lw + addi)

        li   x1, 0x80FF1234
        sw   x1, 0(x0)          # [0] = 0x80FF1234
        lw   x2, 0(x0)
        lbu  x3, 0(x0)          # byte 0 = 0x34
        lb   x4, 3(x0)          # byte 3 = 0x80 -> negativo
        lhu  x5, 0(x0)          # half 0 = 0x1234
        lh   x6, 2(x0)          # half 1 = 0x80FF -> negativo
        sb   x3, 4(x0)          # arma la palabra en [4] byte por byte
        sb   x1, 4(x0)
        srli x8, x1, 8
        sb   x8, 5(x0)
        srli x8, x1, 16
        sh   x8, 6(x0)          # [4] = 0x80FF1234
        lw   x7, 4(x0)
        addi x7, x7, 1          # usa x7 justo después del load: stall load-use
        li   x8, 0              # limpia el temporal
        halt
