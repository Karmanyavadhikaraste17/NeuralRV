/* crt0.S (TARGET=litex) -- entry for apps loaded into LiteX main_ram by the BIOS
 * (serial boot: litex_term --kernel app.bin, or main_ram init in litex_sim).
 * The whole image (.text/.rodata/.data) is already in RAM: only .bss is cleared.
 * Trap vector: saves caller-saved registers, calls nrv_trap_dispatch(mcause, mepc, regs). */
    .section .text.init, "ax"
    .globl  _start
    .type   _start, @function
_start:
    .option push
    .option norelax
    csrw    mie, zero
    csrw    mstatus, zero
    la      gp, __global_pointer$
    .option pop
    la      sp, __stack_top
    la      t0, __nrv_trap_entry
    csrw    mtvec, t0
    la      t0, __bss_start
    la      t1, __bss_end
    bgeu    t0, t1, 3f
2:  sw      zero, 0(t0)
    addi    t0, t0, 4
    bltu    t0, t1, 2b
3:
    call    __nrv_runtime_init
    li      a0, 0
    li      a1, 0
    call    main
    call    exit
4:  j       4b
    .size   _start, . - _start

    .section .text.nrv_trap, "ax"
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
    .size   __nrv_trap_entry, . - __nrv_trap_entry
