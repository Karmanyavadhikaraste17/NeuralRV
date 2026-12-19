/* Minimal startup for simulation firmware. Hart 1 parks (wfi loop) so that
 * only hart 0 runs main(). Requires the mhartid CSR (added Dec 2026). */
    .section .init, "ax"
    .global _start
_start:
    csrr    t0, mhartid
    bnez    t0, park
    la      sp, __stack_top
    la      t0, __data_start
    la      t1, __data_end
    la      t2, __data_load_start
1:  bgeu    t0, t1, 2f
    lw      t3, 0(t2)
    sw      t3, 0(t0)
    addi    t0, t0, 4
    addi    t2, t2, 4
    j       1b
2:  la      t0, __bss_start
    la      t1, __bss_end
3:  bgeu    t0, t1, 4f
    sw      zero, 0(t0)
    addi    t0, t0, 4
    j       3b
4:  call    main
halt:
    j       halt
park:
    j       park
