/* A store, load or npu.start directly in front of an independent DIV/REM must reach the bus once.
 * Two rounds: the first fills the I-cache, the second runs back to back. */
#include "common.inc"
  li a0, GPIO
  li a1, UART
  li a2, TIMER
  li a4, 1000
  li a5, 7
  li a6, 0x20001000
  li a7, 0x20002000
  li s2, 2
  .balign 16
round:
  sw   a5, 4(a0)
  divu s3, a4, a5
  sw   a5, 0(a1)
  remu s4, a4, a5
  lw   s5, 0(a2)
  div  s6, a4, a5
  .insn s 0x0B, 0, a7, 2(a6)      /* npu.start: copy 2 words */
  rem  s7, a4, a5
  li   t1, 200
2: addi t1, t1, -1
  bnez t1, 2b
  addi s2, s2, -1
  bnez s2, round
  sw   s3, 0(s0)
  sw   s4, 4(s0)
  sw   s6, 8(s0)
  sw   s7, 12(s0)
  FIN
