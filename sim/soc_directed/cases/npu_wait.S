/* npu.wait: (1) back-to-back start/wait pairs each wait for their own transfer,
 * (2) it does not wait when no transfer runs, (3) it waits for a transfer without IRQ_EN and takes a timer interrupt.
 * [0..2] = last word of three copies read right after npu.wait, [3] = 7: interrupt during the wait, [4] = 2: DONE. */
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
  /* no transfer at all: must not wait */
  .insn s 0x0B, 1, x0, 0(x0)
  /* a register transfer without IRQ_EN, 30 rows long; a timer interrupt arrives while npu.wait waits for it */
  la t0, trap
  csrw mtvec, t0
  li t0, 0x80
  csrw mie, t0
  li s2, TIMER
  li s3, DMA
  li t0, 0x20005000
  sw a0, 8(s3)
  sw t0, 12(s3)
  li t1, 64
  sw t1, 16(s3)
  sw t1, 24(s3)
  sw zero, 28(s3)
  sw zero, 32(s3)
  li t1, 30
  sw t1, 36(s3)
  lw t1, 0(s2)
  sw zero, 12(s2)
  addi t1, t1, 700
  sw t1, 8(s2)
  csrwi mstatus, 8
  li t1, 1
  sw t1, 0(s3)
  .insn s 0x0B, 1, x0, 0(x0)
  lw t1, 4(s3)
  sw t1, 16(s0)                   /* DMA status right after the wait: DONE, not BUSY */
  FIN
  .balign 4
trap:
  sw t0, 0x100(s0)
  li t0, -1
  sw t0, 12(s2)
  lw t0, 4(s3)
  addi t0, t0, 6
  sw t0, 12(s0)                   /* 7 = the DMA was still busy when the handler ran */
  lw t0, 0x100(s0)
  mret
