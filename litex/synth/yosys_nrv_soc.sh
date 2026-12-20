#!/usr/bin/env bash
# yosys_nrv_soc.sh -- GENERIC yosys resource ESTIMATES of the whole LiteX "nrv_soc"
# (VexRiscv full+cfu + npu_v2 on the bus AND as CFU + DMA + GPIO/7-seg/I2C/SPI + LiteX
# SDRAM/DDR3 controllers + BIOS ROM), from the Verilog that LiteX generates for the boards.
#
#   Cyclone IV E (DE2-115):  synth_intel -family cycloneive     (LEs = LUT4 + FF, RAM -> M9K)
#   Artix-7 (Arty A7):       synth_xilinx -family xc7           (LUT6, FF, BRAM, DSP48E1)
#   Per-block numbers (same flows) for the npu_v2 loose and tight ports alone.
#
# These are yosys estimates, NOT Quartus / Vivado fitter results (Yosys does not map
# multipliers to Cyclone IV embedded multipliers, so the C4E LUT counts of multiplier-heavy
# blocks are pessimistic). Usage:
#   ./yosys_nrv_soc.sh <de2 litex build dir> <arty litex build dir> [npu_v2 dir]
# (generate the builds with boards/de2_115_nrv.py and boards/arty_nrv.py, no --build)
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../.." && pwd)
DE2=${1:?de2 build dir}; ARTY=${2:?arty build dir}
NPU=${3:-$REPO/rtl/npu_v2}
OUT=${OUT:-$HERE/out_nrv_soc}
mkdir -p "$OUT"
VEX=$(python3 -c "import pythondata_cpu_vexriscv as p; print(p.data_location)")/VexRiscv_FullCfu.v
LOOSE="$NPU/nrv_vmm_axil.v $NPU/nrv_vmm_core.v $NPU/nrv_vmm_row.v $NPU/nrv_icg.v $NPU/nrv_requant.v $NPU/nrv_confidence.v $NPU/nrv_sram_bw.v"
TIGHT="$NPU/nrv_cfu_top.v $NPU/nrv_vmm_cfu.v $NPU/nrv_requant.v $NPU/nrv_confidence.v"
ALL_NPU=$(echo $LOOSE $TIGHT | tr ' ' '\n' | sort -u | tr '\n' ' ')

run() {  # name, flow, top, files, cwd
  local n=$1 flow=$2 top=$3 files=$4 cwd=${5:-$OUT}
  echo "== $n ($flow, top $top)"
  local pre=""
  # yosys 0.33 synth_intel cannot map INITIALISED memories to M9K ("Can't find object for
  # defparam INIT"): drop memory init values before mapping (does not change the resource
  # count of RAMs that are also written; read-only init'ed ROMs are counted analytically).
  case "$flow" in synth_intel*) pre="hierarchy -top $top; proc; delete t:\$meminit_v2 t:\$meminit;";; esac
  ( cd "$cwd" && timeout 3600 yosys -q -l "$OUT/$n.log" -p "read_verilog -sv -DSYNTHESIS $files; $pre $flow -top $top; stat" ) >/dev/null 2>&1 \
    || echo "   FAILED (see $OUT/$n.log)"
}
C4E="synth_intel -family cycloneive"
X7="synth_xilinx -family xc7 -flatten"
# blocks
run c4e_vexriscv_fullcfu "$C4E" VexRiscv "$VEX"
run c4e_npu_loose        "$C4E" nrv_vmm_axil "$LOOSE"
run c4e_npu_tight        "$C4E" Cfu "$TIGHT"
run x7_vexriscv_fullcfu  "$X7"  VexRiscv "$VEX"
run x7_npu_loose         "$X7"  nrv_vmm_axil "$LOOSE"
run x7_npu_tight         "$X7"  Cfu "$TIGHT"
# Intel vendor primitives used by LiteX (ALTPLL, ALTDDIO_*, DFF/DFFE reset synchronisers) -> black-box stubs (yosys has no models)
python3 - "$DE2/gateware/terasic_de2_115.v" "$OUT/intel_stubs.v" <<'PY'
import re, sys
src = open(sys.argv[1]).read()
mods = {}
for m in re.finditer(r"^\s*(ALTPLL|ALTDDIO_IN|ALTDDIO_OUT)\s*(#\s*\((?:[^()]|\([^()]*\))*\))?\s*\w+\s*\(((?:[^;])*?)\);", src, re.M | re.S):
    ports = mods.setdefault(m.group(1), {})
    params = re.findall(r"\.(\w+)\s*\(", m.group(2) or "")
    for p in params: ports.setdefault(("P", p), 1)
    for pn, expr in re.findall(r"\.(\w+)\s*\(([^()]*(?:\([^()]*\))*[^()]*)\)", m.group(3)):
        w = re.search(r"\[(\d+):0\]", expr)
        ports[("I", pn)] = max(ports.get(("I", pn), 1), 32 if w is None and "{" in expr else 1)
with open(sys.argv[2], "w") as f:
    for mod, ports in mods.items():
        ps = [p for (k, p) in ports if k == "I"]
        f.write("(* blackbox *) module %s(%s);\n" % (mod, ", ".join(ps)))
        for (k, p), w in ports.items():
            if k == "P": f.write("  parameter %s = 0;\n" % p)
            else: f.write("  inout [31:0] %s;\n" % p)
        f.write("endmodule\n")
    # Intel reset-synchroniser primitives (LiteX AsyncResetSynchronizer)
    f.write("(* blackbox *) module DFF(clk, clrn, d, prn, q); input clk, clrn, d, prn; output q; endmodule\n")
    f.write("(* blackbox *) module DFFE(clk, clrn, d, ena, prn, q); input clk, clrn, d, ena, prn; output q; endmodule\n")
PY
# whole SoCs (run in the gateware dir so $readmemh init files resolve)
run c4e_nrv_soc_de2_115  "$C4E" terasic_de2_115 "$OUT/intel_stubs.v $VEX $ALL_NPU $DE2/gateware/terasic_de2_115.v" "$DE2/gateware"
run x7_nrv_soc_arty      "$X7"  digilent_arty   "$VEX $ALL_NPU $ARTY/gateware/digilent_arty.v" "$ARTY/gateware"
python3 "$HERE/parse_nrv_soc.py" "$OUT" | tee "$HERE/yosys_nrv_soc.md"
