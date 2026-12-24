/**
 * @file neuralrv.ld
 * @brief NeuralRV linker script (IMEM-resident program, DMEM data).
 *
 * Memory facts from the RTL (rtl/soc_top_pipeline.v, axi4_interconnect.v):
 *  - IMEM 32 KiB @ 0x0000_0000: FETCH ONLY (separate port per core, $readmemh image).
 *    Loads/stores to 0x0000_0000.. go to DMEM (alias), never to IMEM.
 *  - DMEM 32 KiB @ 0x2000_0000: everything read with loads lives here
 *    (.rodata, .data, init arrays, TLS, .bss, heap, stack). It aliases every 32 KiB.
 *
 * .rodata/.data/.tdata are initialised at boot by __nrv_dinit (generated code,
 * see tools/nrv_image.py), linked as the very last thing in .text so that
 * regenerating it never moves any other code or data.
 */
OUTPUT_ARCH(riscv)
ENTRY(_start)

__nrv_stack_size = DEFINED(__nrv_stack_size) ? __nrv_stack_size : 0x1000;

MEMORY
{
    IMEM (rx)  : ORIGIN = 0x00000000, LENGTH = 32K
    DMEM (rw)  : ORIGIN = 0x20000000, LENGTH = 32K
}

/* Two reserved words at the very top of DMEM (outside the stack). */
__nrv_election = ORIGIN(DMEM) + LENGTH(DMEM) - 4;   /* hart election ticket        */
__nrv_tohost   = ORIGIN(DMEM) + LENGTH(DMEM) - 8;   /* exit code mailbox (sim/dbg) */
__stack_top    = ORIGIN(DMEM) + LENGTH(DMEM) - 16;  /* 16-byte aligned             */

SECTIONS
{
    .text : {
        KEEP(*(.text.init))
        *(.text.unlikely .text.unlikely.*)
        *(.text.startup .text.startup.*)
        *(.text .text.* .gnu.linkonce.t.*)
        KEEP(*(.nrv_trap))
        . = ALIGN(4);
        __nrv_dinit_code = .;
        KEEP(*(.nrv_dinit))       /* MUST stay last in IMEM */
        . = ALIGN(4);
        __text_end = .;
    } > IMEM

    /* ---- initialised DMEM image (written by __nrv_dinit) ---- */
    .dmem_init : ALIGN(8) {
        __dinit_start = .;
        PROVIDE_HIDDEN(__nrv_rodata_start = .);  /* C `const` data: libnrv may keep it loaded in the array */
        *(.srodata.cst16) *(.srodata.cst8) *(.srodata.cst4) *(.srodata.cst2)
        *(.srodata .srodata.*)
        *(.rodata .rodata.* .gnu.linkonce.r.*)
        PROVIDE_HIDDEN(__nrv_rodata_end = .);
        . = ALIGN(4);
        PROVIDE_HIDDEN(__preinit_array_start = .);
        KEEP(*(.preinit_array))
        PROVIDE_HIDDEN(__preinit_array_end = .);
        PROVIDE_HIDDEN(__init_array_start = .);
        KEEP(*(SORT_BY_INIT_PRIORITY(.init_array.*) SORT_BY_INIT_PRIORITY(.ctors.*)))
        KEEP(*(.init_array .ctors))
        PROVIDE_HIDDEN(__init_array_end = .);
        PROVIDE_HIDDEN(__fini_array_start = .);
        KEEP(*(SORT_BY_INIT_PRIORITY(.fini_array.*) SORT_BY_INIT_PRIORITY(.dtors.*)))
        KEEP(*(.fini_array .dtors))
        PROVIDE_HIDDEN(__fini_array_end = .);
        *(.data .data.* .gnu.linkonce.d.*)
        . = ALIGN(8);
        __global_pointer$ = . + 0x800;
        *(.sdata .sdata.* .sdata2 .sdata2.* .gnu.linkonce.s.*)
        . = ALIGN(4);
    } > DMEM

    .tdata : ALIGN(4) {
        __tls_base = .;
        *(.tdata .tdata.* .gnu.linkonce.td.*)
        . = ALIGN(4);
        __dinit_end = .;
    } > DMEM

    .tbss (NOLOAD) : ALIGN(4) {
        __bss_start = .;
        *(.tbss .tbss.* .gnu.linkonce.tb.*)
        *(.tcommon)
        . = ALIGN(4);
    } > DMEM
    /* .tbss does not advance '.', reserve its space explicitly (picolibc idiom) */
    .tbss_space (NOLOAD) : { . = . + SIZEOF(.tbss); } > DMEM

    .bss (NOLOAD) : ALIGN(4) {
        *(.sbss .sbss.* .gnu.linkonce.sb.*)
        *(.scommon)
        *(.bss .bss.* .gnu.linkonce.b.*)
        *(COMMON)
        . = ALIGN(4);
        __bss_end = .;
    } > DMEM

    .heap (NOLOAD) : ALIGN(8) {
        __heap_start = .;
        end = .; _end = .;
    } > DMEM
    __heap_end = __stack_top - __nrv_stack_size;
    __stack_limit = __heap_end;

    /* picolibc TLS helpers */
    __tdata_source = __tls_base;
    __tdata_size = SIZEOF(.tdata);
    __tbss_size = SIZEOF(.tbss);
    __tls_size = __tdata_size + __tbss_size;
    __arm32_tls_tcb_offset = 0;
    __arm64_tls_tcb_offset = 0;

    /DISCARD/ : { *(.eh_frame .eh_frame_hdr .eh_frame.*) *(.note.GNU-stack) }

    ASSERT(__heap_start <= __heap_end, "NeuralRV: DMEM overflow (.rodata+.data+.bss+stack > 32 KiB)")
    ASSERT(__text_end <= ORIGIN(IMEM) + LENGTH(IMEM), "NeuralRV: IMEM overflow")
}
