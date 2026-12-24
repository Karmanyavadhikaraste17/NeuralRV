# Phase 0, agent 16: CI and release engineering

Tree: `audit/full-review` @ `b94bd60`. FACT = seen in code, in a log, or reproduced by me. CLAIM = only a document says so. INFERENCE = my conclusion.
My experiments ran on a copy of the tracked files in `/tmp/p0/16/tree`. I did not run the full suites, did not look at GitHub (no CI run history was examined) and have no Windows machine.

## 1. What exists

| Item | State (FACT unless marked) |
|---|---|
| `.github/workflows/ci.yml` | The only active workflow. Triggers: push to `main` and `feat/**`, every pull request, manual (`:3-7`). Job 1 `regression` (60 min limit): apt + pip, `./run_all_tests.sh --quick`, then `run_cookbook.sh` and 6 LiteX-target builds. Job 2 `tiny-tapeout-rtl` (30 min limit): cocotb on `asic/tt_submission/test` |
| `asic/tt_submission/.github/workflows/{test,gds,docs}.yaml` | Tiny Tapeout template. GitHub does not run nested workflow files (INFERENCE from GitHub's rules); they need their own repository |
| `run_all_tests.sh` | 10 suites + `--long`. Logs in `build/test_all/`, exit code = number of failed suites |
| Sub-runners | `scripts/run_regression.sh`, `sdk/sim/run_all.sh` (29 checks; 21 with `SKIP_NPU_V2=1`, counted from the code), `sdk/sim/run_cookbook.sh`, `sim/npu_v2/run_all.sh`, `litex/run_tests.sh`, `compiler/tests/run_all.py`, `sw/nrv/tests/run_tests.py`, `scripts/test_tools.py` |
| Generators | `sdk/soc/gen_regs.py`, `scripts/gen_axi4_interconnect.py`, `arduino/sync_sdk.py`, `arduino/sync_litex.py`, `nrvc.regen`, `gen_golden.py`, `gen_testdata.py`, `litex/sim/make_results_v2.py` |
| Release files | `CHANGELOG.md`, `CITATION.cff` (0.5.0), `CONTRIBUTING.md`, PR and issue templates, `LICENSE`, `NOTICE` |
| Size | 986 tracked files, 18.1 MB; `models/` is 10.5 MB. Largest file 537 kB. No tracked file is git-ignored, no CRLF file, no symlink, longest path 86 characters |

## 2. Interfaces and contracts

| Definition (owner) | Copies | Checked by the `sync` suite? |
|---|---|---|
| `sdk/soc/neuralrv.json` | `neuralrv_regs.h`, SVD, `sdk/docs/REGISTERS.md` | yes (`gen_regs.py --check`) |
| `SLAVES` in `scripts/gen_axi4_interconnect.py` | `rtl/axi4_interconnect.v`, again by hand in `neuralrv.json` and `docs/MEMORY_MAP.md` | **no** (fresh today: I regenerated it and it is identical) |
| `rtl/npu_v2/nrv_vmm_regs.h` | `sdk/include/` | yes |
| `sdk/include/*.h`, `sdk/drivers/*.c` | Arduino core | yes (`run_all_tests.sh:132-135`) |
| `sdk/startup/*` **including `crt0.S`**, `sdk/ld/neuralrv.ld`, `sdk/tools/*`, `tools/flash_uart.py` | Arduino core and tools (`sync_sdk.py:18-23, 39-41`) | **no** (fresh today) |
| `sdk/targets/litex/**`, `sdk/include/*.h` | `cores/neuralrv_litex`, `variants/litex_*` (`sync_litex.py`) | **no** (fresh today) |
| `rtl/npu_v2/{core,row,requant,confidence}.v` | `asic/src`, `asic/tt_submission/src` | **no** (identical today) |
| 19 `*.qgraph.pkl` | generated C and headers in `models/*/build*`, `pretrained/` that firmware compiles | **no** (fresh today: all 19 regenerate to the same text) |

Success contract: bash suites grep a PASS string in a log. `run_all_tests.sh` redirects instead of piping, so exit codes survive (`:48`). `run_example.sh` uses `pipefail`.
In CI the only pipe (`run_cookbook.sh | tee`, `ci.yml:43`) loses the exit code, but the `grep -q` on the next line replaces it.

## 3. Build and test commands

Times: **L** = seconds in two full runs on 25 Dec of v0.5.0 (27 SDK checks, before `irq_stress` and `energy_bench`), logs `all.log` / `all2.log` in the session scratchpad, not in the repository. **D** = a document says so. **?** = no source.
Versions used there: Icarus 12.0, Verilator 5.020, Yosys 0.33, riscv64-unknown-elf-gcc 13.2.0, picolibc 1.8.6, Python 3.13, numpy 2.5.3, onnx 1.24.0, torch 2.16 (`docs/TESTING.md:82-84`), onnxruntime 1.29.0 (installed here).

| Command | Purpose | Tools | In `run_all_tests.sh` | In CI | Time |
|---|---|---|---|---|---|
| `./run_all_tests.sh` | everything below marked yes | all | - | no, only `--quick` | L 656 s, 727 s |
| `scripts/run_regression.sh` | elaboration, lint, Yosys check, 5 unit benches, `soc_smoke` x4 (17 checks) | iverilog, verilator, yosys, riscv gcc, python3 | yes | yes | L 47, 44 |
| `sdk/sim/run_all.sh` | C programs on the SoC RTL | riscv gcc + libc, make, verilator (or iverilog), python3 | yes | **partly**: 8 of 29 checks skipped | L 246, 305 |
| `sdk/sim/run_cookbook.sh` | 12 libnrv jobs, never slower than C | same | yes (full) | yes, own step, array build only | ? |
| `sim/npu_v2/run_all.sh --quick` | NPU v2 against the golden model, 38 checks | iverilog, verilator, numpy | yes | yes | L 140, 145 |
| `sim/npu_v2/run_all.sh` (full, 10x vectors) | same | same | **no**, `:77` always passes `--quick` | no | D 15 min (`sim/npu_v2/RESULTS.md:27`) or 25 min (`RESULTS_v2_1.md:38`) |
| `compiler/tests/run_all.py` | generated C = golden model | numpy, onnx, torch, host `gcc` | yes | yes | L 21, 20 |
| `compiler/tests/run_all.py --with-models` | also trains and builds the models | same | no | no | ? |
| `iverilog litex/sim/tb/... && vvp` | dot4 CFU | iverilog | yes | yes | L 1, 1 |
| `litex/run_tests.sh` | SDK on 3 LiteX boards, `litex_sim`, project generation | LiteX, verilator, riscv gcc, `setsid` | yes, if LiteX is installed | **no** (SKIP) | L 131, 142 |
| `FULL=1 litex/run_tests.sh` | + whole CWRU models | same | no | no | D 10 min (`run_tests.sh:13`) or 45 min (`litex/README.md:236`) |
| `arduino-cli compile` Blink, SerialEcho | Arduino core | arduino-cli 1.1.1 | yes, if installed | **no** (SKIP) | L 30, 30 |
| `sync` (inline, `:128-139`) | generated copies | python3, cmp | yes | yes | L 0, 0 |
| `scripts/test_tools.py` | elf2hex, flash_jtag MIF, energy tools; 9 checks with `g++`, 8 without | python3, g++ | yes | yes | L 0, 1 |
| `sw/nrv/tests/run_tests.py` | libnrv and nrvcc on the PC, 6 groups | python3, gcc or clang, g++ | yes | yes | L 40, 39 |
| `./run_all_tests.sh --long` | `vibration_ee` on the SoC | as sdk | only `--long` | no | D 65 s (`TESTING.md:55`) |
| `make -C asic/tt_submission/test NO_DUMP=1` + `check_results` | TT slice | cocotb 2.1.0, iverilog | **no** | yes | L about 5 s (`asic_test.log`) |
| `asic/test/tb_requant_mc.v`, `make GATES=yes`, TT lint (`asic/README.md:340-357`) | equivalence, gate level | iverilog, PDK | no | no | ? |
| `make -C sdk examples`; `make -C sw`; CMake build (`sdk/README.md:88`) | all SDK builds; legacy payload; second build system | riscv gcc; cmake, ninja | no | no | ? |
| `litex/sim/run_coupling.py`, `run_cwru.py`, `run_bench.py` | P3 cycle data | LiteX, verilator | no | no | D 25 min, 45 min, ? |
| `litex/zephyr/build_hello.sh` | Zephyr hello | Zephyr 4.3 | no | no | ? |
| `scripts/yosys_report.py`, `sim/npu_v2/synth/run_synth.sh`, `synth_v21.sh`, `litex/synth/*.sh` | area and depth | yosys | no | no | D 15 min, 12 min for the two NPU scripts |
| `asic/scripts/run_tt.py`, `power.py`, `sta_corners.tcl` | P&R, power, STA | LibreLane, PDK | no | no | D 1.5-2.5 h for detailed route |
| Quartus GUI, `make flash-jtag` | FPGA build and load | Quartus 24.1 | no | no | D 10-30 min |
| `models/**/train*.py`, `study.py`, `run_kws_pc.py` | training | torch, datasets | no | no | D 10-15 min for the KWS smoke test |

**Local against CI**
1. LiteX and Arduino suites: local yes (tools installed on 25 Dec), CI always SKIP, job stays green.
2. `--quick` removes 8 SDK checks: cascade-VMM, `vmm_adaptive_demo`, both cookbook builds, `nrv_pragma`, **`irq_stress`**, `energy_bench`, KWS on the array. CI re-adds only the cookbook with the array. The script header (`:6`) names only the "NPU-v2 demo".
3. TT cocotb: CI yes, `run_all_tests.sh` no.
4. Python 3.12 in CI, 3.13 locally; `requirements.txt` says 3.10+, which nothing tests. CI does not use `requirements.txt`. torch: CPU wheel in CI, `2.16.0+cu132` here.
5. The student's toolchain (xPack `riscv-none-elf-gcc` 15.2.0 + newlib) is in no automated run. `TESTING.md:17-19` says it was checked by hand.
6. apt gives the same Icarus, Verilator, Yosys, GCC and picolibc versions in both places, because both are Ubuntu 24.04. That is a coincidence of the image, not a pin.

**CI properties (FACT, `ci.yml`)**: actions pinned by major tag only; `numpy onnx onnxruntime torch` unpinned; only cocotb is pinned; downloads from apt, PyPI and pytorch.org on each run without a cache or retry; no `permissions:` block; `cancel-in-progress` also cancels runs on `main`; the artifact holds only `build/test_all/`, not `build/regress`, `sdk/build/simapps/logs` or `sim/npu_v2/build`. No real CI duration is recorded anywhere, so the 60 min limit cannot be judged.

**Running everything on Windows**
- What is proven: SDK builds and compiler tests passed on the student's PC on 20 Dec (CLAIM, `V1_VS_V2_DIFFERENCES_AND_AUDIT.md:78-81`). The same place says the full `run_all_tests.sh` needs WSL. Yet the script header says "Linux / WSL / Git-Bash" (`:23`). No full Windows run exists.
- **Recommended: WSL2 Ubuntu 24.04**, which has the CI versions: `sudo apt install make g++ iverilog verilator yosys gcc-riscv64-unknown-elf picolibc-riscv64-unknown-elf python3-venv`, then in a venv numpy, onnx, onnxruntime, CPU torch, cocotb 2.1.0; plus LiteX (`litex/README.md` section 0) and arduino-cli for the last two suites. Keep the clone inside the WSL file system. Quartus stays on Windows.
- **Native Git Bash** needs, in addition to xPack GCC on PATH (INFERENCE, to be tested on the PC):
  1. `make`: not part of Git for Windows, although `sdk/README.md:35` says "Git Bash works too". xPack windows-build-tools provides it.
  2. A working command named `python3`. It is hard-coded in `run_regression.sh:78`, `build_sim_fw.sh:21`, `sim/npu_v2/run_all.sh:21`. `run_all_tests.sh:33-34` falls back to `python` but does not export the choice, and `command -v` also accepts the non-working Microsoft Store alias.
  3. A host compiler named exactly `gcc` (`compiler/tests/harness.py:54`, `test_qmath.py:54`, `test_bitplane.py:84`) and `g++`, e.g. MinGW. xPack has no host compiler.
  4. Windows builds of Icarus, Verilator and Yosys. With Icarus alone KWS is skipped (`sdk/sim/run_all.sh:53`) and one always-on test is 26.6 M cycles (`tools/energy/examples/sim_always_on_w4.log`); at the documented 1.23 M cycles in 2 min (`TESTING.md:79-80`) that is about 43 min, three such tests run.
  5. A test whether the `/c/...` path compiled into the model (`-DFW_HEX`, `run_example.sh:57,67`) opens in a native Windows simulator.
  6. LiteX suite: `setsid` (`litex/run_tests.sh:46`), WSL only.
- Line endings are safe (`.gitattributes` forces LF).
- macOS, claimed in `README.md:132`: `mapfile` (`run_example.sh:52`) needs bash 4 and `stat -c` (`build_sim_fw.sh:23`) is GNU, so a stock Mac fails (INFERENCE).

## 4. What does not exist
- Lock file, pinned Python versions, container or dev environment, Dependabot, CODEOWNERS, `SECURITY.md`, `CODE_OF_CONDUCT.md`.
- Branch protection rules or any document about them; list of required checks; sign-off criteria; nightly or scheduled run; coverage numbers; a regression gate on cycles or area except the cookbook "never slower than C" test.
- Release procedure: no release workflow, no tag trigger, no `v*` tag in this clone, no Arduino zip. `arduino/package_neuralrv_index.json` still holds `<your-user>`, `<sha256...>` and `<bytes>`.
- Lint for shell, Python, Markdown or workflow files. An xPack/newlib, Windows or macOS job.

## 5. Leads for Phase 1

| # | Lead | Where | Verified / not verified |
|---|---|---|---|
| 1 | **CI cannot see a return of the MRET bug.** `irq_stress` is the only program built without the two NOPs behind `mret`; all other interrupt tests are masked by `crt0.S:130-134`; `--quick` skips it | `run_all_tests.sh:66`, `sdk/sim/run_all.sh:98, 129-135`, `ci.yml:39` | By reading; `soc_smoke` has no `mret`. Prove: revert only the RTL line of a090c93, run `--quick` and the cookbook, expect green |
| 2 | **Skipped suites count as success.** With no EDA tool, no RISC-V GCC, no numpy and no host gcc the script prints `ALL SUITES PASSED`, exit 0: 7 of 10 suites SKIP, and `libnrv` reports PASS "random nests on 9 hardware models" although only the 21 refusal checks ran | `run_all_tests.sh:62-126, 147-149, 169`; `sw/nrv/tests/run_tests.py:68-70` | **Reproduced** (`/tmp/p0/16/allskip.txt`). Fix idea: `--strict` in CI, a skip count in the last line |
| 3 | **`sync` has holes and repairs itself.** A changed `sdk/startup/crt0.S`, `trap.c`, linker script, `nrv_link.py`, LiteX `crt0.S`, LiteX core header copy, `rtl/npu_v2/nrv_requant.v` or `rtl/axi4_interconnect.v` still gives PASS. With arduino-cli present, suite 6 first runs `sync_sdk.py` (`:113`), which rewrites tracked files, so the Arduino checks in suite 7 can never fail on such a machine | `run_all_tests.sh:113, 128-139` | **Reproduced**: 8 mutations missed, 1 (`uart.c`) caught; with a dummy arduino-cli the stale `uart.c` also passed and the tree was modified |
| 4 | **The CMake build in the SDK README is broken.** 4 of the 12 examples it covers do not link: `pmu_wfi_selftest`, `power_monitor`, `sensors_selftest`, `vmm_adaptive_demo` | `sdk/CMakeLists.txt:33-37` lists 7 of 13 drivers | **Reproduced** (`/tmp/p0/16/cmb.log`). No suite runs it |
| 5 | **`tb_requant` passes with no test data.** Without the vector file it prints `vectors=100000 ok=100000 fails=0 PASS` (X compared with X). `run_all.sh` never checks the generator's exit code. The conf, core, axil and cfu benches fail correctly | `sim/npu_v2/tb/tb_requant.v:27, 46, 55`; `sim/npu_v2/run_all.sh:80` | **Reproduced** with Icarus. In normal runs 5,000 real vectors are used, so past results are not affected |
| 6 | CI can break or change without a commit: unpinned packages, while the tests use the old torch exporter (`dynamo=False`) | `ci.yml:35-36`, `compiler/tests/test_ops.py:88-89` | By reading. Prove: pin to the versions in section 3 and compare |
| 7 | "run EVERY NeuralRV regression" is not true: full NPU vectors, TT cocotb, `tb_requant_mc`, gate level, `vibration_ee` and CMake are missing. "All 19 SDK programs" (`PROJECT_STATUS.md:29`) needs `--long` | `run_all_tests.sh:3, 77` | By reading |
| 8 | Pushes to `fix/**`, `audit/**` and tags do not start CI; a second push to `main` cancels the first commit's run | `ci.yml:3-11` | By reading. The planned `fix/*` work needs a pull request or a trigger change |
| 9 | Provenance hashes do not match the files. `asic/src/SNAPSHOT_SHA1SUMS.txt` fails for `nrv_confidence.v`, although `asic/README.md:20` calls it an unchanged copy with that SHA-1 (`nrv_icg.v` also differs, documented). `litex/sim/coupling_npu_v2_sha1.txt`: `nrv_confidence.v` and `nrv_vmm_cfu.v` changed after the coupling runs | those files | `sha1sum` run. Not verified: whether the published LiteX cycles change |
| 10 | Documents that disagree with the code: `TESTING.md` shows 27 SDK checks and 8 tool checks (now 29 and 9), and it records no full run of this branch; 6-8 min (`run_all_tests.sh:5`) and 8 min (`README.md:136`) against 11-12 min in the logs; 19 examples against 21; 39 Quartus files (`BOARD_STEPS_QUARTUS.md:39`) against 41 + 9 NPU files in the `.qsf`; `CHANGELOG.md` [Unreleased] does not mention `energy_bench` and the INA226 meter; `CONTRIBUTING.md` and the PR template do not mention `sync_sdk.py` or `sync_litex.py` | as given | Verified |
| 11 | Versions: project 0.5.0, Arduino platform 0.1.0, NRV library 1.0.0, nrvc 0.2.0. No version macro in the SDK headers, no rule that connects them | `CITATION.cff:9`, `platform.txt:4`, `library.properties:2`, `nrvc/__init__.py:4` | Verified. May be intended; then it needs one sentence |
| 12 | Committed build products: `models/vibration/build/vibnet/rv32/` has an ELF and two objects from before the v0.5 kernels (no `nrv_backend_conv` symbol); 66 checkpoints (1.7 MB), 3 paper PDFs (1.3 MB) | as given | Verified. The checkpoints may be wanted as evidence |

Markdown links: 123 relative links checked (`/tmp/p0/16/mdlinks.py`), 1 broken: `docs/history/00_START_HERE_NEURALRV_HANDOFF.md:6` points to `TESTING.md`, which moved to `docs/`.
