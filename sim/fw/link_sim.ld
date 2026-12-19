/* Linker script for the self-checking simulation firmware (sim/fw).
 * IMEM 32 KB @ 0x0000_0000 (.text/.rodata), DMEM 32 KB window @ 0x2000_0000.
 * NOTE: data-side loads from 0x0000_xxxx are served by DMEM (S0 decodes
 * 0x0000_0000-0x3FFF_FFFF), so the same image is preloaded into DMEM
 * (soc_top_pipeline DMEM_INIT_HEX). .data/.bss/stack live in the upper
 * half of DMEM (0x2000_4000..0x2000_7FFF) so they never overlap the
 * read-only mirror in the lower 16 KB. See docs/MEMORY_MAP.md. */
MEMORY {
  IMEM (rx)  : ORIGIN = 0x00000000, LENGTH = 16K
  DMEM (rwx) : ORIGIN = 0x20004000, LENGTH = 16K
}
ENTRY(_start)
SECTIONS {
  .text   : { KEEP(*(.init)) *(.text .text.*) . = ALIGN(4); } > IMEM
  .rodata : { *(.rodata .rodata.* .srodata .srodata.*) . = ALIGN(4); } > IMEM
  .data   : AT(ADDR(.rodata) + SIZEOF(.rodata)) {
      __data_start = .; *(.data .data.* .sdata .sdata.*) . = ALIGN(4); __data_end = .;
  } > DMEM
  __data_load_start = LOADADDR(.data);
  .bss (NOLOAD) : { __bss_start = .; *(.bss .bss.* .sbss .sbss.* COMMON) . = ALIGN(4); __bss_end = .; } > DMEM
  __stack_top = ORIGIN(DMEM) + LENGTH(DMEM) - 16;
  /DISCARD/ : { *(.comment) *(.riscv.attributes) *(.note*) *(.eh_frame*) }
}
