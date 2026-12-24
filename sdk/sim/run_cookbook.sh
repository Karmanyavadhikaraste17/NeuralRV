#!/usr/bin/env bash
# All five parts of sdk/examples/nrv_cookbook on the simulated chip, with the array (default) or
# without it (NRV_NPU_V2=0). Exit status 0 only if every part prints PASSED.
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
export NRV_NPU_V2="${NRV_NPU_V2:-1}"
B="${BUILD_ROOT:-$ROOT/sdk/build}"
LOG="$B/nrv_cookbook.log"
mkdir -p "$B"
bad=0
for part in ${PARTS:-1 2 3 4 5}; do
    if ! make -s -C "$ROOT/sdk" APP=examples/nrv_cookbook APP_CFLAGS=-DPART=$part BUILD_ROOT="$B" > "$LOG" 2>&1; then
        cat "$LOG"; bad=1; continue
    fi
    bash "$ROOT/sdk/sim/run_example.sh" "$B/nrv_cookbook/nrv_cookbook.imem.hex" 60000000 > "$LOG" 2>&1
    sed -n 's/^\[UART\] //p' "$LOG" | if [ "$part" = 1 ]; then cat; else sed '1,2d'; fi
    grep -q "NRV COOKBOOK PASSED" "$LOG" || bad=1
done
[ $bad = 0 ] && echo "COOKBOOK: ALL PARTS PASSED" || echo "COOKBOOK: FAILED"
exit $bad
