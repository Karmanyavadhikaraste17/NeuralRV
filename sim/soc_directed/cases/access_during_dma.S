/* One access (ACC) to TGT at every distance 0..N-1 from the start of a DMA of ROWS rows of LEN words.
 * Fails as a hang when the arbiter withdraws the address of the CPU. */
#include "common.inc"
  li a0, DMA
  li a1, TGT
  li a2, 0x20001000
  li a3, 0x20002000
  li s2, N
  la s5, sled_end
next:
  sw a2, 8(a0)
  sw a3, 12(a0)
  li t0, LEN
  sw t0, 16(a0)
  sw t0, 24(a0)
  sw zero, 28(a0)
  sw zero, 32(a0)
  li t0, ROWS
  sw t0, 36(a0)
  li t0, 1
  slli t1, s2, 2
  sub t1, s5, t1
  .balign 16
  sw t0, 0(a0)
  jr t1
  .rept N
  nop
  .endr
sled_end:
  ACC
4: lw t2, 4(a0)
  andi t2, t2, 2
  beqz t2, 4b
  addi s2, s2, -1
  bgez s2, next
  FIN
