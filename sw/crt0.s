/* ===================================================================
 * crt0.s — Bare-Metal C Runtime Startup (Boot Code)
 *
 * This is the very first code executed when the CPU powers on.
 * It prepares the environment so C code can run safely:
 *   1. Set stack pointer
 *   2. Copy .data initializers from IMEM to DMEM
 *   3. Zero the .bss section
 *   4. Call main()
 * =================================================================== */

    .section .init, "ax"
    .global _start

_start:
    /* 1. Set up Stack Pointer (top of DMEM, grows downward) */
    la      sp, __stack_top

    /* 2. Copy initialized data from IMEM LMA to DMEM VMA */
    la      t0, __data_start
    la      t1, __data_end
    la      t2, __data_load_start
    beq     t0, t1, .Lskip_data
.Lcopy_data:
    lw      t3, 0(t2)
    sw      t3, 0(t0)
    addi    t0, t0, 4
    addi    t2, t2, 4
    bltu    t0, t1, .Lcopy_data

.Lskip_data:
    /* 3. Zero .bss (uninitialized globals) */
    la      t0, __bss_start
    la      t1, __bss_end
    beq     t0, t1, .Lskip_bss
.Lzero_bss:
    sw      zero, 0(t0)
    addi    t0, t0, 4
    bltu    t0, t1, .Lzero_bss

.Lskip_bss:
    /* 4. Call main() */
    call    main

    /* 5. Halt if main returns */
.Lhalt:
    j       .Lhalt
