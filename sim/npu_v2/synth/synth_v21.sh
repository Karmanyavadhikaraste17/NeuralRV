#!/usr/bin/env bash
# v2.1 area + logic-depth table: v2.0 RTL snapshot (git HEAD) vs v2.1, same flow as run_synth.sh
#   yosys synth -flatten -noabc ; abc -fast -g <2-input gates> ; ltp -noff (longest comb. path, gate levels)
# Results -> build/synth/area_v21.jsonl. Usage: synth_v21.sh [N list, default "4 8"]
set -u
H="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$H/../../.." && pwd)"
R="$ROOT/rtl/npu_v2"
OUT="$H/../build/synth"; mkdir -p "$OUT"
V20="$OUT/v20_rtl"; mkdir -p "$V20"
for f in nrv_vmm_core.v nrv_vmm_row.v nrv_icg.v nrv_requant.v nrv_confidence.v nrv_sram_bw.v nrv_vmm_axil.v nrv_vmm_cfu.v; do
  git -C "$ROOT" show HEAD:rtl/npu_v2/$f > "$V20/$f"     # v2.0 = last committed RTL
done
# v2.0 COUNTERS=0 hold-at-zero block lacks a reset branch (yosys error); give it one (same function)
python3 - "$V20/nrv_vmm_core.v" <<'PY'
import sys
p = sys.argv[1]; s = open(p).read()
old = """            always @(posedge clk or negedge rst_n) begin
                cnt_cycles <= 32'd0; cnt_macs <= 32'd0; cnt_gzero <= 32'd0;
                cnt_grow   <= 32'd0; cnt_modesw <= 32'd0;
            end"""
new = """            always @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin cnt_cycles <= 32'd0; cnt_macs <= 32'd0; cnt_gzero <= 32'd0; cnt_grow <= 32'd0; cnt_modesw <= 32'd0; end
                else begin cnt_cycles <= 32'd0; cnt_macs <= 32'd0; cnt_gzero <= 32'd0; cnt_grow <= 32'd0; cnt_modesw <= 32'd0; end
            end"""
assert old in s
open(p, 'w').write(s.replace(old, new))
PY
J="$OUT/area_v21.jsonl"; : > "$J"
one() { # top params name bb sources...
  local TOP=$1 PARAMS=$2 NAME=$3 BB=$4; shift 4
  local READ=""; for f in "$@"; do
    if [ -n "$BB" ] && [ "$(basename "$f" .v)" = "$BB" ]; then READ="$READ read_verilog -lib $f;"
    else READ="$READ read_verilog -sv $f;"; fi; done
  local CH=""; [ -n "$PARAMS" ] && CH="chparam $PARAMS $TOP;"
  yosys -q -l "$OUT/$NAME.log" -p "$READ $CH synth -flatten -noabc -top $TOP; abc -fast -g AND,NAND,OR,NOR,XOR,XNOR,ANDNOT,ORNOT,MUX; opt_clean; tee -q -o $OUT/$NAME.stat stat; tee -q -o $OUT/$NAME.ltp ltp -noff; write_verilog -noattr $OUT/$NAME.v" >/dev/null 2>&1
  python3 "$H/ge.py" "$OUT/$NAME.stat" "$NAME" "$OUT/$NAME.ltp" | tee -a "$J"
}
C20="$V20/nrv_vmm_core.v $V20/nrv_vmm_row.v $V20/nrv_icg.v"
C21="$R/nrv_vmm_core.v $R/nrv_vmm_row.v $R/nrv_icg.v"
for N in ${1:-4 8}; do
  one nrv_vmm_core "-set N $N -set ADAPTIVE 0 -set COUNTERS 0" v20_core_n${N}_baseline "" $C20 &
  one nrv_vmm_core "-set N $N -set ADAPTIVE 1 -set COUNTERS 0" v20_core_n${N}_adaptive "" $C20 &
  one nrv_vmm_core "-set N $N -set ADAPTIVE 1 -set COUNTERS 1" v20_core_n${N}_adaptive_cnt "" $C20 &
  wait
  one nrv_vmm_core "-set N $N -set ADAPTIVE 0 -set COUNTERS 0 -set PIPE_RECOMB 1 -set DP_RESET 0" v21_core_n${N}_baseline_p1r0 "" $C21 &
  one nrv_vmm_core "-set N $N -set ADAPTIVE 1 -set COUNTERS 0 -set PIPE_RECOMB 0 -set DP_RESET 1" v21_core_n${N}_adaptive_p0r1 "" $C21 &
  one nrv_vmm_core "-set N $N -set ADAPTIVE 1 -set COUNTERS 0 -set PIPE_RECOMB 0 -set DP_RESET 0" v21_core_n${N}_adaptive_p0r0 "" $C21 &
  wait
  one nrv_vmm_core "-set N $N -set ADAPTIVE 1 -set COUNTERS 0 -set PIPE_RECOMB 1 -set DP_RESET 0" v21_core_n${N}_adaptive_p1r0 "" $C21 &
  one nrv_vmm_core "-set N $N -set ADAPTIVE 1 -set COUNTERS 1 -set PIPE_RECOMB 1 -set DP_RESET 0" v21_core_n${N}_adaptive_p1r0_cnt "" $C21 &
  one nrv_vmm_core "-set N $N -set ADAPTIVE 0 -set COUNTERS 0 -set PIPE_RECOMB 0 -set DP_RESET 1" v21_core_n${N}_baseline_p0r1 "" $C21 &
  wait
done
if [ -z "${1:-}" ]; then
  one nrv_requant "" v20_requant "" $V20/nrv_requant.v &
  one nrv_requant "-set DP_RESET 0" v21_requant "" $R/nrv_requant.v $R/nrv_icg.v &
  one nrv_vmm_cfu "-set WBUF_DEPTH 16 -set WBUF_AW 4" v21_cfu_wbuf16 "" $R/nrv_vmm_cfu.v $R/nrv_requant.v $R/nrv_confidence.v &
  wait
  one nrv_vmm_axil "" v20_axil_n4_noSRAM "nrv_sram_bw" $C20 $V20/nrv_requant.v $V20/nrv_confidence.v $V20/nrv_sram_bw.v $V20/nrv_vmm_axil.v &
  one nrv_vmm_axil "" v21_axil_n4_noSRAM "nrv_sram_bw" $C21 $R/nrv_requant.v $R/nrv_confidence.v $R/nrv_sram_bw.v $R/nrv_vmm_axil.v &
  one nrv_vmm_axil "-set MAXOUT 8" v21_axil_n4_max8_noSRAM "nrv_sram_bw" $C21 $R/nrv_requant.v $R/nrv_confidence.v $R/nrv_sram_bw.v $R/nrv_vmm_axil.v &
  wait
fi
echo done
