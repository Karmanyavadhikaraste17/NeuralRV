#!/usr/bin/env bash
# =============================================================================
# run_all_tests.sh - run EVERY NeuralRV regression and print one summary table.
#
#   ./run_all_tests.sh            all suites (about 6-8 min on a laptop)
#   ./run_all_tests.sh --quick    skip the slowest parts (SDK NPU-v2 demo, Arduino sim)
#   ./run_all_tests.sh --long     also run the full vibration CNN on the SoC (~2-5 min more)
#   ./run_all_tests.sh --strict   a skipped suite counts as a failure; --allow-skip=a,b names exceptions (used by CI)
#
# Suites (each is skipped gracefully when its tool is missing):
#   1 rtl       scripts/run_regression.sh      iverilog, verilator, yosys, riscv gcc
#   1b cpu      sim/cpu_random (random programs against an RV32IM model) and sim/soc_directed (bus, DMA, traps)
#   2 sdk       sdk/sim/run_all.sh             riscv gcc + picolibc/newlib, verilator or iverilog
#   3 npu_v2    sim/npu_v2/run_all.sh --quick  iverilog (+verilator)
#   4 compiler  compiler/tests/run_all.py      python3 + numpy + onnx (+torch for the op tests)
#   5 litex_cfu litex/sim/tb (iverilog)         iverilog
#   6 arduino   arduino-cli compile Blink/SerialEcho (+ Blink on the RTL)
#               set ARDUINO_CLI=/path/arduino-cli (and ARDUINO_CONFIG=cfg.yaml) if not on PATH
#   7 sync      generated files up to date (register headers, NPU v2 header copy, Arduino SDK copy)
#   8 tools     scripts/test_tools.py: elf2hex DMEM lanes, flash_jtag byte-lane MIF update,
#               tools/energy ina226_logger + estimate.py on stored simulation logs
#   9 libnrv    sw/nrv/tests/run_tests.py     python3 + host gcc or clang
#               (on the RTL, with cycle counts: part of suite 2)
# Logs: build/test_all/<suite>.log. Exit status = number of failing suites.
# Works from any directory (paths are relative to this script). Linux / WSL / Git-Bash.
# =============================================================================
set -u
ROOT="$(cd "$(dirname "$0")" && pwd)"
LOG="$ROOT/build/test_all"
mkdir -p "$LOG"
QUICK=0; LONG=0; STRICT=0; ALLOW=""
for a in "$@"; do
  case "$a" in --quick) QUICK=1;; --long) LONG=1;; --strict) STRICT=1;; --allow-skip=*) ALLOW=",${a#*=},";; -h|--help) sed -n 2,28p "$0"; exit 0;; *) echo "unknown option: $a (see --help)"; exit 2;; esac
done
PY="${PYTHON:-python3}"
command -v "$PY" >/dev/null 2>&1 || PY=python
have() { command -v "$1" >/dev/null 2>&1; }
riscv_gcc() { for c in riscv-none-elf-gcc riscv64-unknown-elf-gcc riscv32-unknown-elf-gcc; do have "$c" && { echo "$c"; return 0; }; done; return 1; }

declare -a S_NAME S_RES S_DETAIL S_TIME
nfail=0; skipped=""
add() {  # suite result detail seconds
  S_NAME+=("$1"); S_RES+=("$2"); S_DETAIL+=("$3"); S_TIME+=("$4")
  [ "$2" = FAIL ] && nfail=$((nfail+1))
  if [ "$2" = SKIP ]; then
    skipped="$skipped $1"
    [ $STRICT -eq 1 ] && [[ "$ALLOW" != *",$1,"* ]] && nfail=$((nfail+1))
  fi
  printf '%-10s %-5s %s  (%ss)\n' "$1" "$2" "$3" "$4"
}
run() {  # suite logfile cmd...   -> sets RC, DT
  local name="$1" log="$2"; shift 2
  local t0; t0=$(date +%s)
  echo "---- $name: $*" ; ( cd "$ROOT" && "$@" ) > "$log" 2>&1; RC=$?
  DT=$(( $(date +%s) - t0 ))
}

echo "NeuralRV full test run - $(date '+%Y-%m-%d %H:%M')"
echo

# ---------------------------------------------------------------- 1 rtl
if have iverilog; then
  run rtl "$LOG/rtl.log" bash scripts/run_regression.sh
  sum=$(grep -E "^== Summary" "$LOG/rtl.log" | tail -1)
  p=$(echo "$sum" | sed -E 's/.* ([0-9]+) passed.*/\1/'); f=$(echo "$sum" | sed -E 's/.* ([0-9]+) failed.*/\1/'); s=$(echo "$sum" | sed -E 's/.* ([0-9]+) skipped.*/\1/')
  [ $RC -eq 0 ] && r=PASS || r=FAIL
  add rtl $r "$p passed, $f failed, $s skipped" "$DT"
else add rtl SKIP "iverilog not found" 0; fi

# ---------------------------------------------------------------- 1b cpu
if have iverilog && riscv_gcc >/dev/null; then
  n=600; [ $QUICK -eq 1 ] && n=300
  run cpu "$LOG/cpu.log" bash -c "'$PY' sim/cpu_random/run.py --programs $n; a=\$?; '$PY' sim/soc_directed/run.py; b=\$?; exit \$((a | b))"
  [ $RC -eq 0 ] && r=PASS || r=FAIL
  add cpu $r "$(grep -h 'CPU RANDOM TEST' "$LOG/cpu.log" | sed 's/.*: //; s/, [0-9]* cycles.*//'); $(grep -h 'SOC DIRECTED' "$LOG/cpu.log" | sed 's/.*: //; s/ (.*//') directed cases" "$DT"
else add cpu SKIP "iverilog or RISC-V gcc not found" 0; fi

# ---------------------------------------------------------------- 2 sdk
if riscv_gcc >/dev/null && { have verilator || have iverilog; }; then
  if [ $QUICK -eq 1 ]; then export SKIP_NPU_V2=1; fi
  run sdk "$LOG/sdk.log" bash sdk/sim/run_all.sh
  p=$(grep -c "^PASS" "$LOG/sdk.log"); f=$(grep -c "^FAIL" "$LOG/sdk.log")
  [ $RC -eq 0 ] && r=PASS || r=FAIL
  add sdk $r "$p passed, $f failed (C examples on the RTL)" "$DT"
  grep -h "cycles/inference" "$LOG/sdk.log" | sed 's/^ */           /'
  unset SKIP_NPU_V2
else add sdk SKIP "no RISC-V gcc or no verilator/iverilog" 0; fi

# ---------------------------------------------------------------- 3 npu_v2
if have iverilog; then
  run npu_v2 "$LOG/npu_v2.log" bash sim/npu_v2/run_all.sh --quick
  pr=$(grep -E "^[0-9]+ / [0-9]+ passed" "$LOG/npu_v2.log" | tail -1)
  [ $RC -eq 0 ] && r=PASS || r=FAIL
  add npu_v2 $r "${pr:-see log}" "$DT"
else add npu_v2 SKIP "iverilog not found" 0; fi

# ---------------------------------------------------------------- 4 compiler
if "$PY" -c "import numpy, onnx" >/dev/null 2>&1; then
  run compiler "$LOG/compiler.log" "$PY" compiler/tests/run_all.py
  n=$(grep -cE "ref [0-9]+/[0-9]+" "$LOG/compiler.log")
  [ $RC -eq 0 ] && grep -q "ALL TESTS PASSED" "$LOG/compiler.log" && r=PASS || r=FAIL
  add compiler $r "qmath + $n op-coverage models (ref + NPU-emul, bit-exact)" "$DT"
else add compiler SKIP "python numpy/onnx missing (pip install numpy onnx onnxruntime torch)" 0; fi

# ---------------------------------------------------------------- 5 litex cfu tb
if have iverilog; then
  run litex_cfu "$LOG/litex_cfu.log" bash -c "iverilog -g2012 -o '$LOG/litex_cfu.vvp' litex/sim/tb/tb_nrv_dot4.v litex/rtl/*.v && vvp -n '$LOG/litex_cfu.vvp'"
  grep -q "TEST PASSED" "$LOG/litex_cfu.log" && r=PASS || r=FAIL
  add litex_cfu $r "$(grep -h 'TEST' "$LOG/litex_cfu.log" | head -1)" "$DT"
else add litex_cfu SKIP "iverilog not found" 0; fi

# ---------------------------------------------------------------- 5b litex platform (VexRiscv + npu_v2, litex_sim)
if python3 -c "import litex.soc" 2>/dev/null && have verilator; then
  run litex "$LOG/litex.log" bash litex/run_tests.sh
  [ $RC -eq 0 ] && r=PASS || r=FAIL
  add litex $r "$(grep -h 'litex/run_tests.sh:' "$LOG/litex.log" | tail -1 | cut -d'(' -f1)" "$DT"
else add litex SKIP "LiteX (pip) or verilator not installed" 0; fi

# ---------------------------------------------------------------- 6 arduino
ACLI="${ARDUINO_CLI:-$(command -v arduino-cli || true)}"
if [ -n "$ACLI" ] && [ -x "$ACLI" ] && GCC=$(riscv_gcc); then
  t0=$(date +%s); ok=0; tot=0
  CFG=(); [ -n "${ARDUINO_CONFIG:-}" ] && CFG=(--config-file "$ARDUINO_CONFIG")
  PROPS=(--build-property "compiler.prefix=${GCC%gcc}")
  [ -n "${ARDUINO_CTAGS_DIR:-}" ] && PROPS+=(--build-property "runtime.tools.ctags.path=$ARDUINO_CTAGS_DIR")
  LIBC=picolibc; [ "${GCC}" = riscv-none-elf-gcc ] && LIBC=newlib
  : > "$LOG/arduino.log"
  for sk in Blink SerialEcho; do
    tot=$((tot+1))
    if "$ACLI" "${CFG[@]}" compile --fqbn "neuralrv:rv32:de2_115:libc=$LIBC" "${PROPS[@]}" --warnings all \
         --build-path "$LOG/ard_$sk" "$ROOT/arduino/examples/$sk" >> "$LOG/arduino.log" 2>&1; then ok=$((ok+1)); fi
  done
  if [ $QUICK -eq 0 ] && [ -f "$LOG/ard_Blink/Blink.ino.imem.hex" ] && { have verilator || have iverilog; }; then
    tot=$((tot+1))
    bash "$ROOT/sdk/sim/run_example.sh" "$LOG/ard_Blink/Blink.ino.imem.hex" 40000000 +stop_after=3 >> "$LOG/arduino.log" 2>&1
    grep -q "stop_after=3 GPIO changes reached" "$LOG/arduino.log" && ok=$((ok+1))
  fi
  [ $ok -eq $tot ] && r=PASS || r=FAIL
  add arduino $r "$ok/$tot (compile Blink, SerialEcho; Blink on the RTL)" $(( $(date +%s) - t0 ))
else add arduino SKIP "arduino-cli not found (set ARDUINO_CLI=...)" 0; fi

# ---------------------------------------------------------------- 7 generated files in sync
t0=$(date +%s); msg=""; r=PASS
"$PY" "$ROOT/sdk/soc/gen_regs.py" --check > "$LOG/sync.log" 2>&1 || { r=FAIL; msg="$msg regs-out-of-date(run: python sdk/soc/gen_regs.py)"; }
cmp -s "$ROOT/rtl/npu_v2/nrv_vmm_regs.h" "$ROOT/sdk/include/nrv_vmm_regs.h" || { r=FAIL; msg="$msg sdk/include/nrv_vmm_regs.h!=rtl/npu_v2/nrv_vmm_regs.h"; }
"$PY" "$ROOT/scripts/check_generated.py" >> "$LOG/sync.log" 2>&1 || { r=FAIL; msg="$msg $(grep -h '^STALE' "$LOG/sync.log" | head -3 | tr '\n' ' ')"; }
add sync $r "${msg:- register map, interconnect, Arduino copies, ASIC RTL copies up to date}" $(( $(date +%s) - t0 ))

# ---------------------------------------------------------------- 8 host tools
run tools "$LOG/tools.log" "$PY" scripts/test_tools.py
[ $RC -eq 0 ] && r=PASS || r=FAIL
add tools $r "$(grep -c '^PASS' "$LOG/tools.log") checks (DMEM lanes, MIF updater, energy tools)" "$DT"

# ---------------------------------------------------------------- 9 libnrv (C library) + nrvcc on the host
run libnrv "$LOG/libnrv.log" "$PY" sw/nrv/tests/run_tests.py
[ $RC -eq 0 ] && r=PASS || r=FAIL
add libnrv $r "$(grep -c '^PASS' "$LOG/libnrv.log") groups: random nests on 9 hardware models, C and C++ API, nrvcc" "$DT"

# ---------------------------------------------------------------- optional long ML run
if [ $LONG -eq 1 ] && riscv_gcc >/dev/null; then
  t0=$(date +%s)
  B="$LOG/vib"; make -s -C "$ROOT/sdk" APP=examples/vibration_ee DINIT=0 BUILD_ROOT="$B" > "$LOG/vibration.log" 2>&1
  bash "$ROOT/sdk/sim/run_example.sh" "$B/vibration_ee/vibration_ee.imem.hex" 200000000 \
       +dmem="$B/vibration_ee/vibration_ee.dmem.hex" >> "$LOG/vibration.log" 2>&1
  grep -q "VIBRATION EE PASSED" "$LOG/vibration.log" && r=PASS || r=FAIL
  add vibration $r "$(grep -h 'avg cycles/inference' "$LOG/vibration.log" | sed 's/^\[UART\] //')" $(( $(date +%s) - t0 ))
fi

# ---------------------------------------------------------------- summary
echo
echo "| suite | result | detail | time (s) |"
echo "|---|---|---|---:|"
for i in "${!S_NAME[@]}"; do echo "| ${S_NAME[$i]} | ${S_RES[$i]} | ${S_DETAIL[$i]} | ${S_TIME[$i]} |"; done
echo
echo "tools: $(iverilog -V 2>/dev/null | head -1 | cut -c1-40) | $(verilator --version 2>/dev/null) | $(yosys -V 2>/dev/null | cut -c1-24) | $( (G=$(riscv_gcc) && $G --version | head -1) 2>/dev/null) | $($PY --version 2>&1)"
echo "logs: build/test_all/"
[ -n "$skipped" ] && echo "SKIPPED (not tested):$skipped"
if [ $nfail -ne 0 ]; then echo "$nfail SUITE(S) FAILED"
elif [ -n "$skipped" ]; then echo "ALL SUITES THAT RAN PASSED"
else echo "ALL SUITES PASSED"; fi
exit $nfail
