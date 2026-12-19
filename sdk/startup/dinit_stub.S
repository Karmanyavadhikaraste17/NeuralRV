/* Pass-1 / DINIT=0 placeholder: DMEM image is assumed to be preloaded. */
    .section .nrv_dinit, "ax"
    .globl  __nrv_dinit
    .type   __nrv_dinit, @function
__nrv_dinit:
    ret
    .size   __nrv_dinit, . - __nrv_dinit
