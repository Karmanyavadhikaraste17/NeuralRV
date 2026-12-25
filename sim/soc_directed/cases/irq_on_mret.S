/* A timer interrupt aimed at every cycle around an MRET that runs with MIE = 1.
 * [0] = handler entries (must be N), [1] = rounds in which the interrupt was lost, [2] = 0xbad if the word behind MRET ran. */
#include "common.inc"
  la t0, trap
  csrw mtvec, t0
  li t0, 0x80
  csrw mie, t0
  li s2, TIMER
  li s4, 0
  li s5, N
  la s6, back
round:
  csrw mstatus, zero
  csrw mepc, s6
  li s9, 0
  lw t1, 0(s2)
  sw zero, 12(s2)
  add t1, t1, s5
  sw t1, 8(s2)
  li t2, 0x88
  csrw mstatus, t2
  nop
  nop
  nop
  nop
  mret
  li s7, 0xbad
back:
  li t3, 60
1: addi t3, t3, -1
  bnez t3, 1b
  bnez s9, 2f
  addi s8, s8, 1
2: addi s5, s5, -1
  bnez s5, round
  sw s4, 0(s0)
  sw s8, 4(s0)
  sw s7, 8(s0)
  FIN
  .balign 4
trap:
  addi s4, s4, 1
  li s9, 1
  li t5, -1
  sw t5, 12(s2)
  csrw mepc, s6
  mret
