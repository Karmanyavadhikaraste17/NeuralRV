/* litex.ld (TARGET=litex) -- everything in LiteX main_ram (loaded by the BIOS).
 * MEMORY comes from the BOARD's generated regions.ld (sdk/targets/litex/boards/<BOARD>/). */
OUTPUT_ARCH(riscv)
ENTRY(_start)
INCLUDE regions.ld
__nrv_stack_size = DEFINED(__nrv_stack_size) ? __nrv_stack_size : 0x2000;
__nrv_heap_size  = DEFINED(__nrv_heap_size)  ? __nrv_heap_size  : 0x8000;

SECTIONS
{
    .text : {
        KEEP(*(.text.init))
        KEEP(*(.text.nrv_trap))
        *(.text .text.* .gnu.linkonce.t.*)
        . = ALIGN(4);
        __text_end = .;
    } > main_ram
    .rodata : ALIGN(8) {
        PROVIDE_HIDDEN(__nrv_rodata_start = .);  /* C `const` data: libnrv may keep it loaded in the array */
        *(.rodata .rodata.* .gnu.linkonce.r.*)
        *(.srodata .srodata.*)
        PROVIDE_HIDDEN(__nrv_rodata_end = .);
        . = ALIGN(8);
    } > main_ram
    .init_array : ALIGN(4) {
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
    } > main_ram
    .data : ALIGN(8) {
        *(.data .data.* .gnu.linkonce.d.*)
        . = ALIGN(8);
        __global_pointer$ = . + 0x800;
        *(.sdata .sdata.*)
        . = ALIGN(4);
    } > main_ram
    .tdata : ALIGN(4) {
        __tls_base = .;
        *(.tdata .tdata.*)
        . = ALIGN(4);
    } > main_ram
    .tbss (NOLOAD) : ALIGN(4) {
        __bss_start = .;
        *(.tbss .tbss.*)
        . = ALIGN(4);
    } > main_ram
    .tbss_space (NOLOAD) : { . = . + SIZEOF(.tbss); } > main_ram
    .bss (NOLOAD) : ALIGN(4) {
        *(.sbss .sbss.*) *(.bss .bss.*) *(COMMON)
        . = ALIGN(4);
        __bss_end = .;
    } > main_ram
    .heap (NOLOAD) : ALIGN(8) {
        __heap_start = .;
        end = .; _end = .;
        . = . + __nrv_heap_size;
        __heap_end = .;
    } > main_ram
    .stack (NOLOAD) : ALIGN(16) {
        . = . + __nrv_stack_size;
        __stack_top = .;
    } > main_ram
    __tdata_source = __tls_base;
    __tdata_size = SIZEOF(.tdata);
    __tbss_size = SIZEOF(.tbss);
    __tls_size = __tdata_size + __tbss_size;
    __arm32_tls_tcb_offset = 0;
    __arm64_tls_tcb_offset = 0;
    /DISCARD/ : { *(.eh_frame .eh_frame_hdr .eh_frame.*) *(.note.GNU-stack) }
}
