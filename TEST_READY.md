> **Superseded (19 Dec 2026):** the current test entry point is `./run_all_tests.sh`
> and the latest results are in `TESTING.md`. This file describes the older
> requirement-driven suite (`tools/verify_requirements.py`) and is kept for history.

# Test Ready: riscv_soc Requirement-Driven Verification Suite

> **Dec 2026:** the primary, tool-independent regression is now
> `scripts/run_regression.sh` (Icarus + Verilator + RISC-V GCC; self-checking
> unit and SoC tests). `tools/verify_requirements.py` Tier 2 falls back to
> Icarus when ModelSim/Questa `vlog` is not installed.

## Overview
This document certifies the establishment of the automated, requirement-driven verification suite for the **NeuralRV / riscv_soc** dual-core RV32IM SoC project. The test runner is implemented as a standalone, zero-dependency Python script at `tools/verify_requirements.py`.

The verification runner enforces the architectural contracts and acceptance criteria defined in `ORIGINAL_REQUEST.md`, `PROJECT.md`, and `TEST_INFRA.md`.

---

## Verification Runner CLI Specification

The test suite is invoked via standard Python 3.12:

```bash
# Run all verification tiers (Tiers 1 to 4)
python tools/verify_requirements.py

# Run specific tiers (e.g., Milestone 1 verification: Tiers 1 and 2)
python tools/verify_requirements.py --tier 1,2

# Run single tier with full diagnostic traces
python tools/verify_requirements.py --tier 2 --verbose

# Run with machine-readable JSON output (for automated gates / CI)
python tools/verify_requirements.py --tier 1,2 --json

# Explicitly specify project root path if running from an external directory
python tools/verify_requirements.py --project-root "c:/recent project/recent project/Pipeline/riscv_soc"
```

### CLI Arguments
| Argument | Description | Default |
|---|---|---|
| `--tier <list>` | Comma-separated list of tiers to run (`1`, `2`, `3`, `4`, `1,2`, or `all`) | `all` |
| `--verbose`, `-v` | Emit full diagnostic outputs, compiler logs, and inspection details | `False` |
| `--json` | Output pure JSON test report to stdout for automated gating | `False` |
| `--project-root <path>` | Path to repository root containing `rtl/` and `sw/` | Auto-detected from script path |
| `-h`, `--help` | Show CLI help manual and tier reference | N/A |

### Exit Code Policy
- `0`: All executed test cases passed with status `PASS`.
- `1`: One or more test cases resulted in `FAIL`.
- `2`: Invalid CLI configuration, missing root directory, or syntax error.

---

## 4-Tier Verification Architecture

```
                    ┌────────────────────────────────────────────────────────┐
                    │            tools/verify_requirements.py                │
                    └────────────────────────────────────────────────────────┘
                                                 │
         ┌───────────────────┬───────────────────┴───────────────────┬───────────────────┐
         ▼                   ▼                                       ▼                   ▼
    ┌─────────┐         ┌─────────┐                             ┌─────────┐         ┌─────────┐
    │ Tier 1  │         │ Tier 2  │                             │ Tier 3  │         │ Tier 4  │
    │ Archive │         │ Build & │                             │ Git &   │         │ Quality │
    │ & Sanit │         │ Compile │                             │ Sync    │         │ & Docs  │
    └─────────┘         └─────────┘                             └─────────┘         └─────────┘
         │                   │                                       │                   │
         ├─ archive/ layout  ├─ Questa/ModelSim vlog                 ├─ main branch      ├─ Professional
         │  (rtl,sim,scripts)│  (39 active modules)                  │  presence         │  English on main
         ├─ Active 39 RTL    │                                       ├─ local-study      ├─ Desi Hinglish
         │  inventory        └─ sw payload build                     │  presence         │  deep study on
         └─ .gitignore          (make -B -C sw all                   ├─ Working tree     │  local-study
            bloat rules          or riscv-none-elf-gcc)              │  cleanliness      │  branch
                                                                     └─ origin/main..main│
                                                                        push sync        └─ Comment density
```

### Tier 1: Archive Directory & Repository Sanitation Verification
- **T1.1_ARCHIVE_DIRS**:
  - Validates `archive/` root directory exists.
  - Validates `archive/rtl/`, `archive/sim/`, and `archive/scripts/` exist and are non-empty.
  - Verifies obsolete RTL files, legacy simulation testbenches, and root fix scripts are securely relocated.
- **T1.2_ACTIVE_RTL_39**:
  - Enforces the strict contract of **exactly 39 active modules** in `rtl/`:
    `alu.v`, `axi4_arbiter.v`, `axi4_dma.v`, `axi4_dmem_slave.v`, `axi4_gpio_slave.v`, `axi4_imem_slave.v`, `axi4_interconnect.v`, `axi4_npu_slave.v`, `axi4_sdram_bridge.v`, `axi4_seg7_slave.v`, `axi4_timer_slave.v`, `axi4_uart_slave.v`, `branch_predictor.v`, `control_unit.v`, `cpu_core_pipeline.v`, `csr.v`, `data_mem.v`, `eth_mac_controller.v`, `fpga_top_pipeline.v`, `gpio.v`, `imem.v`, `imm_gen.v`, `l1_dcache.v`, `l1_icache.v`, `l2_cache_mesi.v`, `mipi_csi2_rx.v`, `mul_div_unit.v`, `npu_local_ram.v`, `npu_systolic_array.v`, `reg_file.v`, `rst_sync.v`, `sd_mmc_controller.v`, `sdram_controller.v`, `seg7_driver.v`, `soc_top_pipeline.v`, `spi_qspi_controller.v`, `timer.v`, `uart.v`, `usb_controller.v`.
  - Flags missing active files and detects any unarchived or obsolete modules lingering in `rtl/`.
- **T1.3_GITIGNORE_BLOAT**:
  - Enforces repository bloat protection in `.gitignore`.
  - Checks for ignore patterns: `gcc.zip`, `gcc-toolchain/`, `temp_vexriscv/`, `.agents/`, `*.vcd`.
  - Actively executes `git check-ignore` against sample simulated paths to verify git engine enforcement.

### Tier 2: Compilation & Build Verification
- **T2.1_VLOG_RTL**:
  - Automatically identifies host HDL compiler (`C:\intelFPGA\18.1\modelsim_ase\win32aloem\vlog.exe` or `C:\altera_lite\24.1std\questa_fse\win64\vlog.exe`).
  - Creates/ensures `rtl/work` compilation library.
  - Compiles all 39 active RTL modules in a single elaboration pass.
  - Asserts exit code == 0, Errors == 0, and extracts top-level module (`fpga_top_pipeline`).
- **T2.2_SW_PAYLOAD_BUILD**:
  - Builds bare-metal RISC-V firmware payload.
  - Primary path: invokes `make -B -C sw all` using host `make.exe`.
  - Fallback path: directly invokes `riscv-none-elf-gcc` with `-march=rv32im_zicsr -mabi=ilp32 -mcmodel=medany -O2 -nostartfiles -T link.ld` and runs `riscv-none-elf-objcopy`.
  - Verifies creation and non-zero byte size of `bootloader.elf`, `bootloader.hex`, `payload.elf`, `payload.bin`, and `payload.hex`.

### Tier 3: Git Branch & Push Status Verification
- **T3.1_GIT_BRANCHES**:
  - Inspects local and remote git branches (`git branch -a`).
  - Confirms existence of required branches: `main` (clean professional release) and `local-study` (educational Hinglish).
- **T3.2_GIT_STATUS**:
  - Evaluates working tree cleanliness (`git status --porcelain`).
  - Detects uncommitted modifications, staged items, and untracked artifacts.
- **T3.3_REMOTE_PUSH_SYNC**:
  - Evaluates synchronization between local `main` and remote `origin/main`.
  - Executes `git log origin/main..main --oneline`.
  - Confirms 0 pending unpushed commits when fully pushed to GitHub.

### Tier 4: Documentation Quality Verification
- **T4.1_MAIN_ENGLISH_DOCS**:
  - Inspects sampled core RTL modules (`cpu_core_pipeline.v`, `axi4_interconnect.v`, `npu_systolic_array.v`, `fpga_top_pipeline.v`) and C software files (`main.c`, `soc.h`, `uart.c`, `npu_driver.c`) on branch `main`.
  - Verifies presence of architectural and interface docstrings (`module`, `architecture`, `description`, `parameter`, `inputs`, `outputs`, `interface`).
  - Computes comment density ratio (target >= 10%).
  - Enforces zero colloquial or non-English slang on `main`.
- **T4.2_LOCAL_STUDY_HINGLISH**:
  - Inspects sampled modules on branch `local-study` non-destructively via `git show local-study:<path>`.
  - Asserts presence of deep Desi Hinglish block annotations (`bhai`, `karta`, `hai`, `yeh`, `kaise`, `karega`, `samjho`, `kyun`, `isko`, `dhyan`, `dekho`, `yahan`, `sabse`, etc.).
  - Enforces educational depth with minimum threshold of 10 Hinglish architectural explanation markers per sampled file.

---

## Test Execution Matrix & Baseline

Baseline evaluation performed during initial deployment:

| Test ID | Tier | Target Milestone | Current Status | Baseline Result Summary |
|---|:---:|:---:|:---:|---|
| `T1.1_ARCHIVE_DIRS` | 1 | M1 | FAIL (Gated) | `archive/` directory structure awaiting Worker M1 creation |
| `T1.2_ACTIVE_RTL_39` | 1 | M1 | FAIL (Gated) | Found 44 files in `rtl/`; 5 obsolete files awaiting move to `archive/rtl/` |
| `T1.3_GITIGNORE_BLOAT`| 1 | M1 | FAIL (Gated) | `.gitignore` bloat protection rules awaiting Worker M1 addition |
| `T2.1_VLOG_RTL` | 2 | M1 | **PASS** | 39 active modules compile with **0 errors, 0 warnings** in 0.28s |
| `T2.2_SW_PAYLOAD_BUILD`| 2 | M1 | **PASS** | `payload.bin` (4540B) and `payload.hex` (13938B) build cleanly via `make -B -C sw all` in 1.03s |
| `T3.1_GIT_BRANCHES` | 3 | M3 | FAIL (Gated) | Branch `local-study` scheduled for creation in M3 |
| `T3.2_GIT_STATUS` | 3 | M1-M3 | FAIL (Gated) | 61 uncommitted/untracked files awaiting milestone commits |
| `T3.3_REMOTE_PUSH_SYNC`| 3 | M2 | FAIL (Gated) | 22 unpushed commits on `main`; push to GitHub scheduled in M2 |
| `T4.1_MAIN_ENGLISH_DOCS`| 4 | M2 | FAIL (Gated) | 4/8 sample files require doc enhancements in M2 |
| `T4.2_LOCAL_STUDY_HINGLISH`| 4 | M3 | FAIL (Gated) | `local-study` annotations scheduled for M3 |

---

## Verification Gate Guidance for Implementing Agents

Implementing workers should execute the runner after completing their milestones:

1. **Worker M1 (Codebase Cleanup & Archiving)**:
   - Target: `python tools/verify_requirements.py --tier 1,2`
   - Gate Requirement: All Tier 1 and Tier 2 tests must pass (`0 failures`).
2. **Worker M2 (Professional GitHub Release on main)**:
   - Target: `python tools/verify_requirements.py --tier 1,2,3,4`
   - Gate Requirement: `T3.3_REMOTE_PUSH_SYNC` and `T4.1_MAIN_ENGLISH_DOCS` must pass.
3. **Worker M3 (Educational Desi Hinglish on local-study)**:
   - Target: `python tools/verify_requirements.py --tier all`
   - Gate Requirement: `T3.1_GIT_BRANCHES` and `T4.2_LOCAL_STUDY_HINGLISH` must pass.
