/**
 * @file crt0.S
 * @brief NeuralRV reset vector, hart election, C runtime init and trap vector.
 *
 * Boot sequence (both cores leave reset at PC 0 with the same IMEM image):
 *   1. Park every core except hart 0. On RTL with mhartid (misa != 0) this is a
 *      CSR read. On older RTL (no mhartid: both cores read 0) the cores run an
 *      election: each reads mtime (bus-serialised -> unique ticket), stores it in
 *      the shared DMEM word __nrv_election, spins, reads it back; last writer wins.
 *      The other core parks forever in a no-memory-traffic loop, interrupts off.
 *   2. gp, sp, tp, mtvec.
 *   3. __nrv_dinit(): writes the initial image of .rodata/.data/.tdata into DMEM.
 *      IMEM is fetch-only in this SoC, so constants cannot be copied from flash
 *      like on an MCU; tools/nrv_image.py turns the DMEM image into code
 *      (li/sw sequences) that is linked last in .text. With DINIT=0 the image is
 *      expected to be preloaded (simulation / future RTL with DMEM init file).
 *   4. zero .bss (+ .tbss), run C/C++ constructors, call main(), exit().
 */
    .section .text.init, "ax"
    .globl  _start
    .type   _start, @function
_start:
    .option push
    .option norelax
    csrw    mie, zero
    csrw    mstatus, zero

    /* Dec-2026 RTL: misa != 0 and mhartid is implemented -> park every hart != 0. */
    csrr    t0, misa
    beqz    t0, .Lelect
    csrr    t0, mhartid
    bnez    t0, __nrv_park
    j       .Lelected
.Lelect:
#ifndef NRV_NO_HART_ELECTION
    /* Older RTL: no mhartid (reads 0 on both cores) -> elect hart 0 through DMEM. */
    li      t0, 0x80002000          /* TIMER.MTIME_LO                          */
    lw      t1, 0(t0)               /* unique per core (AXI reads serialise)   */
    la      t2, __nrv_election      /* shared DMEM word (top of DMEM)          */
    sw      t1, 0(t2)
    li      t3, 2048                /* wait >> worst-case skew between cores   */
1:  addi    t3, t3, -1
    bnez    t3, 1b
    lw      t4, 0(t2)               /* D$ miss -> reads the shared DMEM word   */
    bne     t4, t1, __nrv_park
#endif
.Lelected:
    la      gp, __global_pointer$
    .option pop
    la      sp, __stack_top
    la      tp, __tls_base
    la      t0, __nrv_trap_entry
    csrw    mtvec, t0

    call    __nrv_dinit             /* initialise .rodata/.data/.tdata in DMEM */

    la      t0, __bss_start
    la      t1, __bss_end
    bgeu    t0, t1, 3f
2:  sw      zero, 0(t0)
    addi    t0, t0, 4
    bltu    t0, t1, 2b
3:
    call    __nrv_runtime_init      /* UART baud, constructors (startup.c)     */
    li      a0, 0
    li      a1, 0
    call    main
    call    exit                    /* never returns                           */
4:  j       4b
    .size   _start, . - _start

/* Losing core: interrupts off (mie = 0), no loads/stores. Since Dec 2026 WFI
 * really sleeps: with mie = 0 nothing can wake it, so the hart stays clock-gated
 * (PMU.STATUS.CPU1_GATED). On older RTL WFI is a NOP and this is a spin loop. */
    .globl  __nrv_park
__nrv_park:
    csrw    mie, zero
    csrw    mstatus, zero
5:  wfi
    j       5b

/* ---------------------------------------------------------------------------
 * Trap vector (mtvec, direct mode). Saves the 16 caller-saved registers,
 * calls nrv_trap_dispatch(mcause, mepc, regs) and resumes at its return value.
 * ------------------------------------------------------------------------- */
    .section .nrv_trap, "ax"
    .balign 4
    .globl  __nrv_trap_entry
    .type   __nrv_trap_entry, @function
__nrv_trap_entry:
    addi    sp, sp, -64
    sw      ra,  0(sp)
    sw      t0,  4(sp)
    sw      t1,  8(sp)
    sw      t2, 12(sp)
    sw      a0, 16(sp)
    sw      a1, 20(sp)
    sw      a2, 24(sp)
    sw      a3, 28(sp)
    sw      a4, 32(sp)
    sw      a5, 36(sp)
    sw      a6, 40(sp)
    sw      a7, 44(sp)
    sw      t3, 48(sp)
    sw      t4, 52(sp)
    sw      t5, 56(sp)
    sw      t6, 60(sp)
    csrr    a0, mcause
    csrr    a1, mepc
    mv      a2, sp
    call    nrv_trap_dispatch
    csrci   mstatus, 8              /* a handler may have enabled interrupts: not while mepc is set */
    csrw    mepc, a0
    lw      ra,  0(sp)
    lw      t0,  4(sp)
    lw      t1,  8(sp)
    lw      t2, 12(sp)
    lw      a0, 16(sp)
    lw      a1, 20(sp)
    lw      a2, 24(sp)
    lw      a3, 28(sp)
    lw      a4, 32(sp)
    lw      a5, 36(sp)
    lw      a6, 40(sp)
    lw      a7, 44(sp)
    lw      t3, 48(sp)
    lw      t4, 52(sp)
    lw      t5, 56(sp)
    lw      t6, 60(sp)
    addi    sp, sp, 64
    mret
#ifndef NRV_NO_MRET_PAD
    nop                             /* RTL before 25 Dec 2026 executes the word after mret */
    nop
#else
    li      t0, -1                  /* tests: visible at once if the CPU executes the word behind MRET */
#endif
    .size   __nrv_trap_entry, . - __nrv_trap_entry
