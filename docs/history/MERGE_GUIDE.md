# MERGE_GUIDE: bringing the v3 zip into your GitHub repo (Windows PC)

These instructions are for the student and for his AI assistant (Antigravity) on the Windows PC.
Run every command in **Git Bash**, from the repository root. Quote every path that contains a space
(`"C:/recent project/..."`).

## 0. The situation

| | contents |
|---|---|
| **Your GitHub `main`** | `963ba67` + your commit `de18307`. That is the **v2 zip content** plus your own fixes: (a) Windows drive-colon/space path fixes in `sdk/Makefile`, `sdk/examples/dht_anomaly/app.mk` and `sdk/examples/vibration_ee/app.mk`; (b) `_O_BINARY` stdin/stdout fixes under `_WIN32` in `compiler/tests/test_qmath.py` and `compiler/tests/harness.py`; (c) your M9K fixes in `rtl/data_mem.v`, `rtl/npu_local_ram.v`, `synth/NeuralRV_DE2_115.qsf` and `sdk/tools/flash_jtag.py`; (d) your docs `docs/BOARD_STEPS_QUARTUS.md` (edited) and `docs/V1_VS_V2_DIFFERENCES_AND_AUDIT.md` (new); (e) `.gitignore` entries for `synth/output_files/` and `archive/synth_v1_de2115/`. Your local branch `v1-full-history` and tag `v1-pre-v2-backup` hold the old history. Keep them, and never push them: they contain multi-GB `.vcd` files. |
| **The v3 zip** | A folder with its own `.git`. Its history **starts at the v2 baseline**, then adds the wave-3 commits: NPU v2.1 bit-plane, CWRU flagship study, WFI/PMU/sensors/always-on app, energy kit, Quartus M9K fixes re-implemented, `docs/QUARTUS_RESULTS.md` with your 4 runs, the LiteX platform, the Tiny Tapeout v2.1 package, `papers/`, this guide and `PROJECT_STATUS.md`. v3 deletes no file that v2 had. |

The two histories are **unrelated** (different root commits). So do not do a normal `git merge`.
Use the method below: take every file from v3, then re-apply *only your own changes* with a 3-way
file merge. Your GitHub history stays linear, and none of v3's history (or any large file) is pushed.

## 1. Prepare (5 min)

```bash
cd "C:/recent project/NeuralRV"            # your repo; adjust the path
git status                                  # must say "nothing to commit, working tree clean"
git switch main && git pull --ff-only
git tag pre-v3-merge                        # safety point; `git reset --hard pre-v3-merge` undoes everything
git switch -c merge-v3
```

Unzip v3 to a separate folder **outside** your repo, for example `C:/nrv_v3/neuralrv`. Then:

```bash
git remote add v3 "C:/nrv_v3/neuralrv"
git fetch v3
git branch -r | grep v3                     # note the branch name: v3/master or v3/main
V3=v3/master                                # <- use the name you saw
git log --oneline $V3                       # newest first; the oldest commits are the v2 baseline
```

## 2. Find the v2 baseline commit inside v3 (= what your `de18307` started from)

The v2 baseline is the v3 commit whose tree is closest to your `main`. In the history that produced
v3 it is the commit titled **"Add research reports"** (`e3d37a1`). Check it, because the hash in the zip may differ:

```bash
for c in $(git rev-list $V3); do
  printf "%s %s\n" "$(git diff --shortstat $c main -- . ':!archive' ':!docs/V1_VS_V2_DIFFERENCES_AND_AUDIT.md' | awk '{print $1}')" "$(git log -1 --format='%h %s' $c)"
done | sort -n | head -3
B=<hash with the smallest number of changed files>
git diff --stat $B main                     # should list ONLY your ~12 files (+ archive/, your doc)
```

If `git diff --stat $B main` shows files you do not recognise, stop and look at them before going on.
Save a backup of your changes:

```bash
git diff $B main > ../my_changes_vs_v2.patch
git diff --name-only $B main > ../my_changed_files.txt
```

## 3. Take every file from v3

```bash
git checkout $V3 -- .          # overwrites tracked files with v3 versions, adds new files.
                               # Files that exist only in your repo (archive/, your new doc) are untouched.
git status --short | head -50  # many "M" and "A" entries: expected
```

## 4. Re-apply your own changes (3-way merge per file)

Define a helper once per shell. It merges *your* version (`main`) and *v3's* version (now in the working
tree) against the common v2 base `$B`:

```bash
m3() {  # usage: m3 path/to/file
  f="$1"; t=$(mktemp -d)
  git show "$B:$f"   > "$t/base"   2>/dev/null || : > "$t/base"
  git show "main:$f" > "$t/ours"
  cp "$f" "$t/theirs"
  git merge-file -L mine -L v2 -L v3 -p "$t/ours" "$t/base" "$t/theirs" > "$f"
  echo "$f: $? conflict(s)"; rm -rf "$t"; }
```

Go through the table. "conflicts" means `<<<<<<< mine ... ======= ... >>>>>>> v3` markers that you
must edit by hand.

| File | Action | Why / what to check |
|---|---|---|
| `rtl/data_mem.v` | **take v3** (nothing to do: step 3 already did it) | v3 re-implements your M9K fix under the **same** `NEURALRV_QUARTUS_BRAM` define: 4 byte-lane banks, `<hex>.lane0..3` init files |
| `rtl/npu_local_ram.v` | **take v3** | unconditional synchronous read, same as your fix |
| `synth/NeuralRV_DE2_115.qsf` | **take v3**, then compare with yours: `git diff main -- synth/NeuralRV_DE2_115.qsf` | v3 adds `axi4_pmu_slave.v` and `nrv_clk_gate.v`, without which the build **fails** (the wave-3 RTL needs them), plus commented I2C pins. If your qsf had a device, pin, PLL or `CLK_HZ` change that v3 lacks, copy only those lines over |
| `sdk/tools/flash_jtag.py` | **take v3** | v3 adds the byte-lane MIF updater (`--dmem`) used by the new `make flash-jtag`. If your version fixed a Windows-specific thing (Quartus path, `quartus_cdb` call), re-apply just that hunk: `git diff $B main -- sdk/tools/flash_jtag.py` |
| `sdk/Makefile` | `m3 sdk/Makefile` | v3 changed 2 places (the `-include target.mk` line, `--dmem` in `flash-jtag`); your path fix should merge cleanly |
| `sdk/examples/dht_anomaly/app.mk` | `m3 ...` | v3 only adds `backend_npu_legacy.c` to `EXTRA_SRCS`; keep both |
| `sdk/examples/vibration_ee/app.mk` | `m3 ...` | same |
| `sdk/examples/always_on_vibration/app.mk` | **new in v3: apply your path fix by hand** | it uses `$(abspath ...)` for `NRV_SW` and `NRV_MODEL_DIR`, exactly like the other two. Make the same edit you made in `dht_anomaly/app.mk` (see `git diff $B main -- sdk/examples/dht_anomaly/app.mk`) |
| `sdk/targets/litex/target.mk` | new in v3; fix only if you build `TARGET=litex` | `LITEX_GEN_INC := $(abspath $(LITEX_BUILD))/...` has the same drive-colon problem |
| `compiler/tests/harness.py` | `m3 ...` | v3 changed the C template (`nrv_exit_info_t info = {0, 0, 0, 0}`) and the NPU build line; keep your `_O_BINARY` block on top |
| `compiler/tests/test_qmath.py` | `m3 ...` | v3 did not change it; your version comes back cleanly |
| `compiler/tests/test_bitplane.py` | **new in v3: add your `_O_BINARY` fix by hand** | it embeds a C `main()` that `fread`s stdin and `fwrite`s stdout (lines ~30-45), so it will truncate on Windows exactly like the other two. Copy the same `#ifdef _WIN32 ... _setmode(_fileno(stdin), _O_BINARY); _setmode(_fileno(stdout), _O_BINARY); #endif` lines into its template. Note that the template is a Python `%`-format string: a literal `%` must be written as `%%` |
| `docs/BOARD_STEPS_QUARTUS.md` | `m3 ...`, keep **your** text where the two conflict | v3 also edited it (results table, 50 MHz section, DMEM lanes). Keep your board steps and add v3's new paragraphs |
| `docs/V1_VS_V2_DIFFERENCES_AND_AUDIT.md` | **keep yours** (v3 does not have it) | add one line at the top: "v3 changes: see docs/QUARTUS_RESULTS.md, PROJECT_STATUS.md" |
| `docs/QUARTUS_RESULTS.md` | take v3 | it already contains **your 4 Quartus runs** (legacy 25/50 MHz, NPU v2.0, CACHE_SETS=256). Add new runs as rows 5+ |
| `.gitignore` | `m3 .gitignore`, and if it conflicts, keep **both** sides (union) | yours adds `synth/output_files/`, `archive/synth_v1_de2115/`; v3 keeps `!models/*/build/` (the compiled models **must** stay tracked) |
| any other file in `../my_changed_files.txt` | `m3 <file>` | decide case by case |

Then:

```bash
grep -rln '^<<<<<<< mine' sdk compiler docs synth rtl .gitignore   # must print nothing
git add -A
git status --short | grep -v '^ *[MA] ' | head      # anything deleted or odd?
```

**Do not commit build outputs or large files.** Before committing:

```bash
git diff --cached --stat | tail -1
git diff --cached --name-only | xargs -I{} sh -c 'test -f "{}" && du -k "{}"' | sort -rn | head
# nothing above ~1 MB. Must NOT be staged: *.vcd, *.fst, synth/output_files/, synth/db/, *.sof, *.pof,
# sdk/build/, build/, obj_dir/, gcc-toolchain/, gcc.zip, archive/synth_v1_de2115/ outputs, CWRU raw .mat files
```

If something large shows up, run `git rm --cached <file>` and add it to `.gitignore`.

## 5. Verify on Windows (before committing)

Use a clean build tree: `make -C sdk clean`.

1. **Generated headers in sync**
   ```bash
   python sdk/soc/gen_regs.py --check
   cmp rtl/npu_v2/nrv_vmm_regs.h sdk/include/nrv_vmm_regs.h && echo SAME
   ```
2. **SDK: all 15 examples** (v3 adds `pmu_wfi_selftest`, `power_monitor`, `sensors_selftest`,
   `always_on_vibration` to your 11):
   ```bash
   make -C sdk examples                                            # every example, stops at the first failure
   make -C sdk APP=examples/dht_anomaly USE_NPU=1
   make -C sdk APP=examples/vibration_ee USE_NPU=1
   make -C sdk APP=examples/always_on_vibration
   make -C sdk APP=examples/always_on_vibration CASCADE=1
   make -C sdk APP=examples/always_on_vibration CASCADE=1 VMM=1
   ```
   Each must produce `.elf/.imem.hex/.imem.mif/.bin` with 0 errors. A path error that contains `C:`
   means an `abspath` that still needs your fix.
3. **Compiler tests** (now 3 suites, incl. `test_bitplane`):
   ```bash
   python compiler/tests/run_all.py          # expect qmath 200000/200000, test_ops all PASS, test_bitplane PASS
   ```
   A short-read error or "return 2" in `test_bitplane` means the `_O_BINARY` fix is missing there.
4. **Quartus recompile.** The RTL changed since your 19 Dec runs (PMU, WFI clock enable, I2C pins,
   NPU v2.1). Build the firmware first: `scripts/build_sim_fw.sh build/fw`. Then compile three
   configurations and compare each with your numbers in `docs/QUARTUS_RESULTS.md`:

   | run | qsf settings | compare with | expect |
   |---|---|---|---|
   | 5 | legacy NPU, `CLK_HZ 25000000` | run 1: 15,186 LEs, 115 M9K, +12.722 ns, Fmax 52.37 MHz | a few hundred LEs more (PMU); **M9K about 115** (if M9K drops and LEs explode, block RAM inference broke: check the `NEURALRV_QUARTUS_BRAM` macro line); slack > 0 |
   | 6 | legacy NPU, `CLK_HZ 50000000` | run 2: +1.721 ns, 54.71 MHz | slack must stay **positive**; if it goes negative, 50 MHz is no longer supported, so note it |
   | 7 | NPU v2.1: uncomment `VERILOG_MACRO "NRV_NPU_V2=1"`, `CLK_HZ 25000000` | run 3 (v2.0): 20,032 LEs, 121 M9K, 40 mults, Fmax 42.64 MHz | the v2.1 default has `PIPE_RECOMB=1`, so **Fmax should rise** above 42.6 MHz. LEs may rise: the per-channel tables with reset are flip-flops (about 2.3 k FF at MAXOUT=16), see `sim/npu_v2/RESULTS_v2_1.md` §5, item 6 |

   For each run record LEs, registers, M9K, memory bits, 9-bit multipliers, setup/hold slack at slow
   85C, Fmax at slow 85C/0C, and PowerPlay (mark it *vectorless*). Add rows 5-7 to
   `docs/QUARTUS_RESULTS.md`. Check *Fitter > RAM Summary*: the caches, DMEM and NPU RAM must be M9K.
5. **Board (when available):** flash `hw_selftest` and expect `NRV OK`, LEDG[3:0] = 0xF and
   `00005678` on the 7-segment display. Then `make -C sdk APP=examples/pmu_wfi_selftest flash-jtag`.

## 6. Commit and push

```bash
git commit -m "Merge NeuralRV v3 (NPU v2.1, CWRU flagship, PMU/WFI, LiteX, TT v2.1, papers) + Windows fixes"
git push -u origin merge-v3
```

Open a pull request `merge-v3 -> main` on GitHub, read the diff once, then merge it (fast-forward or
squash). Do **not** push `v1-full-history`, the tag `v1-pre-v2-backup`, or the `v3` remote's branches.
When you are done: `git remote remove v3`.

## 7. If something goes wrong
* Undo everything: `git switch main && git branch -D merge-v3 && git reset --hard pre-v3-merge`.
* A file is wrong after the merge: `git checkout $V3 -- <file>` (v3 version) or `git checkout main -- <file>` (yours).
* Your original diff is in `../my_changes_vs_v2.patch` (`git apply --3way ../my_changes_vs_v2.patch` re-applies it).

### Alternative: real merge with unrelated histories (not recommended)
`git merge --allow-unrelated-histories -X theirs $V3` imports v3's commits and resolves every add/add
conflict in v3's favour. You then still have to re-apply your changes with `m3` (section 4), and your
history gets a second root. The file method above gives the same tree with a cleaner history.
