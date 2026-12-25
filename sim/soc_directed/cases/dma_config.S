/* A DMA start with unusual settings (LEN, CFG, SRC, DST) must not block the bus afterwards.
 * Results: [0] = 1 bus write works, [1] = DMA status, [2] = 3 data read works, [3] = 3 DMA port alive,
 * then the first 10 words at 0x20002000. */
#include "common.inc"
  li a0, DMA
  li t0, 0x20001000
  li t1, 1
  li t2, 12
1: sw t1, 0(t0)
  addi t0, t0, 4
  addi t1, t1, 1
  addi t2, t2, -1
  bnez t2, 1b
  li t0, SRC
  sw t0, 8(a0)
  li t0, DST
  sw t0, 12(a0)
  li t0, LEN
  sw t0, 16(a0)
  li t0, CFG
  sw t0, 24(a0)
  li t0, CTRL
  sw t0, 0(a0)
  li t1, 1500
1: addi t1, t1, -1
  bnez t1, 1b
  li t0, 1
  sw t0, 0(s0)
  lw t2, 4(a0)
  sw t2, 4(s0)
  lw t3, 0x3C0(s0)
  li t0, 3
  sw t0, 8(s0)
  sw zero, 28(a0)
  sw t0, 12(s0)
  li t0, 0x20002000
  li t1, 10
  addi t2, s0, 16
1: lw t3, 0(t0)
  sw t3, 0(t2)
  addi t0, t0, 4
  addi t2, t2, 4
  addi t1, t1, -1
  bnez t1, 1b
  FIN
