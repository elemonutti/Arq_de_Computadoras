# Fin por longitud con una última instrucción acumulativa (D-95).
# Sin 'halt': termina cuando el PC alcanza la longitud del programa (D-83).
# Si la última instrucción se ejecutara dos veces, x1 terminaría en 12.
# Esperado: x1=11

        addi x1, x0, 10
        addi x1, x1, 1