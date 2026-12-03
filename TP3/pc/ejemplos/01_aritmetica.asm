# Aritmética, lógica y forwarding.
# Cada instrucción depende de la anterior: prueba forwarding EX/MEM y MEM/WB.
# Esperado: x1=5  x2=8  x3=13  x4=-3  x5=40  x6=5  x7=0xFFFFFFF0  x8=1  x9=0  x10=0x12345678

        addi x1, x0, 5          # x1 = 5
        addi x2, x1, 3          # x2 = 8      (forwarding desde EX/MEM)
        add  x3, x1, x2         # x3 = 13     (forwarding desde EX/MEM y MEM/WB)
        sub  x4, x1, x2         # x4 = -3
        slli x5, x1, 3          # x5 = 40
        srai x6, x5, 3          # x6 = 5
        li   x7, -16            # x7 = 0xFFFFFFF0
        slt  x8, x4, x1         # x8 = 1      (-3 < 5 con signo)
        sltu x9, x4, x1         # x9 = 0      (0xFFFFFFFD < 5 sin signo: falso)
        li   x10, 0x12345678    # lui + addi
        halt
