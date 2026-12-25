/* npu.wait: (1) back-to-back start/wait pairs each wait for their own transfer,
 * (2) an interrupt is taken while it waits for a DMA that never comes.
 * [0..2] = last word of three copies read right after npu.wait, [3] = 7 when the handler broke the wait. */
#include "common.inc"
  li a0, 0x20001000
  li t1, 0x11
  li t2, 64
  mv t0, a0
1: sw t1, 0(t0)
  addi t0, t0, 4
  addi t1, t1, 1
  addi t2, t2, -1
  bnez t2, 1b
  li a1, 0x20002000
  li a2, 0x20003000
  li a3, 0x20004000
  .balign 16
  .insn s 0x0B, 0, a1, 64(a0)
  .insn s 0x0B, 1, x0, 0(x0)
  .insn s 0x0B, 0, a2, 64(a0)
  .insn s 0x0B, 1, x0, 0(x0)
  lw t4, 252(a2)
  .insn s 0x0B, 0, a3, 64(a0)
  .insn s 0x0B, 1, x0, 0(x0)
  lw t5, 252(a3)
  lw t3, 252(a1)
  sw t3, 0(s0)
  sw t4, 4(s0)
  sw t5, 8(s0)
  la t0, trap
  csrw mtvec, t0
  li t0, 0x80
  csrw mie, t0
  li s2, TIMER
  li s3, DMA
  li t0, 2
  sw t0, 4(s3)                    /* clear DONE: nothing will raise it again */
  lw t1, 0(s2)
  sw zero, 12(s2)
  addi t1, t1, 300
  sw t1, 8(s2)
  csrwi mstatus, 8
  .insn s 0x0B, 1, x0, 0(x0)
after:
  FIN
  .balign 4
trap:
  li t5, -1
  sw t5, 12(s2)
  li t0, 7
  sw t0, 12(s0)
  la t0, after
  csrw mepc, t0
  mret
