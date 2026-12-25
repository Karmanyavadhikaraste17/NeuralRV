/* Every case starts here: hart 0 only, s0 = results (0x20000800), traps go to 'unexpected' (result word 31 = mcause). */
#define GPIO  0x80000000
#define UART  0x80001000
#define TIMER 0x80002000
#define NPU   0x80003000
#define SEG7  0x80004000
#define PMU   0x80005000
#define DMA   0x80006000
  .option norelax
  .globl _start
_start:
  csrr t0, mhartid
  beqz t0, 1f
0: csrw mie, zero
  wfi
  j 0b
  .balign 4
unexpected:
  csrr t0, mcause
  sw t0, 124(s0)
9: j 9b
1:
  li s0, 0x20000800
  li sp, 0x20007F00
  la t0, unexpected
  csrw mtvec, t0
  .macro FIN
  li t0, 0x600D0001
  li t1, 0x20000FFC
  sw t0, 0(t1)
99: j 99b
  .endm
