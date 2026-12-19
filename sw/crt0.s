/*
 * sw/crt0.s is obsolete - the startup code moved to sdk/startup/crt0.S
 * (hart parking, DMEM initialisation, .bss, constructors, trap vector with C
 * dispatch). sw/Makefile now builds through the SDK. This file is intentionally
 * empty so old scripts that still list it keep assembling.
 */
