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

# NPU v2 (adaptive VMM) SoC build: same RTL with `define NRV_NPU_V2
if [ "${SKIP_NPU_V2:-0}" != 1 ]; then
  name=vmm_adaptive_demo
  if make -s -C "$SDK" APP="examples/$name" BUILD_ROOT="$B" > "$LOG/$name.build" 2>&1 && \
     NRV_NPU_V2=1 bash "$HERE/run_example.sh" "$B/$name/$name.imem.hex" 6000000 > "$LOG/$name.log" 2>&1 && \
     grep -q "VMM DEMO PASSED" "$LOG/$name.log"; then
    echo "PASS  $name (SoC built with NRV_NPU_V2)"
  else echo "FAIL  $name (see $LOG/$name.log)"; fail=$((fail+1)); fi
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
