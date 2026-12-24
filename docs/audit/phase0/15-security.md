# Phase 0, reviewer 15: security and reliability

Tree: `audit/full-review` at b94bd60. FACT = seen in code or in a run; CLAIM = only a document says so; INFERENCE = my conclusion.
"SIM" = my directed tests on `soc_top_pipeline` with Icarus, sources in `/tmp/p0/15/sim` (`run.sh`, `t_*.S`, `tb.v`); not in the
repository. Nothing here was measured on a board or on silicon.

## 1. What exists

### Privilege, protection, fault behaviour (own SoC)

| Topic | State | Evidence |
|---|---|---|
| Privilege modes | Machine mode only. CSRs: mstatus (MIE, MPIE), mie, mtvec, mscratch, mepc, mcause, mip, misa, counters, mhartid. No mtval, no PMP, no debug CSRs | FACT `rtl/csr.v:150-190` |
| Access to a missing CSR | No trap: reads give 0, writes are dropped (pmpcfg0, pmpaddr0, mtval, 0x7B0, write to mhartid) | FACT SIM t_exc |
| Illegal instruction | Traps (cause 2) for unknown major opcode or 16-bit encoding only. Bad funct7 on OP runs as ADD; SRET is a NOP | FACT `rtl/control_unit.v:235-245`, SIM t_exc; documented `docs/RTL_FIXES.md:91` |
| EBREAK | Traps with cause 11 (ecall), not 3 | FACT `rtl/control_unit.v:200-203`, SIM t_exc |
| Misaligned load/store | No trap. LW/SW use the aligned word, LH ignores address bit 0: wrong data, silently | FACT `rtl/cpu_core_pipeline.v` (mem_wstrb, load_half), SIM t_exc; documented `sdk/README.md:248` |
| Misaligned jump | No trap; PC keeps bit 1 set and the aligned word runs | FACT SIM t_jump |
| Bus error (DECERR) | Interconnect answers DECERR; both caches and the DMA ignore RRESP/BRESP; load returns 0, store vanishes. All real slaves always answer OKAY | FACT `rtl/axi4_interconnect.v:213-240`, RRESP is only a port in `rtl/l1_dcache.v:104`, SIM t_exc |
| Jump outside IMEM | No fault. IMEM decodes only address bits 14:2, so 0x4000_0000 runs IMEM word 0 (a silent reboot) | FACT `rtl/imem.v:50`, SIM t_jump |
| Trap before mtvec is set | mtvec resets to 0 = reset vector, so an early trap is a restart loop | FACT `rtl/csr.v:127`; loop itself INFERENCE |
| Stack overflow | `__stack_limit` is defined and used nowhere; no guard, no stack protector; stack runs into heap, .bss | FACT `sdk/ld/neuralrv.ld:102-103`, grep |
| Unhandled trap | SDK prints mcause/mepc on UART and spins for ever, no reset | FACT `sdk/startup/trap.c` |
| Watchdog | Does not exist (RTL, SDK, LiteX target) | FACT grep |
| ECC / parity / scrubbing | Does not exist; the only integrity check is CRC32 in the UART loader | FACT grep |
| Reset | KEY0 AND PLL lock, asynchronous assert, 3-flop synchronous release. No software reset, no reset-cause register, no brown-out logic. DMEM keeps its contents over KEY0 | FACT `rtl/fpga_top_pipeline.v`, `rtl/rst_sync.v`, `rtl/data_mem.v:84-125` |

### Who can reach what (own SoC)

```
hart 0 --+                                        +-- DMEM (all of it, aliased every 32 KB)
hart 1 --+--> cpu arbiter --+                     +-- GPIO UART TIMER NPU SEG7 PMU
DMA ------------------------+--> main arbiter --> +-- DMA configuration port (also from the DMA)
USB stub (read only) -------+   no filter at all  +-- SDRAM window, stubs, else DECERR
IMEM: private per hart, read only, not reachable from the bus
```
* FACT: no master is restricted, AxPROT is a constant (`rtl/soc_top_pipeline.v`, "drive constants into the interconnect").
* FACT (SIM t_h1dma): hart 1 used the DMA to overwrite a DMEM word owned by hart 0 and to write GPIO OUT.
* FACT: one DMA, one `dma_irq`, one mtimecmp and one interrupt line are shared by both harts, without lock or owner
  (`soc_top_pipeline.v:291-294`: simultaneous `npu.start` from both harts drops hart 1's request).
* FACT: hart 0 can halt hart 1 through PMU.CLK_EN.b3; nothing can halt or reset hart 0. The SDK parks hart 1 at boot.
* LiteX target: `NrvDMA` reader and writer are plain bus masters without address limits (FACT `litex/nrv_soc.py:138-151`).

### Load and debug paths
* No JTAG debug module in the own SoC (FACT). JTAG = FPGA configuration only (`sdk/tools/flash_jtag.py`), volatile .sof.
* UART loader `sw/bootloader/boot_main.c`: v2 (window check + CRC32), v1 (no check). No authentication, no receive timeout. Not in
  the default image; it runs only if built as the application. Loaded code cannot run (IMEM not writable), documented.
* LiteX target: BIOS serial boot is the normal load path (`litex/README.md` section 0); unauthenticated upstream behaviour, not checked.

### Supply chain

| Item | State | Evidence |
|---|---|---|
| CI | Triggers push / pull_request / dispatch, no `pull_request_target`, no secrets used. No `permissions:` block, so the token scope depends on the repository setting (not visible here). Actions pinned by major tag, not hash. apt and pip unpinned | FACT `.github/workflows/ci.yml:3-8, 19-36, 66` |
| Tiny Tapeout workflows | Under `asic/tt_submission/.github/`, so GitHub does not run them in this repository. Third-party actions by movable ref `@ttsky27a`, `@v2.6`; `viewer` has `pages: write` and `id-token: write` | FACT `gds.yaml:12-47`, `test.yaml:35` |
| Python packages | `numpy>=1.24`, `onnx>=1.15`, `onnxruntime>=1.17`, torch not listed; no lock file, no hashes. cocotb pinned 2.1.0 | FACT `requirements.txt`, `asic/*/test/requirements.txt` |
| CWRU data | Pinned commit (warning only), but SHA256SUMS checked under `set -e` | FACT `models/vibration/download_cwru.sh` |
| Speech Commands | Plain http, no checksum; one script checks size >= 98 %, the other checks nothing | FACT `models/kws_dscnn/run_kws_pc.py:37,108`, `train.py:30,75-77` |
| LiteX setup | README runs `litex_setup.py` from the `master` branch, unpinned | FACT `litex/README.md:40-41` |
| Pickle | 19 tracked `.qgraph.pkl`, loaded with `pickle.load`. I read the opcodes without loading: only numpy and `nrvc.quantize.QGraph` globals. 66 tracked `.pt` files: only torch tensor globals; loaded with `weights_only=True` | FACT `compiler/nrvc/api.py:98`, `regen.py:17`, `models/flagship_study/train_variants.py:44,67` |
| Secrets in tree / history | No keys, tokens or e-mail addresses found by pattern search in the tree; file names of all 17 local commits checked | FACT; gitleaks/trufflehog not installed |
| Personal data | One Windows user-profile path in `models/kws_dscnn/pretrained/results.json:11`; container paths (`/home/claude/...`) in `asic/results/*/resolved_config.json`, `tools/energy/examples/*.log` | FACT |
| Git identity | Local commits use a placeholder `.invalid` address; history starts at an "import" commit, so the history on GitHub is NOT covered by this check | FACT |

## 2. Interfaces and contracts to other domains

| Contract | Owner | Duplicated in / risk |
|---|---|---|
| Address map, DECERR region | `scripts/gen_axi4_interconnect.py` SLAVES | `docs/MEMORY_MAP.md`, `sdk/soc/neuralrv.json`, bootloader windows `boot_main.c` |
| Cacheable = address bit 31 clear | `rtl/l1_dcache.v:125` | USB registers at 0x6000_0000 are therefore cached (stub block) |
| DMA rule LENGTH == CONFIG.BURST, memory targets only | software only; the RTL does not check it | `MEMORY_MAP.md`, `neuralrv_regs.h`; breaking it hangs the SoC (lead 1) |
| Trap ABI (mcause, mepc, regs) | `sdk/startup/crt0.S`, `trap.c` | copies in the Arduino core, checked by the `sync` suite |
| Boot protocol v2/v1 | `boot_main.c`, `tools/flash_uart.py` | second copy in `arduino/.../tools/` (identical today, not in the `sync` suite) |
| Licence statement | `LICENSE`, `NOTICE` | see lead 9 |

## 3. Build and test commands

| Command | Checks in this domain | Tools | run_all | CI |
|---|---|---|---|---|
| `sdk/sim/run_all.sh` (`hw_selftest`) | illegal word 0x00000000 gives cause 2 and exact mepc | riscv gcc, verilator/iverilog | yes | yes |
| `scripts/run_regression.sh` (T8) | load from 0x7000_0000 returns 0 and does not hang | iverilog, gcc | yes | yes |
| `sim/tb_axi4_dma_regs.v` | DMA registers | iverilog | yes | yes |
| `irq_stress` in `sdk/sim/run_all.sh` | instruction behind MRET | as above | yes | yes (branch content) |
| `sh models/vibration/download_cwru.sh` | data checksums | git, network | no | no |

No test covers: EBREAK, misaligned access, bad funct codes, missing CSRs, DMA errors, DMA into peripherals, stack overflow, the
bootloader's reject paths. No secret scan, licence scan or dependency audit exists.

## 4. What does not exist
User mode, PMP, IOPMP or any bus firewall; watchdog; bus timeout; software reset and reset cause; brown-out handling; ECC/parity;
stack guard; debug module; authenticated boot; threat model or `SECURITY.md`; SBOM, lock file, action pinning by hash; per-file SPDX
headers (only the two `test.py` files have one).

## 5. Leads for Phase 1

1. **One wrong DMA setting locks the whole SoC until KEY0.** (a) LENGTH=2 with CONFIG=4: the DMA stops reading, the shared read
   channel stays busy, the next load never ends (`rtl/axi4_dma.v`, M_WAIT_READ `reads_left == 1`; `rtl/axi4_arbiter.v:301-317`).
   (b) A 4-word DMA write to GPIO, UART or PMU hangs the write channel: these slaves take single beats (`rtl/axi4_gpio_slave.v:99`).
   Verified SIM t_dmahang, t_b_gpio, t_b_uart, t_b_pmu; timer interrupt pending in (a) and not taken. MEMORY_MAP states the
   LENGTH rule, not the result; I found no text on (b). Next: check in RTL, bus timeout, watchdog.
2. **`npu.wait` without a finished DMA blocks the hart, interrupts included** (`rtl/cpu_core_pipeline.v:364` with `irq_window`, line
   621). Verified SIM t_wait: timer interrupt enabled and pending, no trap in 20,000 cycles.
3. **Interrupt in the same cycle as MRET when MIE = 1 is lost and interrupts stay off.** `trap_target` prefers mepc while the CSR
   update does the trap entry (`rtl/csr.v:107-109,131-148`). Verified SIM t_m5, t_m18, on the tree that has the MRET fix. The
   shipped SDK handler keeps MIE = 0, so it is not hit today; nested handlers or an RTOS port can hit it.
4. **UART loader reports "verified" without reading memory back.** CRC runs over the received byte, not the stored one
   (`sw/bootloader/boot_main.c:85-92`), and the host default address 0x4000_0000 is SDRAM, which is not connected on the board
   (`docs/MEMORY_MAP.md`, S7). Verified by reading only. Prove: load to 0x4000_0000 in simulation, then read back.
5. **DMA cannot report or abort.** Unmapped source or target gives DONE with no error flag (`m_err_pulse` is never set,
   `rtl/axi4_dma.v:159,212`; SIM t_dma; documented). SOFT_RESET is ignored while BUSY (`rtl/axi4_dma.v:239`; SIM t_srst; not documented).
6. **EBREAK reported as ecall** (`rtl/control_unit.v:202`), so `__builtin_trap`/`abort` paths print "(ecall)". Verified SIM t_exc.
7. **Archive handling in `models/kws_dscnn/train.py:75-77`:** http, no checksum, `extractall` without a filter. `run_kws_pc.py:111-113`
   uses the `data` filter when available and falls back silently. `run_kws_pc.py:224` calls `torch.load` without `weights_only`; the
   recorded training run used torch 2.5.1 (`results.json:6`), where, as far as I know, the default is the unsafe one (own local file, low risk).
8. **CI hardening:** add `permissions: contents: read`, pin actions by hash, pin apt/pip versions. Not verified: repository settings.
9. **NOTICE is incomplete.** It says LiteX is "not redistributed", but `litex/sw/*/linker.ld` (4 files) is the LiteX demo linker
   script (`nrv_bench` differs from upstream in 2 lines, compared with a local LiteX clone; BSD-2 asks for the notice), and LiteX-generated headers are in
   `sdk/targets/litex/boards/*/generated/`. It says CWRU and Speech Commands data are not redistributed, but derived samples are
   tracked (`models/vibration/testvec/cwru_noisy64.npz`, `models/kws_dscnn/pretrained/*_testvec*.npz`). It says the Tiny Tapeout
   workflows keep their notices; the three files carry none. CWRU redistribution terms: not checked.
10. **Two different author surnames:** `NOTICE:2` against `docs/history/IEEE_Case_Study_DRAFT_Edge_AI_Quantized_GEMM.md:3` and
    `docs/history/legacy/IEEE_Case_Study_Paper.html:229`. The owner must say which is right before a release or a paper.
11. **Private path** in `models/kws_dscnn/pretrained/results.json:11`; remove it, and scan the real GitHub history, not this import.
12. **Stack overflow is silent** (`sdk/ld/neuralrv.ld:102-103`; default 4 KB). Not run. Prove with a deep recursion test on the RTL.
