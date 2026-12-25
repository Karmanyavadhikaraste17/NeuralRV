/* Stores to the five placeholder slaves must complete; loads read the placeholder pattern. */
#include "common.inc"
  li s2, 0x90000000
  li s3, 0x10000000
  li s4, 5
  mv s5, s0
1: li t0, 0x55
  sw t0, 0(s2)
  sw t0, 4(s2)
  lw t1, 0(s2)
  sw t1, 0(s5)
  addi s5, s5, 4
  add s2, s2, s3
  addi s4, s4, -1
  bnez s4, 1b
  FIN
