#!/usr/bin/env bash
# =============================================================================
# NeuralRV NPU v2 - full regression: lint + vectors + Icarus + Verilator
# usage: sim/npu_v2/run_all.sh [--quick] [--no-verilator]   (v2.1: incl. bit-plane tests)
# Exit code 0 only if every test passes.
# =============================================================================
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
RTL="$ROOT/rtl/npu_v2"
TB="$HERE/tb"
BUILD="$HERE/build"
QUICK=0; USE_VL=1
for a in "$@"; do
    case "$a" in
        --quick) QUICK=1 ;;
        --no-verilator) USE_VL=0 ;;
    esac
done
command -v verilator >/dev/null 2>&1 || USE_VL=0
PY=python3
mkdir -p "$BUILD"
SUMMARY="$BUILD/summary.txt"; : > "$SUMMARY"
FAILS=0

# scale of the random regression
if [ $QUICK -eq 1 ]; then
    C_CORE=150; C_RQ=5000; C_CONF=1000; C_AXIL=30; C_CFU=2000; C_BP=1000
else
    C_CORE=1500; C_RQ=50000; C_CONF=5000; C_AXIL=150; C_CFU=20000; C_BP=10000
fi

CORE_SRC="$RTL/nrv_vmm_core.v $RTL/nrv_vmm_row.v $RTL/nrv_icg.v"
ALL_SRC="$CORE_SRC $RTL/nrv_requant.v $RTL/nrv_confidence.v $RTL/nrv_sram_bw.v $RTL/nrv_vmm_axil.v"
CFU_SRC="$RTL/nrv_vmm_cfu.v $RTL/nrv_requant.v $RTL/nrv_confidence.v"
BRIDGE_SRC="$ALL_SRC $RTL/nrv_axi4_to_axil.v $RTL/nrv_vmm_axi4.v"

record() {   # name, log
    local name="$1" log="$2" line
    line=$(grep -h "RESULT" "$log" | tail -1)
    if echo "$line" | grep -q " PASS"; then
        printf "PASS  %-34s %s\n" "$name" "$line" | tee -a "$SUMMARY"
    else
        printf "FAIL  %-34s %s\n" "$name" "${line:-no RESULT line (see $log)}" | tee -a "$SUMMARY"
        FAILS=$((FAILS + 1))
    fi
}

run_icarus() {   # name dir top "iverilog-extra" sources...
    local name="$1" dir="$2" top="$3" extra="$4"; shift 4
    ( cd "$dir" && iverilog -g2005 $extra -o sim.vvp -s "$top" "$@" > ivl_build.log 2>&1 \
        && vvp -n sim.vvp > ivl_run.log 2>&1 ) || true
    [ -f "$dir/ivl_run.log" ] || cp "$dir/ivl_build.log" "$dir/ivl_run.log"
    record "icarus:$name" "$dir/ivl_run.log"
}

run_verilator() {   # name dir top "verilator-extra" sources...
    [ $USE_VL -eq 1 ] || return 0
    local name="$1" dir="$2" top="$3" extra="$4"; shift 4
    ( cd "$dir" && verilator --binary --timing -Wno-fatal -Wno-lint -Wno-style \
        $extra --top-module "$top" -Mdir vobj -o vsim "$@" > vl_build.log 2>&1 \
        && ./vobj/vsim > vl_run.log 2>&1 ) || true
    [ -f "$dir/vl_run.log" ] || cp "$dir/vl_build.log" "$dir/vl_run.log"
    record "verilator:$name" "$dir/vl_run.log"
}

newdir() { rm -rf "$BUILD/$1"; mkdir -p "$BUILD/$1"; echo "$BUILD/$1"; }

echo "=== lint (verilator --lint-only -Wall) ==="
if [ $USE_VL -eq 1 ]; then
    bash "$HERE/lint.sh" > "$BUILD/lint.log" 2>&1
    if grep -q "LINT CLEAN" "$BUILD/lint.log"; then
        printf "PASS  %-34s %s\n" "lint" "all configurations clean" | tee -a "$SUMMARY"
    else
        printf "FAIL  %-34s %s\n" "lint" "see $BUILD/lint.log" | tee -a "$SUMMARY"; FAILS=$((FAILS + 1))
    fi
fi

echo "=== requant ==="
d=$(newdir requant); $PY "$HERE/gen_vectors.py" requant "$d" --count $C_RQ --seed 11
run_icarus requant "$d" tb_requant "" "$TB/tb_requant.v" "$RTL/nrv_requant.v"
run_verilator requant "$d" tb_requant "" "$TB/tb_requant.v" "$RTL/nrv_requant.v"

echo "=== confidence ==="
d=$(newdir conf); $PY "$HERE/gen_vectors.py" conf "$d" --count $C_CONF --seed 12
run_icarus conf "$d" tb_conf "" "$TB/tb_conf.v" "$RTL/nrv_confidence.v"
run_verilator conf "$d" tb_conf "" "$TB/tb_conf.v" "$RTL/nrv_confidence.v"

echo "=== bit-plane equivalence proof (golden model) ==="
d=$(newdir bp_proof)
$PY "$HERE/bp_proof.py" --cases $C_BP --seed 3 > "$d/run.log" 2>&1
record "python:bp_proof" "$d/run.log"

echo "=== core ==="
# adaptive: PIPE_RECOMB=1 / DP_RESET=0 (v2.1 default) with 30 % bit-plane episodes,
# NRV_ASIC with PIPE_RECOMB=0 / DP_RESET=1 (v2.0 timing + reset style), baseline both ways
for N in 4 8; do
    d=$(newdir core_n$N); $PY "$HERE/gen_vectors.py" core "$d" --n $N --count $C_CORE --seed $((20 + N)) --bp 0.3
    run_icarus "core N=$N (BP, pipe)" "$d" tb_core "-Ptb_core.N=$N" "$TB/tb_core.v" $CORE_SRC
    run_verilator "core N=$N (BP, pipe)" "$d" tb_core "-GN=$N" "$TB/tb_core.v" $CORE_SRC
    d=$(newdir core_asic_n$N); $PY "$HERE/gen_vectors.py" core "$d" --n $N --count $((C_CORE / 3)) --seed $((30 + N)) --bp 0.3 --pipe 0
    run_icarus "core N=$N NRV_ASIC nopipe rst" "$d" tb_core "-Ptb_core.N=$N -Ptb_core.PIPE_RECOMB=0 -Ptb_core.DP_RESET=1 -DNRV_ASIC" "$TB/tb_core.v" $CORE_SRC
    run_verilator "core N=$N NRV_ASIC nopipe rst" "$d" tb_core "-GN=$N -GPIPE_RECOMB=0 -GDP_RESET=1 -DNRV_ASIC" "$TB/tb_core.v" $CORE_SRC
    d=$(newdir core_asicp_n$N); $PY "$HERE/gen_vectors.py" core "$d" --n $N --count $((C_CORE / 3)) --seed $((35 + N)) --bp 0.3
    run_icarus "core N=$N NRV_ASIC pipe" "$d" tb_core "-Ptb_core.N=$N -DNRV_ASIC" "$TB/tb_core.v" $CORE_SRC
    run_verilator "core N=$N NRV_ASIC pipe" "$d" tb_core "-GN=$N -DNRV_ASIC" "$TB/tb_core.v" $CORE_SRC
    d=$(newdir core_base_n$N); $PY "$HERE/gen_vectors.py" core "$d" --n $N --count $((C_CORE / 3)) --seed $((40 + N)) --baseline
    run_icarus "core N=$N baseline pipe" "$d" tb_core "-Ptb_core.N=$N -Ptb_core.ADAPTIVE=0" "$TB/tb_core.v" $CORE_SRC
    run_verilator "core N=$N baseline pipe" "$d" tb_core "-GN=$N -GADAPTIVE=0" "$TB/tb_core.v" $CORE_SRC
    d=$(newdir core_base0_n$N); $PY "$HERE/gen_vectors.py" core "$d" --n $N --count $((C_CORE / 3)) --seed $((45 + N)) --baseline --pipe 0
    run_icarus "core N=$N baseline v2.0" "$d" tb_core "-Ptb_core.N=$N -Ptb_core.ADAPTIVE=0 -Ptb_core.PIPE_RECOMB=0 -Ptb_core.DP_RESET=1" "$TB/tb_core.v" $CORE_SRC
    run_verilator "core N=$N baseline v2.0" "$d" tb_core "-GN=$N -GADAPTIVE=0 -GPIPE_RECOMB=0 -GDP_RESET=1" "$TB/tb_core.v" $CORE_SRC
done

echo "=== axi-lite wrapper (legacy + bit-plane jobs) ==="
d=$(newdir axil_n4); $PY "$HERE/gen_axil.py" "$d" --n 4 --jobs $C_AXIL --seed 54 --bp 0.5
run_icarus "axil N=4 BP" "$d" tb_axil "-Ptb_axil.N=4" "$TB/tb_axil.v" $ALL_SRC
run_verilator "axil N=4 BP" "$d" tb_axil "-GN=4" "$TB/tb_axil.v" $ALL_SRC
d=$(newdir axil_n8); $PY "$HERE/gen_axil.py" "$d" --n 8 --maxout 32 --jobs $C_AXIL --seed 58 --bp 0.5
run_icarus "axil N=8 MAXOUT=32 BP" "$d" tb_axil "-Ptb_axil.N=8 -Ptb_axil.MAXOUT=32" "$TB/tb_axil.v" $ALL_SRC
run_verilator "axil N=8 MAXOUT=32 BP" "$d" tb_axil "-GN=8 -GMAXOUT=32" "$TB/tb_axil.v" $ALL_SRC
d=$(newdir axil_n4_asic); $PY "$HERE/gen_axil.py" "$d" --n 4 --maxout 32 --pipe 0 --counters 0 --dp-reset 1 --jobs $((C_AXIL / 2)) --seed 59 --bp 0.5
run_icarus "axil N=4 ASIC nopipe nocnt" "$d" tb_axil "-Ptb_axil.N=4 -Ptb_axil.MAXOUT=32 -Ptb_axil.PIPE_RECOMB=0 -Ptb_axil.COUNTERS=0 -Ptb_axil.DP_RESET=1 -DNRV_ASIC" "$TB/tb_axil.v" $ALL_SRC
run_verilator "axil N=4 ASIC nopipe nocnt" "$d" tb_axil "-GN=4 -GMAXOUT=32 -GPIPE_RECOMB=0 -GCOUNTERS=0 -GDP_RESET=1 -DNRV_ASIC" "$TB/tb_axil.v" $ALL_SRC
d=$(newdir axil_n4_legacy); $PY "$HERE/gen_axil.py" "$d" --n 4 --jobs $((C_AXIL / 2)) --seed 60
run_icarus "axil N=4 legacy-only" "$d" tb_axil "-Ptb_axil.N=4" "$TB/tb_axil.v" $ALL_SRC
run_verilator "axil N=4 legacy-only" "$d" tb_axil "-GN=4" "$TB/tb_axil.v" $ALL_SRC

echo "=== axi4 -> axi-lite bridge (SoC slot wrapper, drop-in port list) ==="
d=$(newdir axi4); $PY "$HERE/gen_axil.py" "$d" --n 4 --jobs $((C_AXIL / 2)) --seed 61 --bp 0.4 --no-port
run_icarus "axi4 bridge+axil N=4" "$d" tb_axi4 "" "$TB/tb_axi4.v" $BRIDGE_SRC
run_verilator "axi4 bridge+axil N=4" "$d" tb_axi4 "" "$TB/tb_axi4.v" $BRIDGE_SRC

echo "=== cfu ==="
d=$(newdir cfu); $PY "$HERE/gen_cfu.py" "$d" --count $C_CFU --seed 71
run_icarus cfu "$d" tb_cfu "" "$TB/tb_cfu.v" $CFU_SRC
run_verilator cfu "$d" tb_cfu "" "$TB/tb_cfu.v" $CFU_SRC

echo
echo "================ SUMMARY ================"
cat "$SUMMARY"
TOTAL=$(wc -l < "$SUMMARY")
echo "-----------------------------------------"
echo "$((TOTAL - FAILS)) / $TOTAL passed"
[ $FAILS -eq 0 ] && echo "ALL PASS" || echo "SOME TESTS FAILED"
exit $FAILS
