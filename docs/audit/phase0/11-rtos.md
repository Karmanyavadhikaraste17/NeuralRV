# Phase 0, agent 11: RTOS / kernel readiness

Tree: branch audit/full-review (b94bd60). Labels: FACT = seen in code or in a log, CLAIM = only a document says so, INFERENCE = my conclusion.
"SIM" = my own directed test, Icarus on the unmodified SoC RTL, 25 MHz testbench clock, files in `/tmp/p0/11` (temporary). Nothing was measured on a board.

**There is no RTOS and no scheduler for the NeuralRV SoC.** FACT: a repository-wide grep for freertos, zephyr, rtos, scheduler, context switch,
preempt, semaphore, mutex, threadx, nuttx finds no kernel source, no task type and no context-switch code. The only hits with content:

* `litex/zephyr/build_hello.sh` + `nrv_soc_sim.overlay`: script that builds stock Zephyr v4.3.0 `hello_world` for the **LiteX/VexRiscv** SoC, not for
  this project's CPU. No Zephyr source in the repo. "Not re-verified" by its own README (`litex/README.md:210-214`). `litex/README.md:98` says "RTOS: none" for the own core.
* `docs/research/research-gaps-first-survey.md:182,336,339`: a plan (FreeRTOS first, then Zephyr). CLAIM.

## 1. What exists

| Topic | State (FACT unless marked) | Evidence |
|---|---|---|
| Trap entry | `mtvec` direct only. Saves **16 caller-saved registers, 64 bytes, on the interrupted stack**. Not saved: s0-s11, gp, tp, mstatus. mepc is passed to C and written back from its return value | `sdk/startup/crt0.S:90-130`, `rtl/csr.v:109` |
| ISR stack | does not exist; every stack must hold the deepest ISR | `crt0.S:91` |
| Context switch in the trap | not possible with this entry (s-registers and mstatus missing, sp not swapped) | `crt0.S:90-130` |
| Nested interrupts | Hardware clears MIE on entry (`csr.v:133-136`). Enabling MIE in a handler is unsafe: mstatus is not saved and the exit does `csrw mepc` ... `mret` with MIE still 1 (INFERENCE from code; see also lead 2) | `crt0.S:112-130` |
| Accidental nesting | `nrv_timer_periodic()`, `nrv_uart_rx_irq_enable()` and `nrv_sleep_until()` set MIE unconditionally, also when called from an ISR or a critical section | `timer.c:106`, `uart.c:109`, `pmu.c:50-53` in `sdk/drivers` |
| Interrupt causes | MTIP (7), MEIP (11). External wins over timer. No priorities, no threshold | `csr.v:84,93-94,139` |
| Software interrupt (msip) | **does not exist**: mip.3 is wired 0, mie.3 cannot be set | `csr.v:84,153` |
| Synchronous traps | ecall = 11, illegal major opcode = 2. **ebreak is also reported as 11.** No misaligned, access-fault or bus-error trap | `control_unit.v:200-203,243`, `cpu_core_pipeline.v:605` |
| External controller | "PLIC-lite", 2 registers at `0x8000_2100`: pending / enable for UART RX, NPU, DMA. No claim/complete, no priority, one shared line to both harts. No GPIO and no UART TX interrupt | `axi4_timer_slave.v:221-239`, `uart.v:72` |
| SDK dispatch | one handler for timer, one for all external sources | `sdk/startup/trap.c:13-23` |
| Timer | 64-bit mtime / mtimecmp at `0x8000_2000` / `0x8000_2008`, +1 per system clock (40 ns at 25 MHz), level interrupt. Offsets are **not** the CLINT map (0xBFF8 / 0x4000), and there is **one mtimecmp for both harts** | `rtl/timer.v:43-69`, `soc_top_pipeline.v:496,516` |
| 64-bit access | no hardware latch. `nrv_timer_now()` uses the hi/lo/hi loop; `nrv_timer_set_compare()` writes hi = -1 first. Both sequences are correct for one hart | `sdk/drivers/timer.c:15-36` |
| mscratch | implemented, 32-bit RW; **no software uses it** | `csr.v:76,155`; grep |
| Privilege modes, PMP | M-mode only. No mode register; MPP is plain storage, MRET ignores it. PMP does not exist | `csr.v:106-160` |
| Unimplemented CSRs | read 0, ignore writes, **do not trap** (so do PMP CSRs) | `csr.v:158,182` |
| A extension | does not exist (`misa` = I+M). LR/SC/AMO trap as illegal (mcause 2), so they can be emulated | `csr.v:176`, `control_unit.v:243` |
| What replaces atomics | `nrv_irq_save/restore` (csrrci MIE). Enough for one hart. For two harts nothing: ARLOCK is tied 0, D-caches are not coherent, DMEM is always cached (only bit 31 bypasses) | `nrv_irq.h:55-63`, `l1_dcache.v:125,216` |
| Critical sections today | GPIO read-modify-write, Arduino `attachInterrupt`, and DHT11: up to 7.5 ms with interrupts off by its own timeouts (3 x 100 us + 40 x 180 us) | `gpio.c:12-38`, `dht11.c:41-54` |
| Idle | WFI stops fetch and wakes on `mip & mie` even with MIE = 0; mepc = WFI + 4. Race-free sleep pattern exists | `cpu_core_pipeline.v:829-863`, `pmu_wfi_selftest` T2-T4 |
| Hart 1 | same reset PC and IMEM image, parked by crt0; shares timer and external lines | `crt0.S:76-80` |

Tick options (INFERENCE): 1 kHz = 25,000 cycles at 25 MHz; tickless is possible because mtime keeps running in WFI. The single mtimecmp then belongs to the
kernel: `nrv_timer_periodic()`, Arduino `attachInterrupt()` and direct `nrv_timer_set_compare()` users cannot run beside it.

### Interrupt cost today (FACT, SIM, 29 samples, trivial handler, hart 1 parked, no DMA traffic)

| Quantity in cycles | ALU loop | DMEM loop | MMIO loop | DIV loop |
|---|---|---|---|---|
| timer line high to trap taken | 0-3 | 0-3 | 0-3 | 0-32 |
| trap taken to first instruction of the C handler, SDK entry | 166 (first: 230) | 162 | 173 | 166 |
| trap taken to MRET, SDK entry | 263 (first: 407) | 270 | 286 | 274 |
| save of a kernel-size frame (31 words) up to the C call | 188-193 | 164 | 149 | 157 |
| restore of that frame up to MRET | 68 (first: 156) | 57 | 68 | 46 |

So one full save + restore costs about 200 to 260 cycles (8 to 10 us at 25 MHz) before any scheduler code. The save dominates: every store is a
write-through bus transaction that stalls the pipeline (`l1_dcache.v:284-295,367-385`). These are few samples, not a worst case.

### Memory left for a kernel (FACT, gcc 13.2, picolibc, -Os, built in `/tmp/p0/11`)

| Program | IMEM of 32,768 | DMEM static (rodata + data + bss) | + 4 KB stack |
|---|---|---|---|
| empty main | 1,668 | 128 | yes |
| `hello_printf` | 6,172 (code 4,736 + dinit 1,436) | 776 | yes |
| `always_on_vibration` (DINIT=0) | 15,272 | 9,980 | yes |
| `nrv_cookbook` | 25,284 | 20,356 | yes |
| `irq_stress` (NRVCC=1) | 26,468 | 13,584 | yes |
| **FreeRTOS V11.1.0 size probe** (2 tasks, queue, mutex, static memory; linked, **never run**) | 9,772 (**+8,104** over empty main) | 3,120 (four 512-byte stacks included) | yes |

INFERENCE: a FreeRTOS application with printf starts near 14 KB of IMEM. The programs that use most of libnrv do not fit with a kernel (25,284 + 8,104 > 32,768).
Constants cost twice: DMEM, plus generated `li/sw` code in IMEM (688 bytes became 1,436 in `hello_printf`).

### libnrv and drivers under preemption

* libnrv is not reentrant: about 20 static objects (`sw/nrv/nrv_core.c:89-113`, `nrv.c:107` = 1 KB static buffer). The README says "not reentrant: do not call it from
  interrupt handlers" (`sw/nrv/README.md:132`); it does not mention tasks. One mutex around every call is the minimum. `nrv_mac()` alone has a 688-byte stack frame (FACT, -fstack-usage), so a calling task needs well over 1 KB.
* `hw_dma()` in libnrv and `dma_run()` in the SDK drive the **same** DMA engine without a lock (`nrv_hw.c:21-36`, `dma.c:10-34`). VMM and legacy NPU drivers: same pattern.
* All waits are busy-waits; no driver blocks on an interrupt. UART TX has no interrupt, so printf spins at 115,200 baud.
* Driver timeouts are wall-clock: 100,000 cycles = 4 ms for the NPU (`npu.c:16,29-37`), 80 ms for DMA (`dma.c:8`).
* The `s_ring` UART buffer is single-reader. PMU clock on/off is an unguarded read-modify-write (`nrv_pmu.h`, `nrv_pmu_clock_on/off`).

## 2. Interfaces and contracts to other domains

| Contract | Owner | Duplicated in |
|---|---|---|
| Trap frame (order ra,t0-t2,a0-a7,t3-t6; `regs[4]` = a0), `nrv_trap_dispatch(mcause, mepc, regs)` | `crt0.S`, `nrv_irq.h:34-41` | LiteX variant in `sdk/targets/litex`, Arduino copy of the SDK (kept equal by `run_all_tests.sh:132-137`) |
| Timer and interrupt registers | RTL; `sdk/soc/neuralrv.json` generates `neuralrv_regs.h`, SVD, REGISTERS.md | literal addresses `0x80002100/104` in `nrv_irq.h:70-76`; `sw/hal/soc.h`; `docs/MEMORY_MAP.md` |
| Stack, heap, `__stack_top`, `__nrv_tohost` | `sdk/ld/neuralrv.ld` | `sdk/tools/nrv_image.py`, `sdk/sim/tb_sdk.v` (word 0x1FFE) |
| IMEM is fetch-only, constants live in DMEM | `axi4_imem_slave.v`, linker script | decides the Zephyr option below |
| `npu.wait` waits on `dma_irq` level (DONE & IRQ_EN), not on the NPU | `soc_top_pipeline.v:496`, `axi4_dma.v:154` | `nrv_dma.h` (`NRV_DMA_WAIT`) |
| MRET behaviour (fix a090c93) | CPU lead | stock kernels have no padding after `mret` and depend on the fix |

## 3. Build and test commands of this domain

No RTOS build or test exists. Tests a kernel would rely on:

| Command | Checks | Needs | `run_all_tests.sh` | CI (`--quick`) |
|---|---|---|---|---|
| `make -C sdk APP=examples/timer_interrupt APP_CFLAGS=-DPERIOD_US=500 sim` | 30 ticks, replay/skip detection | riscv gcc, Icarus or Verilator | yes | yes |
| `make -C sdk APP=examples/pmu_wfi_selftest sim` | WFI, mepc, wake with MIE = 0 | same | yes | yes |
| `make -C sdk APP=examples/hw_selftest sim` | illegal trap, NPU/DMA interrupts | same | yes | yes |
| `irq_stress` with `-DNRV_NO_MRET_PAD` (`sdk/sim/run_all.sh:129-137`) | instruction after MRET is squashed | same, NPU v2 build | full run only | **no**: `--quick` sets `SKIP_NPU_V2=1` (`run_all_tests.sh:66`) |

### Measurement plan: interrupt latency and context-switch cost on the RTL

Method (tried in this phase): a passive module `mon`, compiled as a second top next to `tb_sdk`, reads `u_cpu0.tmr_irq`, `trap_take`, `mret_take`, `idex_pc` and `u_pmu.mark`; symbol
addresses come in as plusargs from `nm`. No RTL change, no instrumentation cost. Cross-check with `mcycle` read in software.

1. Files to write: `sdk/sim/mon_irq.v`, `sdk/examples/rtos_latency/{main.c,app.mk}`, `sdk/sim/run_rtos_bench.sh`, result table in `docs/reports/`.
2. Quantities: L1 line to `trap_take`; L2 to first ISR instruction; L3 ISR end to interrupted code; C1 yield task to task (ecall); C2 semaphore given in ISR to first instruction of the woken task; C3 tick without switch; C4 longest time with an enabled interrupt pending and not taken.
3. Background loads: ALU, DMEM, MMIO, DIV, 255-word DMA bursts (DMA beats the CPU in the arbiter, `axi4_arbiter.v:203-208`), `npu.wait`, a libnrv job, UART RX at full rate, hart 1 parked and active. I-cache cold and warm.
4. Statistics: at least 1,000 events per case with pseudo-random phase; report minimum, median, 99th percentile, maximum and the PC at the maximum. My Icarus run needed 32 s for 60,000 cycles on the loaded machine, so this needs the Verilator build.
5. Baselines in the same table: bare SDK handler (above), then each kernel. State clock, cache size, compiler and flags. A simulated maximum is an observed maximum, not a proven bound.

## 4. What does not exist, and the three options

Missing: kernel, port layer, ISR stack, full-context trap entry, software interrupt, interrupt priorities, per-hart timer compare, memory protection, stack-overflow detection, atomics,
hart-to-hart signalling, driver locks, blocking drivers, UART TX interrupt, D-cache invalidate (`flush` tied 0, `cpu_core_pipeline.v:716`), any latency test.

| | FreeRTOS V11 (RISC-V port) | Zephyr v4.3 | Minimal own kernel |
|---|---|---|---|
| Hardware it needs | mtime/mtimecmp at any two addresses, ecall, MRET, mstatus/mepc/mcause/mie. **All present**; msip, mscratch, PMP and A not needed (`portASM.S`, `port.c` read) | same; without A it uses `ATOMIC_OPERATIONS_C` (`arch/Kconfig:111`); `riscv,machine-timer` takes free mtime/mtimecmp addresses | what the author chooses |
| Hardware lacking | nothing for one hart. SMP: everything (atomics, IPI, coherence, second mtimecmp) | nothing mandatory for one hart; userspace impossible (no U-mode, no PMP) | nothing for one hart |
| SDK lacking | config, glue, IRQ stack symbol, driver locks | SoC, board, devicetree, UART, GPIO and interrupt drivers, **linker layout**: stock script puts rodata in ROM, IMEM cannot be read by loads | full trap entry, scheduler, queues, tests |
| Files to write | `sdk/rtos/freertos/FreeRTOSConfig.h`, `sdk/rtos/freertos/nrv_glue.c` (mtvec, `freertos_risc_v_application_interrupt_handler` to `nrv_trap_dispatch`, exception and stack hooks, WFI idle), `sdk/rtos/freertos/freertos.mk`, kernel copy under `sdk/rtos/freertos/kernel/`; chip header: stock `RISCV_MTIME_CLINT_no_extensions` can be reused; `__freertos_irq_stack_top` in `sdk/ld/neuralrv.ld` (or `configISR_STACK_SIZE_WORDS`) | out-of-tree module `zephyr/`: `zephyr/module.yml`, `soc/neuralrv/{soc.yml,Kconfig,Kconfig.soc,Kconfig.defconfig,CMakeLists.txt,linker.ld}`, `dts/riscv/neuralrv.dtsi`, `dts/bindings/*`, `boards/neuralrv/de2_115/{board.yml,*.dts,*_defconfig,Kconfig.*}`, `drivers/serial/uart_nrv.c`, `drivers/gpio/gpio_nrv.c`, `drivers/interrupt_controller/intc_nrv_plic_lite.c` | `sdk/rtos/nrvk/{nrvk.h,nrvk.c,nrvk_switch.S}`, `nrvk.mk`, tests |
| Common to all | `sdk/include/nrv_lock.h` with weak hooks used by `dma.c`, `npu.c`, `vmm.c`, `uart.c`, `sw/nrv/nrv_core.c`; `sdk/examples/rtos_two_tasks/`; an entry in `sdk/sim/run_all.sh` | same | same |
| Size | about 8.1 KB IMEM (size probe, FACT) | not measured | not measured |
| Risk | licence notice (MIT); depends on the MRET fix; critical sections mask all interrupts | IMEM/DMEM split and 32 KB; largest effort | everything must be proven by us; no ecosystem value |

Recommendation (INFERENCE): FreeRTOS on hart 0 first, after leads 1 and 2 are decided. Zephyr only when IMEM is readable by loads or larger. An own kernel only as a teaching item.
A possible Zephyr route without RTL change, not tried: `CONFIG_XIP=n` with one image at address 0 loaded in both IMEM and DMEM (`DMEM_INIT_HEX`, `docs/MEMORY_MAP.md` section 3); everything then shares 32 KB.

## 5. Leads for Phase 1

| # | Lead | Evidence | Verified? / how to prove |
|---|---|---|---|
| 1 | **`npu.wait` blocks interrupts and can hang the hart for good.** It stalls in ID, EX gets bubbles, `irq_window` stays 0. If DONE was already cleared (by another task or an ISR), no timer tick can rescue the hart | `cpu_core_pipeline.v:364,430,621` | **Verified, SIM.** Interrupt held 1,482 cycles during an 8 x 64-word DMA. With DONE consumed: PC frozen from cycle 4,000 to the 22,000 limit with timer pending, MIE = 1, MTIE = 1. Decide: interruptible wait, or ban the instruction under a kernel |
| 2 | **MRET with MIE = 1 and an interrupt pending loses the interrupt**: PC goes to mepc, not mtvec; MIE is cleared, mepc and mcause are overwritten | `csr.v:101,109,133` | **Verified, SIM**: handler ran 0 times, MIE read 0 afterwards. Not hit by FreeRTOS or the SDK path (MIE = 0 at MRET); hit by kernels with nesting |
| 3 | The MRET-squash fix, which every kernel needs, is not guarded in CI, and `crt0.S:131-134` pads MRET, so the other SDK tests cannot see a regression | `run_all_tests.sh:66`, `run_all.sh:129-137` | Verified by reading. Prove: revert a090c93 locally, run `--quick`, see it pass |
| 4 | DMA/NPU/VMM register sequences are not protected: a preempting task can overwrite SRC/DST between writes (silent wrong copy) or clear DONE of the other job | `dma.c:18-32`, `nrv_hw.c:24-34` | Not run. Prove: two contexts, timer ISR calls `nrv_dma_copy()` during `nrv_dma_copy()` |
| 5 | False timeouts: `npu_wait_done()` tests the clock after the status, so a task preempted for more than 4 ms there returns an error for a finished job. (libnrv counts polls instead of time, so it is not affected this way) | `npu.c:29-37`, `dma.c:28-31` | Not run. Prove: ISR that delays 110,000 cycles inside the loop |
| 6 | One external handler slot: `nrv_uart_rx_irq_enable()` replaces an NPU/DMA handler; `uart_rx_isr` never clears those sources, so an enabled NPU/DMA source gives an endless interrupt loop | `trap.c:14,21`, `uart.c:56-66,107` | Not run. Prove: enable UART ring + DMA interrupt, start one DMA |
| 7 | Timer slave shares one address mux: a read in the same cycle as a write returns the wrong register | `axi4_timer_slave.v:216` | **Verified** on the slave alone (MTIME_LO read returned MTIMECMP_LO). Needs two bus masters, so only with hart 1 active; not shown on the SoC |
| 8 | Offsets 0x10-0xFF alias the timer registers. Stock kernels address `mtimecmp + 8 * hartid`; hart 1 would overwrite **mtime** | `axi4_timer_slave.v:212-216`, `timer.v:62` | **Verified** on the slave alone: write to 0x8000_2010 changed mtime |
| 9 | PMP and other missing CSRs are accepted silently, so a kernel configured for memory protection would run unprotected without an error | `csr.v:158,182` | Verified by reading only. Prove: write/read `pmpcfg0` |
| 10 | ebreak looks like ecall: under FreeRTOS an `ebreak` assertion becomes a silent yield | `control_unit.v:202` | Verified by reading only |
| 11 | Hart 0 has the lowest bus priority on both arbiter levels, although the comment says "fair round-robin". DMA bursts, or hart 1, can stretch trap entry | `axi4_arbiter.v:203-208,293-294` against the comment above `u_cpu_arbiter` in `soc_top_pipeline.v` | Priority verified by reading; effect on latency not measured (plan item 3) |
| 12 | UART RX FIFO is 8 bytes = 0.69 ms at 115,200 baud; DHT11 reads (up to 7.5 ms, interrupts off) or a long `npu.wait` lose characters | `uart.v:34`, `dht11.c:41-54` | Calculated, not run |

Contradictions with documents: `nrv_csr.h` header says mhartid, misa, mcycle and minstret read 0 (`csr.v:176-181` implements them); `docs/ARCHITECTURE_DIAGRAM.md:550` gives UART a TX_EMPTY interrupt (`uart.v:72`: RX only);
`docs/ARCHITECTURE_REFERENCE.md:106` wires the UART straight to hart 0 (it goes through the PLIC-lite to both harts).
