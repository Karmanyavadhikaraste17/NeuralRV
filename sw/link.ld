/* ===================================================================
 * link.ld — Linker Script for RISC-V SoC
 *
 * This tells the GCC linker where to put code and data in memory.
 * Our architecture is Harvard: 
 *   - Instructions live in IMEM (0x00000000 - 0x00000FFF) -> 4KB
 *   - Data lives in DMEM (0x00000000 - 0x00000FFF) -> 4KB
 * 
 * Wait, because IMEM and DMEM share the same address space (0x0000_0000),
 * the linker needs to think they are one continuous block or separate memories.
 * Since we have an instruction bus and a data bus that map differently,
 * we will build the ELF with .text at 0x0, and .data/.bss at 0x10000000,
 * and then split them using objcopy.
 *
 * Actually, to keep it simple and match standard bare-metal:
 * Let's map everything linearly for the ELF, and our elf2hex script
 * will extract .text for IMEM and .data for DMEM.
 * =================================================================== */

MEMORY
{
    /* Instruction Memory: 4KB at 0x0000_0000 */
    IMEM (rx)  : ORIGIN = 0x00000000, LENGTH = 4K
    
    /* Data Memory: 4KB at 0x2000_0000 (virtual link address to avoid overlap) 
     * In the actual hardware, it's at 0x0000_0000 on the Data AXI bus.
     * We link it at 0x20000000 so GCC doesn't overlap the sections.
     * The hardware load/stores will just mask off the top bits! */
    DMEM (rwx) : ORIGIN = 0x20000000, LENGTH = 4K
}

ENTRY(_start)

SECTIONS
{
    /* Code goes into IMEM */
    .text : {
        KEEP(*(.init))      /* _start boot code */
        *(.text .text.*)    /* C functions */
        *(.rodata .rodata.*) /* Read-only data (strings, const arrays) */
        . = ALIGN(4);
    } > IMEM

    /* Data goes into DMEM */
    __data_load_start = LOADADDR(.data);
    .data : AT(ADDR(.text) + SIZEOF(.text)) {
        . = ALIGN(4);
        __data_start = .;
        *(.data .data.*)    /* Initialized globals */
        . = ALIGN(4);
        __data_end = .;
    } > DMEM

    .bss : {
        . = ALIGN(4);
        __bss_start = .;
        *(.bss .bss.*)      /* Uninitialized globals */
        *(COMMON)
        . = ALIGN(4);
        __bss_end = .;
    } > DMEM

    /* Stack goes at the very end of DMEM (grows downwards) */
    __stack_top = ORIGIN(DMEM) + LENGTH(DMEM);
}
