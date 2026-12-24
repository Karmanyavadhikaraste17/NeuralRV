# 03 Memory system: Phase 0 map

Scope: `rtl/l1_*cache.v`, `data_mem.v`, `imem.v`, `axi4_{imem,dmem}_slave.v`, `axi4_arbiter.v`, `axi4_interconnect.v` + generator,
`axi4_dma.v`, `axi4_sdram_bridge.v`, `npu_v2/nrv_axi4_to_axil.v`. Tree: branch audit/full-review.
FACT = read in code or seen in a run. SIM = own directed test: full `soc_top_pipeline` RTL (legacy NPU build), Icarus 12, hand-written
assembly in `/tmp/p0/03` (`tb.v`, `mk.sh`, `*.S`; temporary, copy them before the machine is cleared). CLAIM = document only. INFERENCE = my reasoning.
Nothing here was seen on a board.

## 1. What exists

```
hart0 I$ --AXI rd-- u_imem0 (32 KB, private)     hart1 I$ --AXI rd-- u_imem1 (32 KB, private, same image)
hart0 D$ --M0-+                                  (instruction side never touches the shared bus)
hart1 D$ --M1-+- u_cpu_arbiter --M0-+
                          DMA --M1--+- u_main_arbiter -- axi4_interconnect -- 15 slaves + DECERR
                          USB --M3--+                     S0 = DMEM 32 KB, S7 = SDRAM bridge, rest = registers
```

| Item | FACT | Where |
|---|---|---|
| L1 I$ | 2 ways x 16 sets x 16 B = 512 B, LRU bit per set, read only, 4-beat INCR refill, hits only in IDLE | `rtl/l1_icache.v:36-38,131-137` |
| L1 D$ | Same geometry. Write-through, no write-allocate, no write buffer: a store stalls the core until B | `rtl/l1_dcache.v:233-235,284-295,381-385` |
| Uncached | Only `addr[31]=1`. S0, S6 (USB registers), S7 and unmapped low addresses are cached | `rtl/l1_dcache.v:125` |
| Cache maintenance | None. `flush` inputs exist but are tied to 0; FENCE and FENCE.I are no-ops | `rtl/cpu_core_pipeline.v:182,716`; `rtl/control_unit.v:234-235` |
| IMEM | Private ROM per hart, fetch only, address modulo 32 KB, always OKAY. Code cannot run from DMEM | `rtl/imem.v:50`; `rtl/axi4_imem_slave.v:83-88` |
| DMEM | 32 KB, one port, byte strobes, repeats through 1 GB. Reads take 2 cycles per beat, writes 1 | `rtl/axi4_dmem_slave.v:92-97,178-215`; `rtl/data_mem.v:110` |
| Arbiter | Fixed priority M3 > M2 > M1 > M0; read and write arbitrated separately; owner locked only after AxREADY | `rtl/axi4_arbiter.v:204-224,294-311` |
| Interconnect | Demux, 1 read + 1 write in flight, real DECERR responder. Generator output equals the committed file (diff run) | `scripts/gen_axi4_interconnect.py:122-193` |
| DMA | One channel, store-and-forward: reads a whole row (<= 255 words) into a FIFO, then writes it; row strides | `rtl/axi4_dma.v:326-490` |
| SDRAM | Bridge + controller, no pins connected | `rtl/soc_top_pipeline.v:886-893` |
| AXI4 to AXI4-Lite | Only for NPU v2: splits bursts, ORs write responses, WRAP treated as INCR. A second bridge exists only in `docs/history/archive` | `rtl/npu_v2/nrv_axi4_to_axil.v` |

**Aliasing and .rodata.** Data loads from `0x0000_xxxx` go to DMEM, never to IMEM. Two methods exist: `sim/fw/link_sim.ld` relies on DMEM being
preloaded with the firmware image; `sdk/ld/neuralrv.ld` links .rodata/.data into DMEM and startup code writes them (`sdk/tools/nrv_image.py`).
The D$ tags all 24 upper bits (`l1_dcache.v:101-105`), so two aliases of one DMEM word can be cached twice and disagree (INFERENCE).

**Ordering.** One hart: in order, blocking, each store waits for its response, so loads, stores and MMIO keep program order and a no-op FENCE is
enough (INFERENCE from `cpu_done`). Between harts, or with the DMA, FENCE has no effect.

**Coherence: does not exist.** SIM: `d.S`, a cached DMA destination read after DONE + FENCE + FENCE.I gives the old value; after three
conflicting loads it gives the new one. SIM: `i.S`, hart 0 polling a DMEM flag did not see hart 1's store in 60,000 cycles. No uncached view
of DMEM exists. Software copes by: parking hart 1 (`sdk/startup/crt0.S`), a warning in `sdk/include/nrv_dma.h:11-14` (no helper function), and libnrv
using DMA only from DMEM into the array (`sw/nrv/nrv_hw.c:18-36`), which is safe with write-through.

**AXI subset**

| Feature | State |
|---|---|
| Bursts | INCR: DMEM, IMEM, NPU, bridge. FIXED: NPU and bridge only; DMEM ignores AxBURST. WRAP: none. Register slaves: one beat, AxLEN ignored |
| IDs / outstanding | IDs echoed but not needed; one read and one write for the whole system |
| Strobes | DMEM, GPIO, UART, timer, 7-seg, PMU yes; legacy NPU and DMA registers no |
| Error responses | Only the interconnect makes DECERR; no slave returns SLVERR (the NPU v2 bridge passes responses on) |
| Bus errors at the CPU | Not seen. RRESP/BRESP are unused in both caches, DMA and USB (`l1_dcache.v:84,104`, `l1_icache.v:75`, `axi4_dma.v:93,105`). Load returns 0, store vanishes, no trap; DMA error bits never set |
| Burst rules | DMA does not check the 4 KB boundary (AXI4 A3.4.1), nor alignment, nor LENGTH = burst length |

**Latency (SIM `l.S`, two `rdcycle` around one missing load):** 21 cycles idle, 513 while a 255-word DMA row is read.
**Starvation:** none found. Every master has at least one idle cycle between transactions (INFERENCE, not proven).

## 2. Interfaces and contracts

| Contract | Owner | Copies that can drift |
|---|---|---|
| Address map | `SLAVES` in `scripts/gen_axi4_interconnect.py` | header of `soc_top_pipeline.v`, `docs/MEMORY_MAP.md`, `sdk/soc/neuralrv.json`, `sw/hal/soc.h`, linker scripts, `ARCHITECTURE_REFERENCE.md`. No test compares them; suite `sync` checks only `gen_regs.py` output and header copies |
| DMA registers | `rtl/axi4_dma.v:243-254` | `sdk/soc/neuralrv.json`, `sw/hal/soc.h`, MEMORY_MAP. Rule "CONFIG[7:0] = LENGTH, 1..255" is enforced by software only |
| Custom instruction `npu.start/wait` | core MEM stage to `ctrl_start_override` (`cpu_core_pipeline.v:881-885`) | `sdk/include/nrv_dma.h`. Both harts share one DMA; a start while busy is lost silently (`axi4_dma.v:402`) |
| D$ to core | `cpu_addr_next` must equal the next `cpu_addr` (`cpu_core_pipeline.v:720`); `cpu_done` lasts one cycle | none; no assertion |
| DMEM image | `DMEM_INIT_HEX` (word file) or `.lane0..3` with `NEURALRV_QUARTUS_BRAM` | `scripts/elf2hex.py`, `sdk/tools/flash_jtag.py` |

## 3. Build and test commands

| Command | What it checks here | Tools | run_all / CI |
|---|---|---|---|
| `scripts/run_regression.sh --no-soc` | lint, elaboration, `tb_axi4_dma_regs` (1-D, 2-D, custom start, IRQ, ARLEN) against a memory model without random stalls | iverilog, verilator, yosys | yes / yes |
| `scripts/run_regression.sh` | above + `soc_smoke`: T5 DMA copy, T8 one stub **read**, DECERR read and write, T9 64-beat DMA to NPU | + riscv gcc | yes / yes |
| `sdk/sim/run_all.sh` | C programs through caches and bus; 300-word DMA copy, one 8-word DMA with IRQ | verilator | yes / yes (`--quick`) |
| `sim/npu_v2/run_all.sh` | `tb_axi4.v`: AXI4 to AXI4-Lite bridge with the NPU v2 | iverilog | yes / yes |

**Protocol rules checked by an assertion in any test run: none.** `sim/axi4_protocol_checker.sv` is never instantiated. It would check VALID
hold, burst counts and BID, but not payload stability, 4 KB, RID, or "RVALID only after the AR handshake". The `` `ifdef FORMAL `` block in
`axi4_dma.v:492-507` has no `.sby` file or script.

## 4. What does not exist

- Unit tests for either cache, the arbiter, the interconnect, DMEM/IMEM slaves, SDRAM bridge or controller. Random-stall or multi-master tests.
- Cache invalidate instruction or register, uncached DMEM window, LR/SC or AMO, any lock usable between harts through DMEM.
- Bus-error or misaligned-access trap, bus timeout or watchdog, PMP, MMU, ECC or parity.
- Working L2 (`l2_cache_mesi.v` is a stub), usable SDRAM, write buffer, cache hit/miss counters.
- Arbitration fairness or a stated worst-case bus latency (an RTOS needs one).

## 5. Leads for Phase 1 (most serious first)

Each lead marked REPRODUCED was seen by me in simulation on this tree; Phase 1 should repeat it with an independent test.

1. **Arbiter withdraws a request that is waiting for READY; the CPU then hangs for good.** `rtl/axi4_arbiter.v:204-209,294-299` re-selects until
   READY. UART, timer, PMU and USB (USB not run) mark the address as taken one cycle before READY is visible (`axi4_timer_slave.v:129-136,185-194`,
   `axi4_uart_slave.v:115,171`, `axi4_pmu_slave.v:116,232`). If a higher-priority master raises AxVALID in that cycle, the slave stays
   in its "address taken" state (`ar_handled`/`aw_handled`; PMU read: RVALID) and never gives READY again. Breaks AXI4 A3.2.1. REPRODUCED with **one hart + DMA**: timer read and PMU read (4 rows),
   timer write (1 and 4 rows), UART write (4 rows) (`z_tim_rd.S`, `z_pmu_rd.S`, `z_tim_wr.S`, `z_w1.S`, `z_uart_wr.S`); and hart 0 against hart 1 (`s_k9.S`). GPIO passed the same sweep. Not hit: timer
   read with 1 row (60 offsets), and fixed-timing loops (`g1-g3.S`, `h.S`, `h2t.S`, `h2u.S`, `w.S`): it needs one exact cycle, so passing tests prove little. Exposed code: `nrv_dma_copy2d` polls the timer; any ISR that touches timer or UART during a DMA.
   Prove: payload-stability assertion at both arbiter outputs + random timing.
2. **Any store to S8-S12 hangs the core and the shared write channel.** The stubs need AWVALID and WVALID in the same cycle (`l2_cache_mesi.v:119`,
   `sd_mmc_controller.v:119`, `eth_mac_controller.v:118`, `spi_qspi_controller.v:118`, `mipi_csi2_rx.v:119`); the interconnect sends W only after AW
   (`gen_axi4_interconnect.py:201-203`). REPRODUCED for all five (`b9.S`..`bD.S`). Tests only read a stub.
3. **A store or load in MEM is repeated while a divide is in EX.** `mem_txn_started` clears on done although EX/MEM is still held
   (`cpu_core_pipeline.v:156,649,680-687`). REPRODUCED: `sw` to UART then `div` sends 5 bytes instead of 1 (`a.S`); `npu.start` then `div` starts
   the DMA 4 times (`n.S`). RX-FIFO loads should be hit too (not run). With the CPU lead.
4. **`minstret` counts too much** (same cause, `cpu_core_pipeline.v:798-799,819`). REPRODUCED (`m.S`): same sequence reads 13 with ADD, 20 with MUL,
   152 with DIV. Any instruction count taken from it is suspect, e.g. "23 instructions per MAC" (`docs/TESTING.md:110`). `mcycle` is not affected.
5. **DMA SOFT_RESET breaks the register port.** The reset branch skips the B handshake (`axi4_dma.v:188-199,260-265`); the next DMA register write
   hangs. REPRODUCED (`c.S`). Also, reset is ignored while BUSY (`:239`), so it cannot rescue a stuck transfer. The SDK does not use it.
6. **CONFIG > LENGTH leaves a read burst unfinished** (`axi4_dma.v:437-441`): the DMA goes back to idle, every later data read hangs. REPRODUCED (`e.S`).
7. **No coherence and no way to invalidate** (section 1). REPRODUCED. Blocks a dual-hart RTOS and DMA receive buffers. Needs a design note.
8. **USB registers are cached** (`l1_dcache.v:125`, base `0x6000_0000`): a 4-beat refill gets one beat with RLAST, the line is marked valid.
   REPRODUCED: offsets 0x08 and 0x0C read X (`f.S`). The DMA from a single-beat slave has the same early-RLAST problem (not run).
9. **Bus errors are invisible** (section 1): software cannot tell DECERR from data 0. Verified by reading; documented in MEMORY_MAP.
10. **Worst-case load latency under DMA** is 513 cycles in one test; two masters queued ahead would add more. Measure ISR latency with DMA on.
11. **DMA bursts can cross 4 KB** (`nrv_dma_copy` splits only at 255 words). No effect in DMEM (INFERENCE); wraps inside the NPU window. Not run.
12. **Caches have no unit test** and rely on `cpu_addr_next` matching. No bug found; prove with a random load/store test against a memory model.

**Documents that disagree with the code**
- `docs/MEMORY_MAP.md:26` says the L2 stub "completes handshakes"; stub headers say they prevent bus lockup. Writes hang (lead 2).
- `docs/MEMORY_MAP.md` section 3 says `sw/link.ld` declares 64 KB; that file now only includes `sdk/ld/neuralrv.ld`.
- `rtl/soc_top_pipeline.v:561` says "fair round-robin"; the arbiter is fixed priority with hart 1 above hart 0.
- `docs/FEATURE_STATUS.md:29,57` says 14 slaves; there are 15. `sdk/tools/nrv_image.py` says DMEM has no init file; the RTL has `DMEM_INIT_HEX`.
- `docs/ARCHITECTURE_REFERENCE.md` calls `npu_start_pulse` a 1-cycle pulse; it is held while EX/MEM is stalled (lead 3).
