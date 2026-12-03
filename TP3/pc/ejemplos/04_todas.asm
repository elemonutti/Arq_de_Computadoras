# Usa al menos una vez cada instrucción pedida por la consigna.
# Sirve como prueba integral en la placa: correr y comparar con 'python iss.py'.

        lui   x1, 0xABCDE       # x1 = 0xABCDE000
        addi  x2, x0, 100
        andi  x3, x2, 0x0F      # 4
        ori   x4, x2, 0x0F      # 111
        xori  x5, x2, -1        # ~100 = -101
        slti  x6, x5, 0         # 1
        sltiu x7, x2, 50        # 0
        slli  x8, x2, 4         # 1600
        srli  x9, x1, 28        # 0xA
        srai  x10, x1, 28       # 0xFFFFFFFA
        add   x11, x2, x3       # 104
        sub   x12, x3, x2       # -96
        sll   x13, x3, x3       # 4 << 4 = 64
        srl   x14, x1, x3       # 0x0ABCDE00
        sra   x15, x1, x3       # 0xFABCDE00
        and   x16, x2, x4       # 100 & 111 = 100
        or    x17, x3, x9       # 4 | 10 = 14
        xor   x18, x2, x4       # 100 ^ 111 = 11
        slt   x19, x12, x3      # 1
        sltu  x20, x12, x3      # 0
        sw    x1, 0(x0)
        sh    x2, 4(x0)
        sb    x3, 6(x0)
        lw    x21, 0(x0)        # 0xABCDE000
        lh    x22, 2(x0)        # 0xFFFFABCD
        lhu   x23, 2(x0)        # 0x0000ABCD
        lb    x24, 3(x0)        # 0xFFFFFFAB
        lbu   x25, 3(x0)        # 0x000000AB
        beq   x3, x3, ok1
        addi  x26, x0, -1       # no se ejecuta
ok1:    bne   x3, x2, ok2
        addi  x26, x0, -1       # no se ejecuta
ok2:    jal   x27, fin          # x27 = dirección de retorno
        addi  x26, x0, -1       # no se ejecuta
fin:    jalr  x28, 12(x27)      # x27 + 12 = 'listo'; x28 = fin + 4
        addi  x26, x0, -1       # no se ejecuta
listo:  halt
