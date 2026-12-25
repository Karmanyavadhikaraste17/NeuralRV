/* minstret counts every instruction once, also around MUL and DIV. */
#include "common.inc"
  li a4, 1000
  li a5, 7
  .macro COUNT op off
  csrr t0, minstret
  .rept 8
  \op a6, a4, a5
  .endr
  nop
  nop
  nop
  nop
  csrr t1, minstret
  sub t1, t1, t0
  sw t1, \off(s0)
  .endm
  COUNT add 0
  COUNT mul 4
  COUNT divu 8
  FIN
