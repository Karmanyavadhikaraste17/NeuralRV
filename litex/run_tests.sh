#!/usr/bin/env bash
# =============================================================================
# litex/run_tests.sh -- quick regression for the LiteX main platform (< 10 min, ~2-4 min typical)
#
#   1. SDK TARGET=litex: blink, hello_printf, button_led, uart_echo, timer_interrupt build for
#      BOARD=sim, de2_115, arty (and the own-core build of blink still works)
#   2. Arduino: Blink compiles for 'NeuralRV LiteX (DE2-115)', '(Arty A7)', '(litex_sim)' with the
#      exact boards.txt/platform.txt recipes (litex/arduino_compile_check.py)
#   3. litex_sim (Verilator, nrv_soc = VexRiscv full+cfu + npu_v2 bus + CFU): hello_printf prints
#      the expected UART text and exits 0; blink toggles the GPIO LEDs
#   4. Board projects: DE2-115 Quartus project and Arty A7 Vivado script are generated (no
#      vendor tools), contain the npu_v2 RTL of both ports, and use only relative paths
#   FULL=1 also re-runs the CWRU whole-model coupling benchmark (sim/run_cwru.py, ~10 min)
#
# Exit status 0 = all pass. Needs: python3 + litex + verilator + riscv64-unknown-elf-gcc.
# =============================================================================
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/.." && pwd)
SDK=$REPO/sdk
T=${TMPDIR:-/tmp}/nrv_litex_tests.$$
mkdir -p "$T"
PASS=0; FAIL=0
ok()   { echo "PASS  $*"; PASS=$((PASS+1)); }
bad()  { echo "FAIL  $*"; FAIL=$((FAIL+1)); }

# ---- 1. SDK builds --------------------------------------------------------------------------
for app in blink hello_printf button_led uart_echo timer_interrupt; do
  for b in sim de2_115 arty; do
    if make -s -C "$SDK" TARGET=litex BOARD=$b APP=examples/$app BUILD_ROOT="$T/sdkbuild" >"$T/mk_${app}_$b.log" 2>&1 \
       && [ -f "$T/sdkbuild/litex_$b/$app/$app.bin" ]; then ok "sdk litex $b $app"; else bad "sdk litex $b $app ($T/mk_${app}_$b.log)"; fi
  done
done
if make -s -C "$SDK" APP=examples/blink BUILD_ROOT="$T/sdkown" >"$T/mk_own.log" 2>&1; then ok "sdk own-core blink unaffected"; else bad "sdk own-core blink"; fi

# ---- 2. Arduino ------------------------------------------------------------------------------
for b in litex_de2_115 litex_arty litex_sim; do
  if python3 "$HERE/arduino_compile_check.py" --board $b --build-path "$T/ard_$b" >"$T/ard_$b.log" 2>&1; then
    ok "arduino Blink -> $b"; else bad "arduino Blink -> $b ($T/ard_$b.log)"; fi
done

# ---- 3. litex_sim ----------------------------------------------------------------------------
SIM=$HERE/sim/nrv_soc_sim.py
run_sim() {  # name bin seconds  -> $T/sim_<name>.log ; runs in its own process group
  local n=$1 bin=$2 secs=$3
  setsid python3 "$SIM" --ram-init "$bin" --output-dir "$T/sim_$n" >"$T/sim_$n.log" 2>&1 &
  local pid=$!
  for _ in $(seq 1 "$secs"); do
    sleep 1
    kill -0 $pid 2>/dev/null || break
    [ "$n" = blink ] && [ "$(grep -c 'gpio_out' "$T/sim_$n.log")" -ge 6 ] && break
  done
  kill -- -$pid 2>/dev/null; wait $pid 2>/dev/null
}
run_sim hello "$T/sdkbuild/litex_sim/hello_printf/hello_printf.bin" 400
if grep -q "Hello from NeuralRV!" "$T/sim_hello.log" && grep -q "sum of squares 1..10 = 385" "$T/sim_hello.log" \
   && grep -q "\[nrv\] exit(0)" "$T/sim_hello.log"; then ok "litex_sim hello_printf (UART + exit 0)"
else bad "litex_sim hello_printf ($T/sim_hello.log)"; fi
run_sim blink "$T/sdkbuild/litex_sim/blink/blink.bin" 400
nio=$(grep -c "gpio_out" "$T/sim_blink.log")
if grep -q "blink: LEDG" "$T/sim_blink.log" && [ "$nio" -ge 6 ]; then ok "litex_sim blink ($nio LED changes)"
else bad "litex_sim blink ($nio LED changes, $T/sim_blink.log)"; fi

# ---- 4. board projects -----------------------------------------------------------------------
gen_board() {  # script dir projfile
  local s=$1 d=$2 pf=$3
  if python3 "$HERE/boards/$s" --output-dir "$T/$d" >"$T/$d.log" 2>&1 && [ -f "$T/$d/gateware/$pf" ] \
     && grep -q "src/nrv_vmm_axil.v" "$T/$d/gateware/$pf" && grep -q "src/nrv_cfu_top.v" "$T/$d/gateware/$pf" \
     && ! grep -qE "(/home/|/tmp/|/mnt/)" "$T/$d/gateware/$pf"; then ok "board $d: $pf (npu_v2 both ports, relative paths)"
  else bad "board $d ($T/$d.log)"; fi
}
gen_board de2_115_nrv.py de2  terasic_de2_115.qsf
gen_board arty_nrv.py    arty digilent_arty.tcl

# ---- optional: whole-model coupling benchmark ------------------------------------------------
if [ "${FULL:-0}" = 1 ]; then
  if (cd "$HERE/sim" && python3 run_cwru.py --build-dir "$T/cwru" >"$T/cwru.log" 2>&1); then ok "cwru_bench all couplings bit-exact"
  else bad "cwru_bench ($T/cwru.log)"; fi
fi

echo "litex/run_tests.sh: $PASS passed, $FAIL failed  (logs: $T)"
[ "$FAIL" = 0 ] && rm -rf "$T"
[ "$FAIL" = 0 ]
