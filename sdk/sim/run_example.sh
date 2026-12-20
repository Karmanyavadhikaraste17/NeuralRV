#!/usr/bin/env bash
# =============================================================================
# run_example.sh - run an SDK program on the NeuralRV RTL and show its UART/GPIO
#
#   sim/run_example.sh build/hello_printf/hello_printf.imem.hex [cycles] [+plusargs...]
#   make APP=examples/blink sim SIM_CYCLES=2000000
#
# Env: RTL_DIR (default ../rtl), SIM=iverilog|verilator (default iverilog),
#      SIM_BUILD (scratch dir, default build/sim); SIM defaults to verilator when installed
#      NRV_NPU_V2=1  build the SoC with the adaptive VMM (rtl/npu_v2) at slot 4
#      NRV_ASIC=1    build with `define NRV_ASIC (ICG clock gates in the core / PMU)
#      sim/models/*.v (I2C sensor models: INA226, ADXL345) are always included
#      The repository RTL is simulated exactly as-is (all three former
#      sim/rtl_patches are fixed upstream since 19 Dec 2026).
# Plusargs: +uart_in=TEXT  +stop_after=N  +gpio_in=HEX  +dmem=file.dmem.hex
# =============================================================================
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SDK="$(cd "$HERE/.." && pwd)"
HEX="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
CYCLES="${2:-3000000}"
shift $(( $# >= 2 ? 2 : 1 ))
RTL_DIR="${RTL_DIR:-$SDK/../rtl}"
SIM="${SIM:-$(command -v verilator >/dev/null 2>&1 && echo verilator || echo iverilog)}"
OUT="${SIM_BUILD:-$SDK/build/sim}"
mkdir -p "$OUT"
[ "${SIM}" = verilator ] && OUT="$OUT/verilator" && mkdir -p "$OUT"
[ "${NRV_NPU_V2:-0}" = 1 ] && OUT="$OUT/npu_v2" && mkdir -p "$OUT"
[ "${NRV_ASIC:-0}" = 1 ] && OUT="$OUT/asic" && mkdir -p "$OUT"
MODELS_DIR="$SDK/../sim/models"

# firmware is read at run time ($readmemh) from a fixed path -> one compile serves all apps
cp "$HEX" "$OUT/firmware.hex"
FW="$OUT/firmware.hex"

# private RTL snapshot (never touches the repo); rebuilt when any source changes
V2="${NRV_NPU_V2:-0}"
V2_SRCS=(); [ -d "$RTL_DIR/npu_v2" ] && V2_SRCS=("$RTL_DIR"/npu_v2/*.v)
STAMP_NEW="$(cat "$RTL_DIR"/*.v "${V2_SRCS[@]}" "$HERE"/tb_sdk.v "$MODELS_DIR"/*.v | cksum | cut -d' ' -f1)-$SIM-v2=$V2-asic=${NRV_ASIC:-0}"
STAMP_OLD="$(cat "$OUT/.stamp" 2>/dev/null || true)"
REBUILD=1; [ "$STAMP_NEW" = "$STAMP_OLD" ] && REBUILD=0
if [ $REBUILD = 1 ]; then
  rm -rf "$OUT/rtl" && mkdir -p "$OUT/rtl" && cp "$RTL_DIR"/*.v "$OUT/rtl/"
  if [ "$V2" = 1 ]; then
    cp "$RTL_DIR"/npu_v2/*.v "$OUT/rtl/"
    rm -f "$OUT/rtl/nrv_cfu_top.v"   # LiteX/VexRiscv CFU wrapper, not part of the AXI SoC
  fi
fi
DEFS=(); [ "$V2" = 1 ] && DEFS=(-DNRV_NPU_V2)
[ "${NRV_ASIC:-0}" = 1 ] && DEFS+=(-DNRV_ASIC)
# every RTL file except FPGA board tops, plus the simulation-only sensor models
mapfile -t SRCS < <(ls "$OUT"/rtl/*.v | grep -v -E '/fpga_top' ; ls "$MODELS_DIR"/*.v)

case "$SIM" in
  iverilog)
    if [ $REBUILD = 1 ] || [ ! -f "$OUT/tb.vvp" ]; then
      iverilog -g2012 "${DEFS[@]}" -o "$OUT/tb.vvp" -s tb_sdk -DFW_HEX="\"$FW\"" \
          "$HERE/tb_sdk.v" "${SRCS[@]}" 2> "$OUT/iverilog.log" || { cat "$OUT/iverilog.log"; exit 1; }
      echo "$STAMP_NEW" > "$OUT/.stamp"
    fi
    vvp -n "$OUT/tb.vvp" +cycles="$CYCLES" "$@" | grep -a -v -E '^\[[0-9]+\] DMA|^VCD'
    ;;
  verilator)
    if [ $REBUILD = 1 ] || [ ! -x "$OUT/obj_dir/Vtb" ]; then
      echo "[sim] building Verilator model (first run only, ~1-3 min)..."
      verilator --binary --timing -j 0 -Wno-fatal -Wno-lint -Wno-style -O3 --top-module tb_sdk "${DEFS[@]}" \
          -DFW_HEX="\"$FW\"" --Mdir "$OUT/obj_dir" -o Vtb "$HERE/tb_sdk.v" "${SRCS[@]}" > "$OUT/verilator.log" 2>&1 \
          || { tail -40 "$OUT/verilator.log"; exit 1; }
      echo "$STAMP_NEW" > "$OUT/.stamp"
    fi
    "$OUT/obj_dir/Vtb" +cycles="$CYCLES" "$@" | grep -a -v -E '^\[[0-9]+\] DMA'
    ;;
  *) echo "SIM must be iverilog or verilator"; exit 1;;
esac
