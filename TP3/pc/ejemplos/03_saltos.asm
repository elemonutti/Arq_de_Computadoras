# Branches (tomados y no tomados), bucle, llamada a función con jal/jalr.
# Suma 1+2+...+10 en un bucle y la duplica en una función.
# Esperado: t0=0 (contador)  x2=55 (suma)  x3=110 (resultado de la función)
#           a0=110  ra=0x24 (retorno de jal)
#           x4=0 (nunca se escribe: camino descartado)  [0x010]=110

        addi t0, x0, 10         # contador (no usar x1: es ra)
        addi x2, x0, 0          # acumulador
loop:   add  x2, x2, t0
        addi t0, t0, -1
        bne  t0, x0, loop       # tomado 9 veces, no tomado 1
        beq  x0, x0, saltar     # siempre tomado
        addi x4, x0, 99         # NO se ejecuta (flush)
saltar: mv   a0, x2
        jal  ra, duplicar       # llamada: ra = dirección de retorno
        mv   x3, a0
        sw   x3, 16(x0)
        halt

duplicar:
        add  a0, a0, a0
        ret                     # jalr x0, 0(ra)
