#!/usr/bin/env python3
"""
NeuralRV / riscv_soc Requirements Verification Test Runner
===========================================================
Requirement-driven E2E test verification runner implementing 4 tiers:
  - Tier 1: Archive Directory Verification (archive/ layout, active 39 RTL files, .gitignore bloat exclusions)
  - Tier 2: Compilation & Build Verification (Questa/ModelSim vlog on active RTL, sw payload build)
  - Tier 3: Git Branch & Push Status Verification (main & local-study branches, git status, origin/main sync)
  - Tier 4: Documentation Quality Verification (professional English on main, Desi Hinglish on local-study)

Usage:
  python tools/verify_requirements.py [--tier 1,2,3,4] [--project-root <path>] [--verbose] [--json]
"""

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import time
from dataclasses import dataclass, field
from pathlib import Path
from typing import Dict, List, Optional, Set, Tuple

# ---------------------------------------------------------------------------
# ANSI Terminal Colors
# ---------------------------------------------------------------------------
COLOR_RESET = "\033[0m"
COLOR_GREEN = "\033[92m"
COLOR_RED = "\033[91m"
COLOR_YELLOW = "\033[93m"
COLOR_BLUE = "\033[94m"
COLOR_CYAN = "\033[96m"
COLOR_BOLD = "\033[1m"
COLOR_DIM = "\033[2m"

if os.name == "nt":
    # Enable VT100 colors in Windows console
    try:
        import ctypes
        kernel32 = ctypes.windll.kernel32
        kernel32.SetConsoleMode(kernel32.GetStdHandle(-11), 7)
    except Exception:
        pass


def colorize(text: str, color_code: str) -> str:
    """Wraps text in ANSI color if terminal supports it."""
    if sys.stdout.isatty():
        return f"{color_code}{text}{COLOR_RESET}"
    return text


# ---------------------------------------------------------------------------
# Active Architecture Definitions (Contracts from PROJECT.md & TEST_INFRA.md)
# ---------------------------------------------------------------------------
ACTIVE_RTL_39 = sorted([
    "alu.v",
    "axi4_arbiter.v",
    "axi4_dma.v",
    "axi4_dmem_slave.v",
    "axi4_gpio_slave.v",
    "axi4_imem_slave.v",
    "axi4_interconnect.v",
    "axi4_npu_slave.v",
    "axi4_sdram_bridge.v",
    "axi4_seg7_slave.v",
    "axi4_timer_slave.v",
    "axi4_uart_slave.v",
    "branch_predictor.v",
    "control_unit.v",
    "cpu_core_pipeline.v",
    "csr.v",
    "data_mem.v",
    "eth_mac_controller.v",
    "fpga_top_pipeline.v",
    "gpio.v",
    "imem.v",
    "imm_gen.v",
    "l1_dcache.v",
    "l1_icache.v",
    "l2_cache_mesi.v",
    "mipi_csi2_rx.v",
    "mul_div_unit.v",
    "npu_local_ram.v",
    "npu_systolic_array.v",
    "reg_file.v",
    "rst_sync.v",
    "sd_mmc_controller.v",
    "sdram_controller.v",
    "seg7_driver.v",
    "soc_top_pipeline.v",
    "spi_qspi_controller.v",
    "timer.v",
    "uart.v",
    "usb_controller.v",
])

BLOAT_PATTERNS = [
    "gcc.zip",
    "gcc-toolchain",
    "temp_vexriscv",
    ".agents",
    "*.vcd",
]

SAMPLE_DOC_FILES_VERILOG = [
    "rtl/cpu_core_pipeline.v",
    "rtl/axi4_interconnect.v",
    "rtl/npu_systolic_array.v",
    "rtl/fpga_top_pipeline.v",
]

SAMPLE_DOC_FILES_C = [
    "sw/main.c",
    "sw/hal/soc.h",
    "sw/hal/uart.c",
    "sw/npu_driver.c",
]

# Vocabulary used to detect Desi Hinglish annotations
HINGLISH_KEYWORDS = [
    "bhai", "hai", "karta", "yeh", "ye", "kaise", "karega", "samjho",
    "kyun", "isko", "dhyan", "dekho", "yahan", "sabse", "hota", "rakhta",
    "chalega", "pehle", "baad", "wala", "wali", "nahi", "aayega", "bhejega",
    "padega", "chahiye", "andar", "bahar", "seedha", "shuru", "khatam",
    "humara", "apna", "samajh", "bhi", "matlab", "kaam", "ruk", "liye",
]

PROFESSIONAL_DOC_KEYWORDS = [
    "module", "architecture", "description", "interface", "parameter",
    "inputs", "outputs", "pipeline", "register", "controller", "protocol",
    "signal", "frequency", "clock", "reset", "axi4",
]


# ---------------------------------------------------------------------------
# Test Result Data Structure
# ---------------------------------------------------------------------------
@dataclass
class TestResult:
    test_id: str
    tier: int
    name: str
    status: str  # "PASS", "FAIL", "WARN", "SKIP"
    duration_sec: float
    details: str
    diagnostics: List[str] = field(default_factory=list)

    def to_dict(self) -> dict:
        return {
            "test_id": self.test_id,
            "tier": self.tier,
            "name": self.name,
            "status": self.status,
            "duration_sec": round(self.duration_sec, 3),
            "details": self.details,
            "diagnostics": self.diagnostics,
        }


# ---------------------------------------------------------------------------
# Requirement Verification Runner
# ---------------------------------------------------------------------------
class RequirementsVerifier:
    def __init__(self, project_root: Path, verbose: bool = False, quiet: bool = False):
        self.root = project_root.resolve()
        self.verbose = verbose
        self.quiet = quiet
        self.results: List[TestResult] = []

    def log(self, msg: str, level: str = "INFO"):
        if self.quiet:
            return
        if self.verbose or level in ("ERROR", "WARN"):
            prefix = {
                "INFO": colorize("[INFO]", COLOR_BLUE),
                "WARN": colorize("[WARN]", COLOR_YELLOW),
                "ERROR": colorize("[ERROR]", COLOR_RED),
                "PASS": colorize("[PASS]", COLOR_GREEN),
            }.get(level, f"[{level}]")
            print(f"  {prefix} {msg}")

    # =========================================================================
    # TIER 1: Archive Directory & Repository Sanitation Verification
    # =========================================================================

    def run_tier_1(self):
        if not self.quiet:
            print(colorize("\n=== Tier 1: Archive Directory & Sanitation Verification ===", COLOR_BOLD + COLOR_CYAN))
        self._test_t1_1_archive_structure()
        self._test_t1_2_active_rtl_inventory()
        self._test_t1_3_gitignore_bloat_protection()

    def _test_t1_1_archive_structure(self):
        test_id = "T1.1_ARCHIVE_DIRS"
        name = "Archive Directory Layout (archive/rtl, archive/sim, archive/scripts)"
        start_time = time.time()
        diagnostics = []

        archive_dir = self.root / "archive"
        subdirs = ["rtl", "sim", "scripts"]
        missing_dirs = []
        empty_dirs = []
        found_counts = {}

        if not archive_dir.is_dir():
            missing_dirs.append("archive/")
            diagnostics.append("Missing root archive/ directory. Worker M1 must create it.")
        else:
            for sub in subdirs:
                sd = archive_dir / sub
                if not sd.is_dir():
                    missing_dirs.append(f"archive/{sub}/")
                    diagnostics.append(f"Missing subdirectory: archive/{sub}/")
                else:
                    items = [f for f in sd.iterdir() if f.is_file()]
                    found_counts[sub] = len(items)
                    if len(items) == 0:
                        empty_dirs.append(f"archive/{sub}/")
                        diagnostics.append(f"Subdirectory archive/{sub}/ is empty; obsolete files must be moved here.")
                    else:
                        sample = ", ".join([f.name for f in items[:3]])
                        diagnostics.append(f"archive/{sub}/ contains {len(items)} files (e.g. {sample})")

        duration = time.time() - start_time
        if missing_dirs:
            status = "FAIL"
            details = f"Missing archive directories: {', '.join(missing_dirs)}"
        elif empty_dirs:
            status = "FAIL"
            details = f"Empty archive subdirectories: {', '.join(empty_dirs)}"
        else:
            status = "PASS"
            details = f"Archive layout verified: rtl({found_counts.get('rtl',0)}), sim({found_counts.get('sim',0)}), scripts({found_counts.get('scripts',0)})"

        self._record(TestResult(test_id, 1, name, status, duration, details, diagnostics))

    def _test_t1_2_active_rtl_inventory(self):
        test_id = "T1.2_ACTIVE_RTL_39"
        name = "Active RTL Architecture Inventory (Exactly 39 Active Modules)"
        start_time = time.time()
        diagnostics = []

        rtl_dir = self.root / "rtl"
        if not rtl_dir.is_dir():
            duration = time.time() - start_time
            self._record(TestResult(
                test_id, 1, name, "FAIL", duration, "Directory rtl/ not found", ["rtl/ missing"]
            ))
            return

        present_files = sorted([f.name for f in rtl_dir.glob("*.v") if f.is_file()])
        expected_set = set(ACTIVE_RTL_39)
        present_set = set(present_files)

        missing_files = sorted(list(expected_set - present_set))
        extra_files = sorted(list(present_set - expected_set))

        diagnostics.append(f"Found {len(present_files)} .v files in rtl/ (Target: 39 active modules)")

        if missing_files:
            diagnostics.append(f"Missing required active modules ({len(missing_files)}): {', '.join(missing_files[:5])}...")
        if extra_files:
            diagnostics.append(f"Extraneous / unarchived files in rtl/ ({len(extra_files)}): {', '.join(extra_files[:5])}...")

        duration = time.time() - start_time
        if not missing_files and not extra_files:
            status = "PASS"
            details = "Exact match: 39 verified active modules present in rtl/, 0 obsolete files remain"
        else:
            status = "FAIL"
            issues = []
            if missing_files:
                issues.append(f"{len(missing_files)} missing")
            if extra_files:
                issues.append(f"{len(extra_files)} obsolete unarchived")
            details = f"RTL inventory mismatch ({', '.join(issues)}): found {len(present_files)} files, expected exactly 39"

        self._record(TestResult(test_id, 1, name, status, duration, details, diagnostics))

    def _test_t1_3_gitignore_bloat_protection(self):
        test_id = "T1.3_GITIGNORE_BLOAT"
        name = "Gitignore Repository Bloat Protection (gcc.zip, gcc-toolchain, temp_vexriscv, .agents, *.vcd)"
        start_time = time.time()
        diagnostics = []

        gitignore_file = self.root / ".gitignore"
        if not gitignore_file.is_file():
            duration = time.time() - start_time
            self._record(TestResult(
                test_id, 1, name, "FAIL", duration, ".gitignore file not found", ["Missing .gitignore"]
            ))
            return

        with open(gitignore_file, "r", encoding="utf-8", errors="replace") as f:
            content = f.read()

        missing_rules = []
        for pat in BLOAT_PATTERNS:
            escaped = re.escape(pat).replace(r"\*", ".*")
            if not re.search(escaped, content):
                missing_rules.append(pat)

        # Check git check-ignore functionality directly
        sample_checks = [
            "gcc.zip",
            "gcc-toolchain/test.bin",
            "temp_vexriscv/test.v",
            ".agents/test.md",
            "sim/trace.vcd",
        ]
        ignored_samples = []
        not_ignored = []

        for sample in sample_checks:
            try:
                res = subprocess.run(
                    ["git", "check-ignore", sample],
                    cwd=str(self.root),
                    capture_output=True,
                    text=True,
                    encoding="utf-8",
                    errors="replace",
                    timeout=5,
                )
                if res.returncode == 0:
                    ignored_samples.append(sample)
                else:
                    not_ignored.append(sample)
            except Exception:
                not_ignored.append(sample)

        diagnostics.append(f"Checked .gitignore patterns: {len(BLOAT_PATTERNS) - len(missing_rules)}/{len(BLOAT_PATTERNS)} present")
        diagnostics.append(f"Git check-ignore simulated tests: {len(ignored_samples)}/{len(sample_checks)} successfully ignored")
        if not_ignored:
            diagnostics.append(f"Files not ignored by git: {', '.join(not_ignored)}")

        duration = time.time() - start_time
        if missing_rules or not_ignored:
            status = "FAIL"
            issues = []
            if missing_rules:
                issues.append(f"patterns missing ({', '.join(missing_rules)})")
            if not_ignored:
                issues.append(f"active check-ignore failed on ({', '.join(not_ignored)})")
            details = f"Bloat protection incomplete: {'; '.join(issues)}"
        else:
            status = "PASS"
            details = "All bloat patterns (.agents/, gcc.zip, gcc-toolchain/, temp_vexriscv/, *.vcd) properly ignored"

        self._record(TestResult(test_id, 1, name, status, duration, details, diagnostics))

    # =========================================================================
    # TIER 2: Compilation & Build Verification
    # =========================================================================

    def run_tier_2(self):
        if not self.quiet:
            print(colorize("\n=== Tier 2: Compilation & Build Verification ===", COLOR_BOLD + COLOR_CYAN))
        self._test_t2_1_vlog_rtl_compilation()
        self._test_t2_2_software_payload_build()

    def _find_vlog_executable(self) -> Optional[str]:
        """Locates Questa or ModelSim vlog compiler in PATH or standard installation directories."""
        vlog_in_path = shutil.which("vlog")
        if vlog_in_path:
            return vlog_in_path

        candidates = [
            r"C:\altera_lite\24.1std\questa_fse\win64\vlog.exe",
            r"C:\intelFPGA\18.1\modelsim_ase\win32aloem\vlog.exe",
            r"C:\intelFPGA_lite\18.1\modelsim_ase\win32aloem\vlog.exe",
            r"C:\questasim64_2024.1\win64\vlog.exe",
            r"C:\modeltech64_2020.4\win64\vlog.exe",
        ]
        for c in candidates:
            if Path(c).is_file():
                return c
        return None

    def _find_riscv_gcc_executable(self) -> Optional[str]:
        """Locates riscv-none-elf-gcc in PATH or workspace gcc-toolchain."""
        gcc_in_path = shutil.which("riscv-none-elf-gcc")
        if gcc_in_path:
            return gcc_in_path

        local_toolchains = list(self.root.glob("gcc-toolchain/**/riscv-none-elf-gcc.exe"))
        if local_toolchains:
            return str(local_toolchains[0])

        xpack_download = list(Path.home().glob("Downloads/**/riscv-none-elf-gcc.exe"))
        if xpack_download:
            return str(xpack_download[0])

        return None

    def _test_t2_1_vlog_rtl_compilation(self):
        test_id = "T2.1_VLOG_RTL"
        name = "Active RTL Compilation (Questa / ModelSim vlog syntax & elaboration check)"
        start_time = time.time()
        diagnostics = []

        vlog_exe = self._find_vlog_executable()
        if not vlog_exe:
            # Open-source fallback (added Dec 2026): elaborate with Icarus Verilog,
            # the same check scripts/run_regression.sh performs.
            iverilog = shutil.which("iverilog")
            if iverilog:
                rtl_files = [str(self.root / "rtl" / f) for f in ACTIVE_RTL_39 if (self.root / "rtl" / f).is_file()]
                cmd = [iverilog, "-g2012", "-o", os.devnull, "-s", "fpga_top_pipeline"] + rtl_files
                proc = subprocess.run(cmd, capture_output=True, text=True, cwd=str(self.root))
                duration = time.time() - start_time
                errs = [l for l in (proc.stdout + proc.stderr).splitlines() if "error" in l.lower()]
                status = "PASS" if proc.returncode == 0 else "FAIL"
                self._record(TestResult(
                    test_id, 2, name + " [iverilog fallback]", status, duration,
                    f"iverilog elaboration of {len(rtl_files)} modules: rc={proc.returncode}",
                    errs[:10] + ["Full regression: scripts/run_regression.sh"]
                ))
                return
            duration = time.time() - start_time
            self._record(TestResult(
                test_id, 2, name, "FAIL", duration,
                "Neither Questa/ModelSim vlog nor Icarus iverilog was found on system",
                ["vlog/iverilog not found in PATH or standard EDA directories"]
            ))
            return

        diagnostics.append(f"Using vlog compiler: {vlog_exe}")

        # Ensure work library directory exists
        work_dir = self.root / "rtl" / "work"
        work_dir.mkdir(parents=True, exist_ok=True)

        rtl_files = [str(self.root / "rtl" / f) for f in ACTIVE_RTL_39 if (self.root / "rtl" / f).is_file()]
        missing_rtl = [f for f in ACTIVE_RTL_39 if not (self.root / "rtl" / f).is_file()]

        if missing_rtl:
            diagnostics.append(f"Missing {len(missing_rtl)} active RTL files: {', '.join(missing_rtl[:3])}")

        cmd = [vlog_exe, "-work", str(work_dir)] + rtl_files

        try:
            self.log(f"Compiling {len(rtl_files)} active RTL files with vlog...")
            proc = subprocess.run(
                cmd,
                cwd=str(self.root),
                capture_output=True,
                text=True,
                encoding="utf-8",
                errors="replace",
                timeout=60,
            )
            stdout = proc.stdout
            stderr = proc.stderr
            out_combined = stdout + "\n" + stderr

            # Parse errors and warnings
            err_match = re.search(r"Errors:\s*(\d+)", out_combined)
            warn_match = re.search(r"Warnings:\s*(\d+)", out_combined)
            error_count = int(err_match.group(1)) if err_match else (1 if proc.returncode != 0 else 0)
            warning_count = int(warn_match.group(1)) if warn_match else 0

            diagnostics.append(f"vlog return code: {proc.returncode}, Errors: {error_count}, Warnings: {warning_count}")

            # Top level modules detected
            top_match = re.search(r"Top level modules:\s*([\w\s]+)", out_combined)
            if top_match:
                top_name = top_match.group(1).strip()
                diagnostics.append(f"Top-level module identified: {top_name}")

            duration = time.time() - start_time
            if proc.returncode == 0 and error_count == 0:
                status = "PASS"
                details = f"Clean vlog compilation: {len(rtl_files)} modules compiled with 0 errors, {warning_count} warnings"
            else:
                status = "FAIL"
                err_lines = [l for l in out_combined.splitlines() if "** Error" in l or "Error:" in l]
                details = f"vlog compilation failed with {error_count} errors. Sample: {err_lines[0] if err_lines else 'Unknown error'}"
                diagnostics.extend(err_lines[:5])

        except Exception as e:
            duration = time.time() - start_time
            status = "FAIL"
            details = f"Exception running vlog: {str(e)}"
            diagnostics.append(str(e))

        self._record(TestResult(test_id, 2, name, status, duration, details, diagnostics))

    def _test_t2_2_software_payload_build(self):
        test_id = "T2.2_SW_PAYLOAD_BUILD"
        name = "Bare-Metal Software Payload Compilation (make -C sw all or riscv-none-elf-gcc)"
        start_time = time.time()
        diagnostics = []

        sw_dir = self.root / "sw"
        if not sw_dir.is_dir():
            duration = time.time() - start_time
            self._record(TestResult(
                test_id, 2, name, "FAIL", duration, "sw/ directory not found", ["sw/ missing"]
            ))
            return

        make_exe = shutil.which("make")
        built_with_make = False

        # Primary route: make -B -C sw all
        if make_exe:
            try:
                self.log(f"Building software payload with: {make_exe} -B -C sw all")
                proc = subprocess.run(
                    [make_exe, "-B", "-C", "sw", "all"],
                    cwd=str(self.root),
                    capture_output=True,
                    text=True,
                    encoding="utf-8",
                    errors="replace",
                    timeout=45,
                )
                if proc.returncode == 0:
                    built_with_make = True
                    diagnostics.append("Successfully built firmware via make -B -C sw all")
                else:
                    diagnostics.append(f"make build returned code {proc.returncode}, evaluating fallback...")
                    diagnostics.append(proc.stderr.strip()[:200])
            except Exception as e:
                diagnostics.append(f"make execution failed: {e}")

        # Fallback route: direct invoke of riscv-none-elf-gcc
        if not built_with_make:
            gcc_exe = self._find_riscv_gcc_executable()
            if not gcc_exe:
                duration = time.time() - start_time
                self._record(TestResult(
                    test_id, 2, name, "FAIL", duration,
                    "Build failed and riscv-none-elf-gcc compiler was not found",
                    diagnostics
                ))
                return

            diagnostics.append(f"Attempting direct compilation with {gcc_exe}...")
            objcopy_exe = str(Path(gcc_exe).with_name("riscv-none-elf-objcopy.exe"))
            if not Path(objcopy_exe).is_file():
                objcopy_exe = shutil.which("riscv-none-elf-objcopy") or "riscv-none-elf-objcopy"

            cflags = [
                "-march=rv32im_zicsr", "-mabi=ilp32", "-mcmodel=medany",
                "-O2", "-ffreestanding", "-nostdlib", "-Wno-implicit-function-declaration",
                "-nostartfiles", "-T", "link.ld",
            ]

            # Build bootloader
            bl_sources = ["bootloader/boot.s", "bootloader/boot_main.c"]
            proc_bl = subprocess.run(
                [gcc_exe] + cflags + ["-o", "bootloader.elf"] + bl_sources,
                cwd=str(sw_dir),
                capture_output=True,
                text=True,
                encoding="utf-8",
                errors="replace",
            )
            # Build payload
            pl_sources = [
                "crt0.s", "main.c", "compiled_model.c", "npu_driver.c",
                "hal/dht.c", "hal/uart.c", "hal/npu.c"
            ]
            proc_pl = subprocess.run(
                [gcc_exe] + cflags + ["-o", "payload.elf"] + pl_sources,
                cwd=str(sw_dir),
                capture_output=True,
                text=True,
                encoding="utf-8",
                errors="replace",
            )

            # Generate binary and hex
            if proc_pl.returncode == 0:
                subprocess.run([objcopy_exe, "-O", "binary", "payload.elf", "payload.bin"], cwd=str(sw_dir), encoding="utf-8", errors="replace")
                subprocess.run([objcopy_exe, "-O", "verilog", "payload.elf", "payload.hex"], cwd=str(sw_dir), encoding="utf-8", errors="replace")
                diagnostics.append("Direct riscv-none-elf-gcc compilation succeeded")
            else:
                diagnostics.append(f"Direct gcc compilation failed: {proc_pl.stderr}")

        # Check required output artifacts
        expected_artifacts = [
            sw_dir / "bootloader.elf",
            sw_dir / "bootloader.hex",
            sw_dir / "payload.elf",
            sw_dir / "payload.bin",
            sw_dir / "payload.hex",
        ]
        missing_artifacts = [a.name for a in expected_artifacts if not a.is_file()]

        duration = time.time() - start_time
        if missing_artifacts:
            status = "FAIL"
            details = f"Missing compiled software binaries: {', '.join(missing_artifacts)}"
        else:
            status = "PASS"
            sizes = {a.name: f"{a.stat().st_size}B" for a in expected_artifacts}
            details = f"Software payload successfully built: payload.bin ({sizes['payload.bin']}), payload.hex ({sizes['payload.hex']})"
            diagnostics.append(f"Artifact sizes: {sizes}")

        self._record(TestResult(test_id, 2, name, status, duration, details, diagnostics))

    # =========================================================================
    # TIER 3: Git Branch & Push Status Verification
    # =========================================================================

    def run_tier_3(self):
        if not self.quiet:
            print(colorize("\n=== Tier 3: Git Branch & Push Status Verification ===", COLOR_BOLD + COLOR_CYAN))
        self._test_t3_1_git_branch_topology()
        self._test_t3_2_git_working_tree_cleanliness()
        self._test_t3_3_remote_push_sync()

    def _test_t3_1_git_branch_topology(self):
        test_id = "T3.1_GIT_BRANCHES"
        name = "Git Branch Topology (main and local-study branches exist)"
        start_time = time.time()
        diagnostics = []

        try:
            proc = subprocess.run(
                ["git", "branch", "-a"],
                cwd=str(self.root),
                capture_output=True,
                text=True,
                encoding="utf-8",
                errors="replace",
                timeout=10,
            )
            branches_raw = proc.stdout.splitlines()
            local_branches = set()
            current_branch = None

            for line in branches_raw:
                cleaned = line.strip()
                if not cleaned:
                    continue
                if cleaned.startswith("*"):
                    current_branch = cleaned[1:].strip()
                    cleaned = current_branch
                if "remotes/" not in cleaned and "->" not in cleaned:
                    local_branches.add(cleaned)

            diagnostics.append(f"Local branches: {', '.join(sorted(local_branches))}")
            diagnostics.append(f"Current branch: {current_branch}")

            has_main = "main" in local_branches
            has_local_study = "local-study" in local_branches

            duration = time.time() - start_time
            if has_main and has_local_study:
                status = "PASS"
                details = f"Both required branches exist: main and local-study (current: {current_branch})"
            else:
                status = "FAIL"
                missing = []
                if not has_main:
                    missing.append("main")
                if not has_local_study:
                    missing.append("local-study (scheduled for M3)")
                details = f"Branch topology incomplete, missing: {', '.join(missing)}"

        except Exception as e:
            duration = time.time() - start_time
            status = "FAIL"
            details = f"Git branch inspection error: {e}"
            diagnostics.append(str(e))

        self._record(TestResult(test_id, 3, name, status, duration, details, diagnostics))

    def _test_t3_2_git_working_tree_cleanliness(self):
        test_id = "T3.2_GIT_STATUS"
        name = "Git Working Tree & Index Cleanliness"
        start_time = time.time()
        diagnostics = []

        try:
            proc = subprocess.run(
                ["git", "status", "--porcelain"],
                cwd=str(self.root),
                capture_output=True,
                text=True,
                encoding="utf-8",
                errors="replace",
                timeout=10,
            )
            lines = [l for l in proc.stdout.splitlines() if l.strip()]
            duration = time.time() - start_time

            modified_tracked = [l for l in lines if not l.startswith("??")]
            untracked = [l for l in lines if l.startswith("??")]

            diagnostics.append(f"Total uncommitted entries: {len(lines)} ({len(modified_tracked)} modified/staged, {len(untracked)} untracked)")
            if lines:
                diagnostics.append(f"Sample entries: {'; '.join(lines[:4])}")

            if len(lines) == 0:
                status = "PASS"
                details = "Working tree and index are completely clean (0 uncommitted changes)"
            else:
                status = "WARN" if len(modified_tracked) < 10 else "FAIL"
                details = f"Working tree has {len(lines)} uncommitted change(s)"

        except Exception as e:
            duration = time.time() - start_time
            status = "FAIL"
            details = f"Git status error: {e}"
            diagnostics.append(str(e))

        self._record(TestResult(test_id, 3, name, status, duration, details, diagnostics))

    def _test_t3_3_remote_push_sync(self):
        test_id = "T3.3_REMOTE_PUSH_SYNC"
        name = "GitHub Remote Synchronization (origin/main..main zero unpushed commits)"
        start_time = time.time()
        diagnostics = []

        try:
            proc_check = subprocess.run(
                ["git", "rev-parse", "--verify", "origin/main"],
                cwd=str(self.root),
                capture_output=True,
                text=True,
                encoding="utf-8",
                errors="replace",
                timeout=10,
            )
            if proc_check.returncode != 0:
                duration = time.time() - start_time
                self._record(TestResult(
                    test_id, 3, name, "WARN", duration,
                    "Remote tracking branch origin/main does not exist or has not been fetched",
                    ["origin/main not found"]
                ))
                return

            proc_log = subprocess.run(
                ["git", "log", "origin/main..main", "--oneline"],
                cwd=str(self.root),
                capture_output=True,
                text=True,
                encoding="utf-8",
                errors="replace",
                timeout=10,
            )
            unpushed_commits = [l for l in proc_log.stdout.splitlines() if l.strip()]
            duration = time.time() - start_time

            diagnostics.append(f"Unpushed commits count on main: {len(unpushed_commits)}")
            if unpushed_commits:
                diagnostics.append(f"Latest unpushed commit: {unpushed_commits[0]}")

            if len(unpushed_commits) == 0:
                status = "PASS"
                details = "main is fully synchronized with remote origin/main (0 unpushed commits)"
            else:
                status = "FAIL"
                details = f"main is ahead of origin/main by {len(unpushed_commits)} commit(s); push required in M2"

        except Exception as e:
            duration = time.time() - start_time
            status = "FAIL"
            details = f"Git log inspection error: {e}"
            diagnostics.append(str(e))

        self._record(TestResult(test_id, 3, name, status, duration, details, diagnostics))

    # =========================================================================
    # TIER 4: Documentation Quality Verification
    # =========================================================================

    def run_tier_4(self):
        if not self.quiet:
            print(colorize("\n=== Tier 4: Documentation Quality Verification ===", COLOR_BOLD + COLOR_CYAN))
        self._test_t4_1_main_english_documentation()
        self._test_t4_2_local_study_hinglish_documentation()

    def _get_branch_file_content(self, branch: str, filepath: str) -> Optional[str]:
        """Reads file content from a specific git branch non-destructively using git show."""
        try:
            proc = subprocess.run(
                ["git", "show", f"{branch}:{filepath}"],
                cwd=str(self.root),
                capture_output=True,
                text=True,
                encoding="utf-8",
                errors="replace",
                timeout=10,
            )
            if proc.returncode == 0:
                return proc.stdout
        except Exception:
            pass
        return None

    def _test_t4_1_main_english_documentation(self):
        test_id = "T4.1_MAIN_ENGLISH_DOCS"
        name = "Main Branch Professional English Technical Documentation"
        start_time = time.time()
        diagnostics = []

        targets = SAMPLE_DOC_FILES_VERILOG + SAMPLE_DOC_FILES_C
        evaluated_files = 0
        passed_files = 0
        total_comment_lines = 0
        total_code_lines = 0

        for path_rel in targets:
            content = None
            local_path = self.root / path_rel
            if local_path.is_file():
                with open(local_path, "r", encoding="utf-8", errors="replace") as f:
                    content = f.read()
            if content is None:
                content = self._get_branch_file_content("main", path_rel)

            if content is None:
                diagnostics.append(f"File {path_rel} not found on main")
                continue

            evaluated_files += 1
            lines = content.splitlines()
            comment_lines = 0
            code_lines = 0
            has_hinglish = False
            lower_content = content.lower()

            # Check for illegal Hinglish tokens on main
            for hkw in HINGLISH_KEYWORDS:
                if re.search(r"\b" + re.escape(hkw) + r"\b", lower_content):
                    has_hinglish = True
                    diagnostics.append(f"{path_rel}: detected non-English token '{hkw}' on main")
                    break

            # Count comment density
            for line in lines:
                lstr = line.strip()
                if lstr.startswith("//") or lstr.startswith("/*") or lstr.startswith("*") or lstr.startswith("#"):
                    comment_lines += 1
                elif lstr:
                    code_lines += 1

            total_comment_lines += comment_lines
            total_code_lines += code_lines

            # Check for professional doc keywords
            found_keywords = [kw for kw in PROFESSIONAL_DOC_KEYWORDS if kw in lower_content]
            ratio = (comment_lines / max(1, code_lines + comment_lines)) * 100

            if not has_hinglish and len(found_keywords) >= 4 and ratio >= 10.0:
                passed_files += 1
                diagnostics.append(f"{path_rel}: PASS (comment ratio {ratio:.1f}%, {len(found_keywords)} doc keywords)")
            else:
                reasons = []
                if has_hinglish:
                    reasons.append("contains Hinglish")
                if len(found_keywords) < 4:
                    reasons.append(f"sparse doc keywords ({len(found_keywords)}/4)")
                if ratio < 10.0:
                    reasons.append(f"low comment ratio ({ratio:.1f}% < 10%)")
                diagnostics.append(f"{path_rel}: FAIL ({', '.join(reasons)})")

        duration = time.time() - start_time
        if evaluated_files == 0:
            status = "FAIL"
            details = "No target files could be inspected on main"
        elif passed_files == evaluated_files:
            status = "PASS"
            overall_ratio = (total_comment_lines / max(1, total_code_lines + total_comment_lines)) * 100
            details = f"All {evaluated_files} sampled files meet professional English standards (avg ratio: {overall_ratio:.1f}%)"
        else:
            status = "FAIL"
            details = f"English documentation check failed on {evaluated_files - passed_files}/{evaluated_files} files (M2 enhancement needed)"

        self._record(TestResult(test_id, 4, name, status, duration, details, diagnostics))

    def _test_t4_2_local_study_hinglish_documentation(self):
        test_id = "T4.2_LOCAL_STUDY_HINGLISH"
        name = "Local-Study Branch Desi Hinglish Educational Annotations"
        start_time = time.time()
        diagnostics = []

        proc_br = subprocess.run(
            ["git", "rev-parse", "--verify", "local-study"],
            cwd=str(self.root),
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
        )
        if proc_br.returncode != 0:
            duration = time.time() - start_time
            self._record(TestResult(
                test_id, 4, name, "FAIL", duration,
                "local-study branch does not exist (scheduled to be created and annotated in M3)",
                ["Branch local-study missing in git repository"]
            ))
            return

        targets = ["rtl/cpu_core_pipeline.v", "rtl/axi4_interconnect.v", "rtl/npu_systolic_array.v", "sw/main.c"]
        verified_files = 0
        total_hinglish_markers = 0

        for path_rel in targets:
            content = self._get_branch_file_content("local-study", path_rel)
            if content is None:
                diagnostics.append(f"File {path_rel} not accessible on local-study")
                continue

            lower_content = content.lower()
            detected_keywords = []
            for hkw in HINGLISH_KEYWORDS:
                matches = re.findall(r"\b" + re.escape(hkw) + r"\b", lower_content)
                if matches:
                    detected_keywords.extend(matches)

            count = len(detected_keywords)
            total_hinglish_markers += count

            if count >= 10:
                verified_files += 1
                sample_kws = list(set(detected_keywords))[:5]
                diagnostics.append(f"{path_rel}: PASS ({count} Hinglish markers found: {', '.join(sample_kws)})")
            else:
                diagnostics.append(f"{path_rel}: FAIL (only {count} Hinglish markers found, minimum 10 required for deep study)")

        duration = time.time() - start_time
        if verified_files == len(targets):
            status = "PASS"
            details = f"Verified extensive Desi Hinglish annotations ({total_hinglish_markers} total markers across {verified_files} sample files)"
        else:
            status = "FAIL"
            details = f"Desi Hinglish depth insufficient: verified {verified_files}/{len(targets)} sampled files (M3 task)"

        self._record(TestResult(test_id, 4, name, status, duration, details, diagnostics))

    # =========================================================================
    # Helpers & Reporting
    # =========================================================================

    def _record(self, result: TestResult):
        self.results.append(result)
        if self.quiet:
            return

        tag_colors = {
            "PASS": COLOR_GREEN,
            "FAIL": COLOR_RED,
            "WARN": COLOR_YELLOW,
            "SKIP": COLOR_DIM,
        }
        tag = colorize(f"[{result.status}]", tag_colors.get(result.status, ""))
        print(f"{tag} {result.test_id} - {result.name} ({result.duration_sec:.2f}s)")
        print(f"       -> {result.details}")
        if self.verbose and result.diagnostics:
            for d in result.diagnostics:
                print(colorize(f"          * {d}", COLOR_DIM))

    def print_summary(self) -> int:
        if self.quiet:
            fail_count = sum(1 for r in self.results if r.status == "FAIL")
            return 0 if fail_count == 0 else 1

        print(colorize("\n" + "=" * 78, COLOR_BOLD))
        print(colorize("                     TEST EXECUTION SUMMARY", COLOR_BOLD + COLOR_CYAN))
        print(colorize("=" * 78, COLOR_BOLD))
        print(f"{'Test ID':<22} {'Tier':<6} {'Status':<8} {'Time':<8} {'Details':<32}")
        print("-" * 78)

        pass_count = sum(1 for r in self.results if r.status == "PASS")
        fail_count = sum(1 for r in self.results if r.status == "FAIL")
        warn_count = sum(1 for r in self.results if r.status == "WARN")
        skip_count = sum(1 for r in self.results if r.status == "SKIP")
        total_time = sum(r.duration_sec for r in self.results)

        for r in self.results:
            col = COLOR_GREEN if r.status == "PASS" else (COLOR_RED if r.status == "FAIL" else COLOR_YELLOW)
            status_str = colorize(f"{r.status:<8}", col)
            detail_trunc = r.details[:29] + "..." if len(r.details) > 32 else r.details
            print(f"{r.test_id:<22} {r.tier:<6} {status_str} {r.duration_sec:<8.2f} {detail_trunc:<32}")

        print("-" * 78)
        overall_str = colorize("PASSED", COLOR_GREEN) if fail_count == 0 else colorize("FAILED", COLOR_RED)
        print(f"Total Tests: {len(self.results)} | {colorize(f'PASS: {pass_count}', COLOR_GREEN)} | "
              f"{colorize(f'FAIL: {fail_count}', COLOR_RED)} | {colorize(f'WARN: {warn_count}', COLOR_YELLOW)} | "
              f"Duration: {total_time:.2f}s | Result: {overall_str}")
        print(colorize("=" * 78 + "\n", COLOR_BOLD))

        return 0 if fail_count == 0 else 1

    def to_json(self) -> str:
        return json.dumps({
            "timestamp": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
            "total_tests": len(self.results),
            "passed": sum(1 for r in self.results if r.status == "PASS"),
            "failed": sum(1 for r in self.results if r.status == "FAIL"),
            "warned": sum(1 for r in self.results if r.status == "WARN"),
            "skipped": sum(1 for r in self.results if r.status == "SKIP"),
            "results": [r.to_dict() for r in self.results],
        }, indent=2)


# ---------------------------------------------------------------------------
# CLI Entry Point
# ---------------------------------------------------------------------------
def main():
    parser = argparse.ArgumentParser(
        description="NeuralRV / riscv_soc Requirements Verification Test Suite Runner",
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog="""
Tiers:
  1: Archive Directory Verification (archive/ layout, active 39 RTL files, .gitignore bloat exclusions)
  2: Compilation & Build Verification (Questa/ModelSim vlog on active RTL, sw payload build)
  3: Git Branch & Push Status Verification (main & local-study branches, git status, origin/main sync)
  4: Documentation Quality Verification (professional English on main, Desi Hinglish on local-study)

Examples:
  python tools/verify_requirements.py --tier 1,2
  python tools/verify_requirements.py --tier 2
  python tools/verify_requirements.py --tier all --verbose
  python tools/verify_requirements.py --json
        """
    )
    parser.add_argument(
        "--tier",
        type=str,
        default="all",
        help="Comma-separated tier list to execute (e.g. '1,2' or '2' or 'all', default: all)",
    )
    parser.add_argument(
        "--project-root",
        type=str,
        default=str(Path(__file__).resolve().parent.parent),
        help="Path to riscv_soc project root directory",
    )
    parser.add_argument(
        "--verbose", "-v",
        action="store_true",
        help="Display detailed diagnostic outputs for each check",
    )
    parser.add_argument(
        "--json",
        action="store_true",
        help="Emit test results in JSON format",
    )

    args = parser.parse_args()
    root_path = Path(args.project_root)

    if not (root_path / "rtl").is_dir():
        print(colorize(f"Error: Invalid project root '{root_path}'. rtl/ directory not found.", COLOR_RED))
        sys.exit(2)

    verifier = RequirementsVerifier(root_path, verbose=args.verbose, quiet=args.json)

    # Determine tiers to run
    if args.tier.lower() == "all":
        selected_tiers = [1, 2, 3, 4]
    else:
        try:
            selected_tiers = [int(t.strip()) for t in args.tier.split(",") if t.strip()]
        except ValueError:
            print(colorize(f"Error: Invalid tier specification '{args.tier}'. Use comma-separated integers.", COLOR_RED))
            sys.exit(2)

    if 1 in selected_tiers:
        verifier.run_tier_1()
    if 2 in selected_tiers:
        verifier.run_tier_2()
    if 3 in selected_tiers:
        verifier.run_tier_3()
    if 4 in selected_tiers:
        verifier.run_tier_4()

    if args.json:
        print(verifier.to_json())

    exit_code = verifier.print_summary()
    sys.exit(exit_code)


if __name__ == "__main__":
    main()
