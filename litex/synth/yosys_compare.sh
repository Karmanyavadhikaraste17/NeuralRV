#!/usr/bin/env bash
# yosys_compare.sh -- GENERIC (non-Quartus) resource/logic-depth estimates.
#   Flow C4E : synth_intel -family cycloneive  (Cyclone IV E LEs = LUT4+FF; RAM -> M9K)
#   Flow LUT4: proc/flatten/memory -nomap/techmap; abc -lut 4; ltp -noff
#              (logic depth in LUT4 levels; inferred RAMs kept as $mem cells, no carry chains)
#   Flow MUL : count $mul cells and widths (candidates for embedded 9x9/18x18 multipliers)
# Numbers are yosys estimates, NOT Quartus fitter results. Use them for relative
# comparison only (VexRiscv vs NeuralRV core, CFU vs MMIO).
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../.." && pwd)
VEX=$(python3 -c "import pythondata_cpu_vexriscv as p; print(p.data_location)")
OUT=${OUT:-$HERE/out}
mkdir -p "$OUT"
L=$REPO/litex/rtl
R=$REPO/rtl

declare -A SRC TOP
SRC[vex_full]="$VEX/VexRiscv_Full.v";                 TOP[vex_full]=VexRiscv
SRC[vex_fullcfu]="$VEX/VexRiscv_FullCfu.v";           TOP[vex_fullcfu]=VexRiscv
SRC[vex_lite]="$VEX/VexRiscv_Lite.v";                 TOP[vex_lite]=VexRiscv
SRC[vex_min]="$VEX/VexRiscv_Min.v";                   TOP[vex_min]=VexRiscv
SRC[nrv_cfu]="$L/nrv_dot4_core.v $L/cfu.v";           TOP[nrv_cfu]=Cfu
SRC[nrv_mmio]="$L/nrv_dot4_core.v $L/nrv_dot4_wb.v";  TOP[nrv_mmio]=nrv_dot4_wb
SRC[nrv_cpu_pipeline]="$R/cpu_core_pipeline.v $R/alu.v $R/branch_predictor.v $R/control_unit.v $R/csr.v $R/imm_gen.v $R/l1_dcache.v $R/l1_icache.v $R/mul_div_unit.v $R/reg_file.v"
TOP[nrv_cpu_pipeline]=cpu_core_pipeline
SRC[nrv_npu_axi]="$R/axi4_npu_slave.v $R/npu_systolic_array.v $R/npu_local_ram.v"; TOP[nrv_npu_axi]=axi4_npu_slave

DESIGNS=${*:-vex_min vex_lite vex_full vex_fullcfu nrv_cfu nrv_mmio nrv_cpu_pipeline nrv_npu_axi}
for d in $DESIGNS; do
  echo "== $d (top ${TOP[$d]})"
  yosys -q -l "$OUT/${d}_c4e.log" -p "read_verilog -sv ${SRC[$d]}; synth_intel -family cycloneive -top ${TOP[$d]}; stat" >/dev/null 2>&1 \
    || echo "   C4E flow FAILED (see $OUT/${d}_c4e.log)"
  yosys -q -l "$OUT/${d}_depth.log" -p "read_verilog -sv ${SRC[$d]}; hierarchy -top ${TOP[$d]}; proc; flatten; opt; memory -nomap; opt; wreduce; alumacc; opt; techmap; opt -fast; abc -lut 4; opt_clean; stat; ltp -noff" >/dev/null 2>&1 \
    || echo "   LUT4/depth flow FAILED (see $OUT/${d}_depth.log)"
  yosys -q -l "$OUT/${d}_mul.log" -p "read_verilog -sv ${SRC[$d]}; hierarchy -top ${TOP[$d]}; proc; flatten; opt; wreduce; opt_clean; stat -width" >/dev/null 2>&1 \
    || echo "   MUL count flow FAILED (see $OUT/${d}_mul.log)"
done
python3 "$HERE/parse_yosys.py" "$OUT" $DESIGNS | tee "$HERE/yosys_compare.md"
