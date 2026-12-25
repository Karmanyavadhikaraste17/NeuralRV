/* mcause and mepc of ECALL (11), EBREAK (3) and an illegal instruction (2). */
#include "common.inc"
  la t0, trap
  csrw mtvec, t0
  mv s2, s0
a: ecall
b: ebreak
c: .word 0xFFFFFFFF
  la t0, a
  sw t0, 24(s0)
  FIN
  .balign 4
trap:
  csrr t0, mcause
  sw t0, 0(s2)
  csrr t0, mepc
  sw t0, 4(s2)
  addi s2, s2, 8
  addi t0, t0, 4
  csrw mepc, t0
  mret
