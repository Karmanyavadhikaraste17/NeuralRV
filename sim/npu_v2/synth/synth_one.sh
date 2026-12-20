#!/usr/bin/env bash
# usage: synth_one.sh <top> "<chparam args>" <outname> "<blackbox modules>" <sources...>
# Generic (technology-independent) yosys synthesis to a 2-input gate library.
set -u
TOP=$1; PARAMS=$2; NAME=$3; BB=$4; shift 4
OUT="$(cd "$(dirname "$0")" && pwd)/../build/synth"; mkdir -p "$OUT"
READ=""; for f in "$@"; do
  # modules listed in <blackbox modules> are read as library (blackbox) cells
  if [ -n "$BB" ] && [ "$(basename "$f" .v)" = "$BB" ]; then READ="$READ read_verilog -lib $f;"
  else READ="$READ read_verilog -sv $f;"; fi
done
CH=""; [ -n "$PARAMS" ] && CH="chparam $PARAMS $TOP;"
BBC=""
# YOSYS / ABC can be overridden (e.g. private copies of the binaries)
YOSYS=${YOSYS:-yosys}
ABCX=${ABC_EXE:+-exe $ABC_EXE}
ABCFAST=${ABC_FAST:+-fast}   # ABC_FAST=1 -> quicker, slightly larger netlists
$YOSYS -q -l "$OUT/$NAME.log" -p "$READ $CH $BBC synth -flatten -noabc -top $TOP; abc $ABCX $ABCFAST -g AND,NAND,OR,NOR,XOR,XNOR,ANDNOT,ORNOT,MUX; opt_clean; tee -q -o $OUT/$NAME.stat stat; write_verilog -noattr $OUT/$NAME.v" >/dev/null 2>&1
python3 "$(dirname "$0")/ge.py" "$OUT/$NAME.stat" "$NAME"
