/*
 * sw/link.ld is obsolete - use sdk/ld/neuralrv.ld (IMEM 32 KiB fetch-only,
 * DMEM 32 KiB at 0x2000_0000 for .rodata/.data/.bss/heap/stack). The old script
 * declared 64 KiB of DMEM and put the stack at 0x2001_0000, which aliases the
 * bottom of the real 32 KiB DMEM.
 */
INCLUDE ../sdk/ld/neuralrv.ld
