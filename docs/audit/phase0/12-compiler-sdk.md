# Phase 0, agent 12: compiler and SDK

Tree: `audit/full-review`. Marks: FACT (read in code, or run by me), CLAIM (only a document says so), INFERENCE.
My runs were on the host (gcc, ONNX Runtime 1.29.0, `riscv64-unknown-elf-gcc` 13.2.0) and against the project's *software model* of the
array (`sw/nrv/tests/mock_hw.h`). Nothing here was run by me on the RTL. Probe scripts and outputs: `/tmp/p0/12/` (not in the repository).

## 1. What exists

### 1.1 ONNX model to UART
```
model.onnx + calib.npy
  compiler/nrvc  frontend.py (import, fusing) -> quantize.py (min/max PTQ) -> planner.py (arena) -> codegen.py (C text)
     entry: neuralrv_compiler.py = `python -m nrvc` (cli.py); library: api.compile_model()
     output: <name>.c .h .report.json .qgraph.pkl (pickle; input of golden.py and regen.py)
  <name>.c calls only sw/nrv_nn/nrv_nn.c; matrix products pass 3 weak hooks (nrv_nn.h:117-125):
     default portable C | backend_npu_legacy.c (USE_NPU=1) | sw/nrv/nrv_nn_backend.c -> libnrv (USE_ARRAY=1) | examples/.../backend_vmm.c
  app.mk of an example adds <name>.c by path -> sdk/Makefile (stock GCC, rv32im_zicsr/ilp32) -> 2-pass link, tools/nrv_image.py
  -> .imem.hex/.dmem.hex -> sdk/sim/run_example.sh (tb_sdk.v) -> UART text -> grep in sdk/sim/run_all.sh
```
FACT: no step connects the two halves automatically. Firmware uses **committed** C (`models/**`, `sw/compiled_model.c`); compiler tests run fresh C
only on the host. No test takes an ONNX file to the RTL (no script or CI file calls `nrvc`; grep over `*.sh *.yml Makefile *.mk`).

### 1.2 Marked C loop to array job
```
#pragma nrv + for-nest -> sw/nrv/nrvcc.py (source to source, sdk/Makefile:140-146, on by default through sw/nrv/nrv.mk)
   "whole nest": one nrv_nest_t + nrv__go();  "inner sum": nrv_loops.c streams up to 1024 words of sums ahead of the loop
   the original loop always stays as fallback (nrvcc.py:788, :857)
-> nrv_core.c nrv__go(): too small -> C; shape seen first time and small -> C ("seen"); else plan, compare predicted cycles
   (cost table nrv_hw.c:169-178), run on array / CFU / return 0 = caller's C loop -> nrv_hw.c: MMIO + DMA registers, or CFU
```

### 1.3 ONNX operators: what the code does (FACT, each row run by me)
| Input | Result |
|---|---|
| Conv, Gemm, MatMul+Add, Relu, BN directly after conv, Add of two equal shapes, AveragePool without counted padding, Flatten+Gemm | accepted, 35 to 40 dB against ONNX Runtime |
| LeakyRelu, Sigmoid, Mul, Transpose, Cast, Concat of activations, group conv 1<g<C, ceil_mode=1, ReduceMean over channels | refused: `NotImplementedError`, traceback, exit code 1, no file written |
| Conv-Relu-**BatchNorm**; Conv-Relu-**Add(constant)** | **accepted, wrong**: 6.4 dB / 8.4 dB (lead 2) |
| AveragePool with `count_include_pad=1` (torch default) after Relu | **accepted, wrong**: 6.9 dB; 39.0 dB with =0 (lead 3) |
| Add with broadcasting [1,8,16]+[1,8,1] | **accepted**, C reads outside the tensor: 10.0 dB, golden 34.5 dB (lead 5) |
| Softmax over the channel axis of a spatial tensor | **accepted, wrong** (one softmax over all elements): 0.6 dB |
| MaxPool with `dilations=[3]` | **accepted**, attribute ignored, wrong output size (120 instead of 104 values) |
| Add of a constant along the length axis | **accepted, wrong** if L = C: 1.9 dB (taken as channel bias) |
| Flatten + Gemm residual (Add of two flat tensors) | **accepted, wrong**: 4.8 dB; the golden model crashes |
| Unsqueeze/Gather/Concat/Cast of a constant | **accepted**; value replaced by `[1,-1]` (frontend.py:152-154): 1.3 dB for a 2-channel bias |
| ArgMax with more than 127 classes | **accepted**, index cut to int8: class 295 returned as 39 (codegen.py:127) |
| Dynamic dimension (not batch) | **accepted** as length 1, no message (frontend.py:107-108) |
| Second graph output without `--early-exit` | dropped, no message (codegen.py:132) |
| `--int4-weights` with an unknown name | ignored, exit 0 (quantize.py:142; `--bitplane` does check, :199-203) |
| `--name` that is not a C identifier | exit 0, but the .c includes a header name that does not exist (api.py:43 against codegen.py:31) |
| no `--calib` | warning, random N(0,1) calibration (cli.py:32) |

### 1.4 nrvcc: C forms
Accepted (FACT, code): `for` nests up to 6 deep with constant step, bounds free of calls, around one or more `s += a[..]*b[..]`; indices linear in the
loop variables; int8/uint8/int16 factors; int32/int64 sums; anything around the sum except control flow. Refused with a sentence: `if/while/break/return`,
pointer walking, `%` or `&` in an index, triangular bounds, local arrays or pointers, three factors, `(x - z)*w`, preprocessor lines inside, C++.
21 refusals are tested (`run_tests.py`). Refusals do not fail the build: `--strict` exists, the Makefile does not use it.

### 1.5 Is the CPU-or-array decision visible?
- Build time: nrvcc prints "offloaded" / "NOT offloaded". FACT: it also prints "offloaded" (and passes `--strict`) for `float` and `uint32_t` sums, which can never leave the CPU (types are resolved later by `_Generic`, `NRV_NONE`).
- Run time: only by calling `nrv_explain()` or `nrv_last()`; both describe the *last* call only. No log, counter or per-loop report.
- Networks: `nrvc` prints a tiling report for the **legacy** N x N NPU for every model, whatever backend is linked (`tiling.py`, `on_npu=True`).

### 1.6 Examples (21 in `sdk/examples`; README.md:72 and sdk/README.md:264 say 19)
| Example | Test on RTL | In CI (`--quick`)? |
|---|---|---|
| hello_printf, blink, timer_interrupt, seg7_counter, npu_matvec_selftest, dht_anomaly (CPU + legacy NPU), uart_echo, button_led, hw_selftest, pmu_wfi_selftest, sensors_selftest, nrv_hello, kws_speech, power_monitor, always_on_vibration (2 variants) | `sdk/sim/run_all.sh` | yes |
| nrv_cookbook | run_all.sh and run_cookbook.sh | yes (own CI step) |
| nrv_pragma | run_all.sh:116 | built for LiteX only, not run |
| **irq_stress, energy_bench**, vmm_adaptive_demo, kws_speech USE_ARRAY=1, always_on_vibration VMM=1 | run_all.sh inside `SKIP_NPU_V2 != 1` (:88, :98) | **no** (not even compiled) |
| vibration_ee | only `run_all_tests.sh --long` | **no** |
| Arduino Blink, SerialEcho | suite 6, if arduino-cli is installed | no (CI does not install it) |
| Arduino NRV library: MatrixVector, SmoothSensor | none (docs/TESTING.md: by hand) | no |

## 2. Interfaces and contracts

| Contract | Owner | Copies / users | Checked? |
|---|---|---|---|
| Register map | `sdk/soc/neuralrv.json` -> `gen_regs.py` -> `neuralrv_regs.h`, SVD, REGISTERS.md | Arduino copies | `--check` in suite 7; up to date (run by me) |
| NPU v2 registers, CFU macros | `rtl/npu_v2/nrv_vmm_regs.h` | `sdk/include/` | cmp in suite 7; equal |
| Requantisation, INT4 packing, hooks | `docs/CONTRACTS.md` 1, 2, 5, 6 | `qmath.py`, `golden.py`, `nrv_nn.*` | host tests |
| Hook `nrv_backend_conv` (3rd hook) | only `nrv_nn.h:125` | **missing** in CONTRACTS.md 6 and compiler/README.md, which say two hooks | no |
| `nrv_nest_t`: "with add = 0 every output index must address a different y" | `nrv_core.h:51` | generated by nrvcc, which does **not** check it (lead 1) | no |
| SDK copy for Arduino | `arduino/sync_sdk.py`, `sync_litex.py` | about 100 duplicated files | partly (lead 10) |
| Model C against its qgraph | `regen.py` | 19 committed models | not by a test; all 19 .c/.h equal regenerated text (run by me) |

ABI: `rv32im_zicsr`, `ilp32`; no compiler back end of its own, stock GCC. Custom instructions: own core uses custom-0 (0x0B) S-type funct3 0-2 =
DMA start / wait / swap (`nrv_dma.h:42-48`); LiteX CFU uses the **same opcode** R-type funct3 0.. (`nrv_vmm_regs.h:112-128`), so a binary for one CPU
means something else on the other (INFERENCE: no run-time guard exists). No `.c` file outside the headers uses the DMA instructions; libnrv uses registers.

Error codes: nrvc = Python exceptions; nrvcc = exit 1 only with `--strict` or a misplaced pragma; libnrv = 0, -1 ARG, -2 OVERLAP, -3 HW with
`nrv_strerror()`; SDK drivers = undocumented -1 / -10; `nrv_nn` functions return void. `nrv_nn_backend.c:11` drops the libnrv return value.

Versions: release v0.5.0, nrvc 0.2.0, Arduino platform 0.1.0, NRV library 1.0.0; libnrv, nrvcc and the SDK have no version macro (grep). No API stability rule.
Python packages are lower bounds only (`requirements.txt`), CI installs apt and pip packages unpinned (ci.yml:21-36); only the Arduino toolchain is pinned (14.2.0-3).

Reproducibility (FACT, measured): `hello_printf` and `nrv_pragma` built twice: same path -> identical ELF; different build path -> identical
.bin, .imem.hex, .dmem.hex, different ELF/.lst (debug paths). nrvc with 4 hash seeds -> identical .c, .h, report and pickle.
Not tested: another machine or ONNX Runtime version (calibration ranges are float results).

## 3. Build and test commands

| Command | Checks | Needs | run_all_tests | CI |
|---|---|---|---|---|
| `python compiler/tests/run_all.py` | requant 200 k cases, 5 op models, 6 bit-plane models: host C == golden | numpy, onnx, onnxruntime, torch, gcc | suite 4 | yes |
| `... run_all.py --with-models` | training + reports of 3 models | long | no | no |
| `python sw/nrv/tests/run_tests.py [--cases N]` | libnrv fuzz on 9 modelled chips, C/C++ API, nrvcc, 21 refusals | gcc | suite 9 | yes |
| `bash sdk/sim/run_all.sh` | examples on the RTL | riscv gcc, verilator | suite 2 | partly |
| `bash sdk/sim/run_cookbook.sh` | 12 jobs C against library | same | in suite 2 | yes |
| `make -C sdk APP=... ` / `make -C sdk examples` | build one / all 21 | riscv gcc | no | no |
| `cmake -S sdk -B ... ` | nothing (lead 7) | cmake | no | no |
| `python sdk/soc/gen_regs.py --check` + cmp | copies in sync | python | suite 7 | yes |

My small runs: `test_ops.py` all pass (cnn1d: **19.5 dB, 89/100 top-1**, others 29.7 to 48.8 dB); `run_tests.py --cases 150`: refusals, fuzz, C, C++, nrvcc
pass, the last step (`--auto`) was cut off by my 120 s limit, so I have no result for it.

## 4. What does not exist
- An accuracy check in the compiler tests: SNR and top-1 are printed, never compared with a limit (`test_ops.py:122-123`).
- A shape or axis check after import; a comparison of the quantised model with the float model inside `nrvc`.
- ONNX to RTL in one test; a test that committed model C equals `regen` output.
- Header dependency tracking (`-MMD`) in `sdk/Makefile`; any test of the CMake build.
- Percentile/KL calibration, QAT in the compiler, multi-input, batch > 1, Concat, Mul, sigmoid/tanh, RNNs, in-place buffers (documented in compiler/README.md).
- A debug or trace mode of the runtime decision; an ABI or version check between generated C and `nrv_nn`; a lock file or container for the tools.
- `sdk/drivers/backend_vmm.c`, named in CONTRACTS.md 6 (the file is in `sdk/examples/always_on_vibration/`); `sdk/examples/nrv_bench`, named as the origin of the cost tables (`nrv_hw.c:168`; only `litex/sw/nrv_bench` exists).

## 5. Leads for Phase 1
1. **nrvcc silently changes results when a loop does not appear in the output index.** `nrvcc.py:770-772` checks only the inner loops; a loop with output
   stride 0 becomes part of the sum (`nrv_core.c:238`). Verified on the array model, automatic mode: `for (rep<10) { C = A*B }` gives C x 10; `y[i+j] = s`
   also differs. `--auto` translates the same nest without any pragma (report seen, not executed). `nrv_check(1)` reports 0 errors, because it recomputes the same wrong nest. Contradicts nrvcc.py:22 "the program always computes the same
   numbers". Not verified: RTL. Proof: `/tmp/p0/12/cc/r.c, rd.c, k.c, drv.c`; then add those nests to `tests/loops.c`.
2. **nrvc folds BatchNorm and constant Add through an already fused Relu** (`frontend.py:212-223`, `:231-239`; no test of `prod.clamp`). Verified: 6.4 / 8.4 dB
   instead of about 39. Contradicts compiler/README.md ("only when it directly follows conv/fc"). Check whether any trained model has this order.
3. **AveragePool with counted padding adds raw 0 instead of the zero point** (`nrv_nn.c:294-316`, same error in `golden.py:72-82` and `:291-300`). Verified: 6.9 against
   39.0 dB. The project's own cnn1d test contains it (`test_ops.py:38`): same seed, flag on 21.7 dB and 80/100 top-1, flag off 42.8 dB and 97/100. No committed model uses it (43 of 43 pools have the flag 0).
4. **C and golden model share assumptions, so "bit-exact" does not mean "correct".** Leads 2 and 3 pass every existing test. Proof: assert a minimum SNR per model.
5. **More accepted-but-wrong graphs** (table 1.3): broadcast Add reads outside the tensor (`frontend.py:227-230`), Softmax axis (`:331-333`), MaxPool dilations (`:267-285`),
   constants replaced by `[1,-1]` (`:152-154`), dynamic size = 1 (`:107-108`), flat residual, ArgMax above 127, dropped outputs. All verified on the host.
6. **Array failure inside a `+=` nest corrupts the result.** libnrv returns -3 with y partly updated (`nrv_core.c:1574`); nrvcc code treats every value <= 0 as "not
   done" and adds everything again (`nrvcc.py:788`). Verified with the model's `fail_after`. Contradicts PORTING.md ("repeats the job in C and the program continues").
7. **CMake build broken for 4 of its 12 examples** (pmu_wfi_selftest, power_monitor, sensors_selftest, vmm_adaptive_demo): `sdk/CMakeLists.txt:35-37` lists 7 of 13 drivers. Verified
   (ninja, undefined references). Line 3 promises every example.
8. **Stale objects after header changes.** `sdk/Makefile:141` depends only on `sdk/include/*.h`. Verified in a private copy: after a change of `sw/nrv/nrv_loops.h` and
   `nrv_core.h`, 0 files are rebuilt. Same rule for `nrv_nn.h` and generated model headers (INFERENCE). Risk: wrong measurements.
9. **CI does not cover the array path of real applications**: irq_stress (the regression for the MRET fix with array jobs), energy_bench and vibration_ee are neither built nor run
   (`run_all_tests.sh:66`, `run_all.sh:98`). irq_stress is the only test that commit a090c93 (MRET fix) added.
10. **The "sync" suite can hide stale copies.** With arduino-cli present, suite 6 runs `sync_sdk.py` first (`run_all_tests.sh:113`) and suite 7 then compares. It never checks startup, ld, tools, or the
    whole `cores/neuralrv_litex`. All copies are equal today (diff by me).
11. **Misleading "offloaded" message** for types that always run in C (section 1.5). Verified with float and uint32_t; `--strict` returns 0.
12. **Cost tables have no reproducible origin** (`nrv_hw.c:168` names a missing program), and they decide CPU or array. Proof: compare `estimate` and `cycles` per cookbook job on the RTL.
