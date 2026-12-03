# Programa SIN instrucción de parada.
# Sirve para responder la pregunta de la consigna: el procesador termina
# cuando el PC alcanza la longitud configurada (D-83). El ensamblador avisa.
# Esperado: x1=1  x2=2  x3=3

        addi x1, x0, 1
        addi x2, x0, 2
        add  x3, x1, x2
