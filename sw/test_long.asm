# Chuong trinh kiem thu MIPS Pipeline + Gshare Branch Predictor
# Mo ta: 2 vong lap long nhau (10 x 8 = 80 luot) de bo du doan kip hoc
# Ket qua ky vong: $s0 = (1 + 3 + 5 + 7) * 10 = 160

.text
.globl main

main:
    # --- Khoi tao bien (4 lenh, chay 1 lan) ---
    addi $t0, $zero, 0          # 0x00: 20080000 | i = 0 (bien dem vong lap ngoai)
    addi $t1, $zero, 10         # 0x04: 2009000A | Gioi han vong lap ngoai = 10
    addi $t3, $zero, 8          # 0x08: 200B0008 | Gioi han vong lap trong = 8
    addi $s0, $zero, 0          # 0x0C: 20100000 | sum = 0 (thanh ghi ket qua $s0)

OUTER_LOOP:
    addi $t2, $zero, 0          # 0x10: 200A0000 | j = 0 (bien dem vong lap trong)

INNER_LOOP:
    andi $t4, $t2, 1            # 0x14: 314C0001 | Kiem tra bit cuoi cua j ($t4 = j & 1)
    beq  $t4, $zero, SKIP_ADD   # 0x18: 11800001 | Neu j chan ($t4 == 0) thi nhay qua lenh cong
    add  $s0, $s0, $t2          # 0x1C: 020A8020 | Neu j le: $s0 = $s0 + j

SKIP_ADD:
    addi $t2, $t2, 1            # 0x20: 214A0001 | j = j + 1
    bne  $t2, $t3, INNER_LOOP   # 0x24: 154BFFFB | Neu j != 8 thi quay lai INNER_LOOP

    addi $t0, $t0, 1            # 0x28: 21080001 | i = i + 1
    bne  $t0, $t1, OUTER_LOOP   # 0x2C: 1509FFF8 | Neu i != 10 thi quay lai OUTER_LOOP

END:
    addi $v0, $zero, 10         # 0x30: 2002000A | $v0 = 10: giu cho tuong thich MARS; CPU nay dung o moi syscall, khong xet $v0
    syscall                     # 0x34: 0000000C | Ket thuc chuong trinh: CPU dung khi lenh nay toi WB