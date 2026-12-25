#!/usr/bin/env bash
# =============================================================================
# run_all.sh - build every example with simulation-friendly delays, run each on
# the RTL and check its output. Exit status = number of failing examples.
#   sim/run_all.sh            (env: RTL_DIR, SIM as in run_example.sh)
# =============================================================================
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SDK="$(cd "$HERE/.." && pwd)"
B="${SIM_APPS:-$SDK/build/simapps}"
LOG="$B/logs"; mkdir -p "$LOG"
PY="${PYTHON:-python3}"
fail=0

# name[@MAKEVAR=val] | APP_CFLAGS | cycles | plusargs | grep pattern that must appear
TESTS=(
 "hello_printf||1000000||Hello from NeuralRV!"
 "blink|-DBLINK_MS=2|2000000|+stop_after=6|LED\[3:0\]=0011"
 "timer_interrupt|-DPERIOD_US=500|3000000||30 ticks, 0 check errors"
 "seg7_counter|-DSTEP_MS=1|400000||\"       5\""
 "npu_matvec_selftest||3000000||self-test PASSED"
 "dht_anomaly|-DSAMPLE_MS=1 -DMAX_SAMPLES=5|8000000||GOLDEN CHECK PASSED"
 "dht_anomaly@USE_NPU=1|-DSAMPLE_MS=1 -DMAX_SAMPLES=5|8000000||GOLDEN CHECK PASSED"
 "uart_echo|-DUSE_RX_IRQ=1|1500000|+uart_in=Hi_NeuralRV\r|you typed 11 chars: HI_NEURALRV"
 "button_led||3500000|+gpio_toggle_mask=100 +gpio_toggle_period=1000000|press #2"
 "hw_selftest||3000000|+uart_in=0123456789ABCDEF|HW SELFTEST PASSED"
 "pmu_wfi_selftest||3000000|+pmu_report|PMU WFI SELFTEST PASSED"
 "sensors_selftest||8000000||SENSORS SELFTEST PASSED"
 "nrv_hello||2000000||y\[0\] = -6111, y\[31\] = -252"
)
for t in "${TESTS[@]}"; do
  IFS='|' read -r label cflags cycles args pat <<< "$t"
  name="${label%%@*}"; mvar=""; bdir="$name"; lname="$name"
  if [ "$label" != "$name" ]; then mvar="${label#*@}"; bdir="$name-npu"; lname="$name-${mvar%%=*}"; fi
  # shellcheck disable=SC2086
  make -s -C "$SDK" APP="examples/$name" $mvar APP_CFLAGS="$cflags" BUILD_ROOT="$B" > "$LOG/$lname.build" 2>&1 \
    || { echo "FAIL  $label (build, see $LOG/$lname.build)"; fail=$((fail+1)); continue; }
  # shellcheck disable=SC2086
  bash "$HERE/run_example.sh" "$B/$bdir/$name.imem.hex" "$cycles" $(printf '%b' "$args") > "$LOG/$lname.log" 2>&1
  if grep -q -- "$pat" "$LOG/$lname.log"; then echo "PASS  $label"; else echo "FAIL  $label (see $LOG/$lname.log)"; fail=$((fail+1)); fi
  grep -h "cycles/inference" "$LOG/$lname.log" 2>/dev/null | sed 's/^\[UART\] /      /' 
done

# ---- real Speech Commands keyword spotter (DS-CNN-32 W4A8, 27 M cycles per clip: Verilator only)
name=kws_speech
if [ "${SIM:-$(command -v verilator >/dev/null 2>&1 && echo verilator || echo iverilog)}" = verilator ]; then
  if make -s -C "$SDK" APP="examples/$name" APP_CFLAGS="-DMAX_CLIPS=1" BUILD_ROOT="$B" > "$LOG/$name.build" 2>&1 && \
     bash "$HERE/run_example.sh" "$B/$name/$name.imem.hex" 40000000 +dmem="$B/$name/$name.dmem.hex" > "$LOG/$name.log" 2>&1 && \
     grep -q "KWS PASSED" "$LOG/$name.log"; then
    echo "PASS  $name (real Speech Commands clip, bit-exact)"
    grep -h "cycles/inference" "$LOG/$name.log" | sed 's/^\[UART\] /      /'
  else echo "FAIL  $name (see $LOG/$name.log)"; fail=$((fail+1)); fi
else echo "SKIP  $name (needs Verilator: 27 M cycles per clip)"; fi

# ---- low power: same WFI/PMU test on the NRV_ASIC build (ICG cells in the core and PMU)
name=pmu_wfi_selftest
if NRV_ASIC=1 bash "$HERE/run_example.sh" "$B/$name/$name.imem.hex" 3000000 +pmu_report > "$LOG/$name-asic.log" 2>&1 && \
   grep -q "PMU WFI SELFTEST PASSED" "$LOG/$name-asic.log" && grep -q "ICG suppressed" "$LOG/$name-asic.log"; then
  echo "PASS  $name (NRV_ASIC build, $(grep -o 'ICG suppressed [0-9]* clock edges' "$LOG/$name-asic.log"))"
else echo "FAIL  $name NRV_ASIC (see $LOG/$name-asic.log)"; fail=$((fail+1)); fi

# ---- energy kit: power_monitor (INA226 model) -> tools/energy/ina226_logger.py
name=power_monitor
if make -s -C "$SDK" APP="examples/$name" APP_CFLAGS="-DIDLE_MS=4 -DWORK_CYCLES=100000 -DNEVENTS=4" BUILD_ROOT="$B" > "$LOG/$name.build" 2>&1 && \
   bash "$HERE/run_example.sh" "$B/$name/$name.imem.hex" 8000000 > "$LOG/$name.log" 2>&1 && grep -q "END,.*,4," "$LOG/$name.log" && \
   "$PY" "$SDK/../tools/energy/ina226_logger.py" --file "$LOG/$name.log" --json "$LOG/$name.json" > "$LOG/$name.energy" 2>&1 && \
   "$PY" -c "import json,sys; r=json.load(open(sys.argv[1])); sys.exit(0 if r['events_used']==4 and r['p_active_mw']>r['p_idle_mw'] else 1)" "$LOG/$name.json"; then
  echo "PASS  $name + ina226_logger ($(grep 'active - idle' "$LOG/$name.energy" | sed 's/  */ /g'))"
else echo "FAIL  $name (see $LOG/$name.log, $LOG/$name.energy)"; fail=$((fail+1)); fi

# ---- always-on vibration (CWRU model, shortened windows: last 64 samples of each window via I2C)
AO="$SDK/examples/always_on_vibration"
AOF="-DSIM_TEST -DSHORT=1 -DFRONTEND=0 -DGAP_MS=0 -DSAMPLE_US=600"
ao_run() {  # label makevars sim-env
  local label="$1" mv="$2" envv="$3" dir
  # shellcheck disable=SC2086
  make -s -C "$SDK" APP=examples/always_on_vibration $mv APP_CFLAGS="$AOF" BUILD_ROOT="$B" > "$LOG/$label.build" 2>&1 \
    || { echo "FAIL  $label (build, see $LOG/$label.build)"; fail=$((fail+1)); return; }
  case "$mv" in *VMM=1*) dir="$B/always_on_vibration-vibnet_cwru_s_bp-vmm";; *CASCADE=1*) dir="$B/always_on_vibration-vibnet_cwru_s_bp";; *) dir="$B/always_on_vibration-vibnet_cwru_s_w4";; esac
  # shellcheck disable=SC2086
  env $envv bash "$HERE/run_example.sh" "$dir/always_on_vibration.imem.hex" 80000000 +dmem="$dir/always_on_vibration.dmem.hex" \
      +adxl_wave="$AO/adxl_wave.hex" +pmu_report > "$LOG/$label.log" 2>&1
  if grep -q "ALWAYS-ON PASSED" "$LOG/$label.log"; then echo "PASS  $label"; else echo "FAIL  $label (see $LOG/$label.log)"; fail=$((fail+1)); fi
  grep -h "summary:\|PMU:\|NPU v2.1 backend" "$LOG/$label.log" | sed 's/^\[UART\] /      /'
}
ao_run always_on_vibration "" ""
ao_run always_on_vibration-cascade "CASCADE=1" ""
if [ "${SKIP_NPU_V2:-0}" != 1 ]; then ao_run always_on_vibration-cascade-vmm "CASCADE=1 VMM=1" "NRV_NPU_V2=1"; fi
"$PY" "$SDK/../tools/energy/estimate.py" --power "$SDK/../tools/energy/power_fpga_de2115.yaml" \
      --from-log "$LOG/always_on_vibration-cascade.log" > "$LOG/energy_estimate.txt" 2>&1 \
  && echo "PASS  tools/energy/estimate.py ($(grep 'per inference' "$LOG/energy_estimate.txt" | cut -c1-90))" \
  || { echo "FAIL  tools/energy/estimate.py (see $LOG/energy_estimate.txt)"; fail=$((fail+1)); }
"$PY" "$SDK/../tools/energy/ina226_logger.py" --selftest > "$LOG/ina226_logger_selftest.txt" 2>&1 \
  && echo "PASS  tools/energy/ina226_logger.py --selftest" \
  || { echo "FAIL  ina226_logger selftest"; fail=$((fail+1)); }

# ---- interrupts, DMA and array together (always run, also with --quick: these guard the worst faults found so far)
guard() {  # label app cflags pass-text what
  local d="$B/$1"
  if NRV_NPU_V2=1 make -s -C "$SDK" APP="tests/$2" NRVCC=1 WERROR=1 APP_CFLAGS="$3" BUILD_ROOT="$d" > "$LOG/$1.build" 2>&1 && \
     NRV_NPU_V2=1 bash "$HERE/run_example.sh" "$d/$2/$2.imem.hex" 30000000 > "$LOG/$1.log" 2>&1 && grep -q "$4" "$LOG/$1.log"; then
    echo "PASS  $1 ($5)"
  else echo "FAIL  $1 (see $LOG/$1.build, $LOG/$1.log)"; fail=$((fail+1)); fi
}
guard irq_stress irq_stress "-DNRV_NO_MRET_PAD" "IRQ STRESS PASSED" "5 interrupt rates during CPU, array and DMA work, all results right"
guard nrv_guards-1 nrv_guards "-DPART=1" "NRV GUARDS PASSED" "DMA and weight memory shared with libnrv, timer restarted in its callback"
guard nrv_guards-2 nrv_guards "-DPART=2" "NRV GUARDS PASSED" "buffer of a float matrix used again"

# the self-tests and the legacy NPU backend on the chip with the NPU v2 (they used the legacy registers there until 25 Dec 2026)
on_v2() {  # app dir cycles pass-text plusargs
  local log="$LOG/$2-on_v2.log"
  if NRV_NPU_V2=1 bash "$HERE/run_example.sh" "$B/$2/$1.imem.hex" "$3" ${5:-} > "$log" 2>&1 && grep -q "$4" "$log"; then echo "PASS  $2 (SoC built with NRV_NPU_V2)"
  else echo "FAIL  $2 on NRV_NPU_V2 (see $log)"; fail=$((fail+1)); fi
}
if [ "${SKIP_NPU_V2:-0}" != 1 ]; then
  on_v2 hw_selftest hw_selftest 3000000 "HW SELFTEST PASSED" +uart_in=0123456789ABCDEF
  on_v2 npu_matvec_selftest npu_matvec_selftest 3000000 "self-test PASSED"
  on_v2 dht_anomaly dht_anomaly-npu 8000000 "GOLDEN CHECK PASSED"
fi

# NPU v2 (adaptive VMM) SoC build: same RTL with `define NRV_NPU_V2
if [ "${SKIP_NPU_V2:-0}" != 1 ]; then
  name=vmm_adaptive_demo
  if make -s -C "$SDK" APP="examples/$name" BUILD_ROOT="$B" > "$LOG/$name.build" 2>&1 && \
     NRV_NPU_V2=1 bash "$HERE/run_example.sh" "$B/$name/$name.imem.hex" 6000000 > "$LOG/$name.log" 2>&1 && \
     grep -q "VMM DEMO PASSED" "$LOG/$name.log"; then
    echo "PASS  $name (SoC built with NRV_NPU_V2)"
  else echo "FAIL  $name (see $LOG/$name.log)"; fail=$((fail+1)); fi

  # libnrv: twelve jobs, C loops against library calls, on the array and on the chip without one
  for v2 in 1 0; do
    lname="nrv_cookbook-v2_$v2"
    if NRV_NPU_V2=$v2 BUILD_ROOT="$B" bash "$HERE/run_cookbook.sh" > "$LOG/$lname.log" 2>&1; then
      echo "PASS  nrv_cookbook ($([ $v2 = 1 ] && echo "with the array: results equal, never slower" || echo "without array: all jobs in plain C"))"
      [ $v2 = 1 ] && grep "x  " "$LOG/$lname.log" | sed 's/^/      /'
    else echo "FAIL  nrv_cookbook NRV_NPU_V2=$v2 (see $LOG/$lname.log)"; fail=$((fail+1)); fi
  done

  # nrvcc: the same plain C file, untouched and translated, must print the same checksums
  name=nrv_pragma; ok=1
  for cc in 0 1; do
    make -s -C "$SDK" APP="examples/$name" NRVCC=$cc BUILD_ROOT="$B" > "$LOG/$name-$cc.build" 2>&1 && \
      NRV_NPU_V2=1 bash "$HERE/run_example.sh" "$B/$name/$name.imem.hex" 9000000 > "$LOG/$name-$cc.log" 2>&1 && \
      grep -q "NRV PRAGMA DONE" "$LOG/$name-$cc.log" || ok=0
    grep -o "checksum *[0-9]*" "$LOG/$name-$cc.log" > "$LOG/$name-$cc.sums"
  done
  if [ $ok = 1 ] && [ -s "$LOG/$name-0.sums" ] && cmp -s "$LOG/$name-0.sums" "$LOG/$name-1.sums"; then
    echo "PASS  $name (#pragma nrv loops, same results as plain C)"
sed -n 's/^\[UART\] \(.*cycles\), .*/      plain C  \1/p' "$LOG/$name-0.log"
    sed -n 's/^\[UART\] \(.*cycles\), .*/      nrvcc    \1/p' "$LOG/$name-1.log"
  else echo "FAIL  $name (see $LOG/$name-*.log)"; fail=$((fail+1)); fi

  # energy_bench: every job as plain C and on the array, same checksums, marker pulses seen
  name=energy_bench; ok=1
  for job in 1 2 3; do for cc in 0 1; do
    l="$LOG/$name-$job$cc"
    make -s -C "$SDK" APP="examples/$name" NRVCC=$cc APP_CFLAGS="-DJOB=$job -DREPS=1 -DNEVENTS=2 -DIDLE_MS=2 -DSYNC_MS=1" BUILD_ROOT="$B" > "$l.build" 2>&1 && \
      NRV_NPU_V2=1 bash "$HERE/run_example.sh" "$B/$name/$name.imem.hex" 9000000 > "$l.log" 2>&1 && \
      grep -q "NRVBENCH DONE" "$l.log" && [ "$(grep -c 'GPIO.*OUT=0x00000020' "$l.log")" = 6 ] || ok=0
    grep -o "checksum [0-9]*" "$l.log" > "$l.sum"
  done; cmp -s "$LOG/$name-${job}0.sum" "$LOG/$name-${job}1.sum" || ok=0; done
  if [ $ok = 1 ]; then echo "PASS  $name (3 jobs, C and array, same results)"
  else echo "FAIL  $name (see $LOG/$name-*.log)"; fail=$((fail+1)); fi

  # keyword spotting network through libnrv
  name=kws_speech
  if [ "${SIM:-$(command -v verilator >/dev/null 2>&1 && echo verilator || echo iverilog)}" = verilator ]; then
    if make -s -C "$SDK" APP="examples/$name" USE_ARRAY=1 APP_CFLAGS="-DMAX_CLIPS=1" BUILD_ROOT="$B" > "$LOG/$name-array.build" 2>&1 && \
       NRV_NPU_V2=1 bash "$HERE/run_example.sh" "$B/$name-array/$name.imem.hex" 40000000 +dmem="$B/$name-array/$name.dmem.hex" > "$LOG/$name-array.log" 2>&1 && \
       grep -q "KWS PASSED" "$LOG/$name-array.log"; then
      echo "PASS  $name USE_ARRAY=1 (bit-exact)"
      grep -h "cycles/inference" "$LOG/$name-array.log" | sed 's/^\[UART\] /      /'
    else echo "FAIL  $name USE_ARRAY=1 (see $LOG/$name-array.log)"; fail=$((fail+1)); fi
  fi
fi

# bootloader v2: stream a random payload with flash_uart.py --emit, expect CRC 'O'
make -s -C "$SDK" APP=../sw/bootloader BUILD_ROOT="$B" > "$LOG/bootloader.build" 2>&1
# deterministic payload whose CRC32 has no 0x00/0x0A/0x0D byte (the TB prints UART
# bytes as text lines, so such a byte would be mangled in the log -> flaky check)
"$PY" - "$B/payload.bin" <<'PYEOF'
import binascii, random, struct, sys
for seed in range(1, 1000):
    d = bytes(random.Random(seed).getrandbits(8) for _ in range(300))
    if not set(struct.pack("<I", binascii.crc32(d) & 0xFFFFFFFF)) & {0, 10, 13}:
        open(sys.argv[1], "wb").write(d); break
PYEOF
"$PY" "$SDK/../tools/flash_uart.py" --emit "$B/stream.bin" "$B/payload.bin" --addr 0x20004000 --no-jump > /dev/null
bash "$HERE/run_example.sh" "$B/bootloader/bootloader.imem.hex" 2500000 +uart_file="$B/stream.bin" > "$LOG/bootloader.log" 2>&1
if "$PY" - "$LOG/bootloader.log" "$B/payload.bin" <<'PYEOF'
import binascii, re, struct, sys
log = open(sys.argv[1], "rb").read().replace(b"\n[UART] ", b"")
m = re.search(rb"R2HK+C(.{4})O", log, re.S)
crc = binascii.crc32(open(sys.argv[2], "rb").read()) & 0xFFFFFFFF
sys.exit(0 if m and struct.unpack("<I", m.group(1))[0] == crc else 1)
PYEOF
then echo "PASS  bootloader (protocol v2, CRC ok)"; else echo "FAIL  bootloader (see $LOG/bootloader.log)"; fail=$((fail+1)); fi
echo "== $fail failing =="
exit $fail
