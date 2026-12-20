#!/usr/bin/env bash
# Area evidence: baseline INT8-only core vs adaptive core, N=4 and N=8, plus
# the other NPU v2 blocks. Results -> build/synth/area.jsonl (used by RESULTS.md)
# All rows use the same flow: yosys `synth -flatten -noabc` + `abc -fast -g <2-input gates>`.
# (Set ABC_FAST= to use full-effort abc; N=8 then takes >30 min per config.)
set -u
H="$(cd "$(dirname "$0")" && pwd)"
R="$(cd "$H/../../../rtl/npu_v2" && pwd)"
OUT="$H/../build/synth"; mkdir -p "$OUT"; : > "$OUT/area.jsonl"
export ABC_FAST=${ABC_FAST-1}
C="$R/nrv_vmm_core.v $R/nrv_vmm_row.v $R/nrv_icg.v"
s() { "$H/synth_one.sh" "$@" | tee -a "$OUT/area.jsonl"; }
for N in ${NLIST:-4 8}; do
  s nrv_vmm_core "-set N $N -set ADAPTIVE 0 -set COUNTERS 0" core_n${N}_baseline "" $C
  s nrv_vmm_core "-set N $N -set ADAPTIVE 1 -set COUNTERS 0" core_n${N}_adaptive "" $C
  s nrv_vmm_core "-set N $N -set ADAPTIVE 1 -set COUNTERS 1" core_n${N}_adaptive_cnt "" $C
done
s nrv_requant "" requant "" $R/nrv_requant.v
s nrv_confidence "" confidence "" $R/nrv_confidence.v
s nrv_vmm_cfu "-set WBUF_DEPTH 16 -set WBUF_AW 4" cfu_wbuf16 "" $R/nrv_vmm_cfu.v $R/nrv_requant.v $R/nrv_confidence.v
s nrv_vmm_axil "" axil_n4_noSRAM "nrv_sram_bw" $C $R/nrv_requant.v $R/nrv_confidence.v $R/nrv_sram_bw.v $R/nrv_vmm_axil.v
echo done
