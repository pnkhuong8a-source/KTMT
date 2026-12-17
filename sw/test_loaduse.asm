# Chuong trinh kiem thu hoi quy: Load-Use Hazard ngay truoc lenh re nhanh
# Muc dich: lw $t2 dung ngay truoc beq $t2 -> CPU phai stall 1 nhip.
#           bp_top phai giu id_index/ex_index dong bo voi stall (stall_if).
# Ket qua ky vong: $s0 = 0 + 1 + 2 + 3 + 4 = 10

.text
.globl main

main:
    addi $t0, $zero, 0          # 0x00: 20080000 | i = 0
    addi $t1, $zero, 5          # 0x04: 20090005 | gioi han = 5
    addi $s0, $zero, 0          # 0x08: 20100000 | sum = 0

LOOP:
    sw   $t0, 0($zero)          # 0x0C: AC080000 | mem[0] = i
    lw   $t2, 0($zero)          # 0x10: 8C0A0000 | $t2 = mem[0]
    beq  $t2, $t1, DONE         # 0x14: 11490003 | Load-use: beq doc $t2 ngay sau lw -> stall
    add  $s0, $s0, $t2          # 0x18: 020A8020 | sum = sum + i
    addi $t0, $t0, 1            # 0x1C: 21080001 | i = i + 1
    beq  $zero, $zero, LOOP     # 0x20: 1000FFFA | Nhay vo dieu kien ve LOOP

DONE:
    addi $v0, $zero, 10         # 0x24: 2002000A | $v0 = 10: giu cho tuong thich MARS; CPU nay dung o moi syscall, khong xet $v0
    syscall                     # 0x28: 0000000C | Ket thuc chuong trinh
