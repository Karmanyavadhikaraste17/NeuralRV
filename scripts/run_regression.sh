#!/usr/bin/env bash
# =============================================================================
# NeuralRV open-source regression (Icarus Verilog + Verilator + RISC-V GCC)
#
#   scripts/run_regression.sh            # everything
#   scripts/run_regression.sh --no-soc   # skip the firmware-driven SoC tests
#
# Steps
#   1. Elaborate every RTL file with Icarus (top = fpga_top_pipeline, both the
#      plain-clock and the ALTPLL path, and the NRV_NPU_V2 build option).
#   2. Verilator --lint-only -Wall per module (+ scripts/verilator_lint.vlt),
#      Yosys 'check -assert' on the flattened board top (multi-driver/loops).
#   3. Unit testbenches in sim/ (self-checking: "TEST PASSED"/"TEST FAILED").
#   4. Build sim/fw/soc_smoke.c and run it on soc_top_pipeline and on the
#      board wrapper fpga_top_pipeline (50 MHz direct, 25 MHz via PLL stub).
# Exit status is non-zero if anything FAILs. Logs: build/regress/*.log
# =============================================================================
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/build/regress"
mkdir -p "$OUT"
cd "$OUT"

RUN_SOC=1
for a in "$@"; do [ "$a" = "--no-soc" ] && RUN_SOC=0; done

declare -a NAMES RESULTS
pass=0; fail=0; skip=0
record() {  # name result
    NAMES+=("$1"); RESULTS+=("$2")
    case "$2" in PASS) pass=$((pass+1));; FAIL*) fail=$((fail+1));; *) skip=$((skip+1));; esac
    printf '  %-44s %s\n' "$1" "$2"
}

RTL=("$ROOT"/rtl/*.v)
IV="iverilog -g2012 -Wall -Wno-timescale -Wno-implicit-dimensions -I $ROOT/sim"

echo "== 1. Icarus elaboration"
if $IV -o elab.vvp -s fpga_top_pipeline "${RTL[@]}" > elab.log 2>&1; then record "elaborate fpga_top_pipeline (no PLL)" PASS
else record "elaborate fpga_top_pipeline (no PLL)" FAIL; fi
if $IV -DNEURALRV_USE_ALTPLL -o elab_pll.vvp -s fpga_top_pipeline "$ROOT/sim/altpll_sim_stub.v" "${RTL[@]}" > elab_pll.log 2>&1; then
    record "elaborate fpga_top_pipeline (ALTPLL path)" PASS
else record "elaborate fpga_top_pipeline (ALTPLL path)" FAIL; fi

# NPU v2 build option (`define NRV_NPU_V2: rtl/npu_v2/nrv_vmm_axi4 in slot 4)
V2_RTL=()
for f in "$ROOT"/rtl/npu_v2/*.v; do case "$f" in *cfu*) ;; *) V2_RTL+=("$f");; esac; done
if $IV -DNRV_NPU_V2 -o elab_v2.vvp -s fpga_top_pipeline "${RTL[@]}" "${V2_RTL[@]}" > elab_v2.log 2>&1; then
    record "elaborate fpga_top_pipeline (NRV_NPU_V2)" PASS
else record "elaborate fpga_top_pipeline (NRV_NPU_V2)" "FAIL (see elab_v2.log)"; fi

echo "== 2. Verilator lint (-Wall + waivers)"
if command -v verilator >/dev/null 2>&1; then
    lint_fail=0
    : > lint.log
    for f in "${RTL[@]}"; do
        m=$(basename "$f" .v)
        # branch_predictor alone trips Verilator's BLKLOOPINIT 'unsupported'
        # (array reset in a for loop); it is linted as part of cpu_core_pipeline.
        [ "$m" = "branch_predictor" ] && continue
        if ! verilator --lint-only -Wall "$ROOT/scripts/verilator_lint.vlt" --top-module "$m" "${RTL[@]}" >> lint.log 2>&1; then
            echo "   lint issues in $m" ; lint_fail=1
        fi
    done
    if [ $lint_fail -eq 0 ]; then record "verilator lint (all modules)" PASS; else record "verilator lint (all modules)" "FAIL (see lint.log)"; fi
    if verilator --lint-only -Wall "$ROOT/scripts/verilator_lint.vlt" -DNEURALRV_QUARTUS_BRAM -DNRV_ASIC --top-module soc_top_pipeline "${RTL[@]}" > lint_qbram_asic.log 2>&1; then
        record "verilator lint soc_top (QUARTUS_BRAM, NRV_ASIC)" PASS
    else record "verilator lint soc_top (QUARTUS_BRAM, NRV_ASIC)" "FAIL (see lint_qbram_asic.log)"; fi
    if verilator --lint-only -Wall "$ROOT/scripts/verilator_lint.vlt" -DNRV_NPU_V2 --top-module soc_top_pipeline "${RTL[@]}" "${V2_RTL[@]}" > lint_v2.log 2>&1; then
        record "verilator lint soc_top_pipeline (NRV_NPU_V2)" PASS
    else record "verilator lint soc_top_pipeline (NRV_NPU_V2)" "FAIL (see lint_v2.log)"; fi
else
    record "verilator lint (all modules)" "SKIP (verilator not found)"
fi

echo "== 2b. Yosys structural check (multiple drivers, loops)"
if command -v yosys >/dev/null 2>&1; then
    python3 -c "import random; r=random.Random(1); open('program.hex','w').write(''.join(f'{r.getrandbits(32):08x}\\n' for _ in range(8192)))"
    YS=""
    for f in "${RTL[@]}"; do YS="$YS read_verilog -DSYNTHESIS $f;"; done
    if yosys -q -p "$YS hierarchy -top fpga_top_pipeline; proc; flatten; check -assert" > yosys_check.log 2>&1; then
        record "yosys check -assert (fpga_top_pipeline)" PASS
    else record "yosys check -assert (fpga_top_pipeline)" "FAIL (see yosys_check.log)"; fi
else
    record "yosys check -assert (fpga_top_pipeline)" "SKIP (yosys not found)"
fi

run_tb() {  # name top files...
    local name="$1" top="$2"; shift 2
    if ! $IV -o "$name.vvp" -s "$top" "$@" > "$name.compile.log" 2>&1; then
        record "$name" "FAIL (compile, see $name.compile.log)"; return
    fi
    timeout 1800 vvp -n "$name.vvp" "${VVP_ARGS[@]}" > "$name.log" 2>&1
    if grep -q "TEST PASSED" "$name.log" && ! grep -q "TEST FAILED" "$name.log"; then record "$name" PASS
    else record "$name" "FAIL (see build/regress/$name.log)"; fi
}

echo "== 3. Unit testbenches"
VVP_ARGS=()
run_tb tb_npu_systolic_array     tb_npu_systolic_array     "$ROOT/sim/tb_npu_systolic_array.v" "$ROOT/rtl/npu_systolic_array.v"
run_tb tb_ram_test               tb_ram_test               "$ROOT/sim/tb_ram_test.v" "$ROOT/rtl/npu_local_ram.v"
run_tb tb_npu_debug              tb_npu_debug              "$ROOT/sim/tb_npu_debug.v" "$ROOT/rtl/axi4_npu_slave.v" "$ROOT/rtl/npu_systolic_array.v" "$ROOT/rtl/npu_local_ram.v"
run_tb tb_axi4_npu_double_buffer tb_axi4_npu_double_buffer "$ROOT/sim/tb_axi4_npu_double_buffer.v" "$ROOT/rtl/axi4_npu_slave.v" "$ROOT/rtl/npu_systolic_array.v" "$ROOT/rtl/npu_local_ram.v"
run_tb tb_axi4_dma_regs          tb_axi4_dma_regs          "$ROOT/sim/tb_axi4_dma_regs.v" "$ROOT/rtl/axi4_dma.v"

echo "== 4. Firmware-driven SoC tests"
if [ $RUN_SOC -eq 1 ]; then
    if "$ROOT/scripts/build_sim_fw.sh" "$OUT" > fw_build.log 2>&1; then
        record "build sim/fw/soc_smoke.c" PASS
        run_tb tb_soc_top_pipeline   tb_soc_top_pipeline  "$ROOT/sim/tb_soc_top_pipeline.v" "${RTL[@]}"
        run_tb tb_fpga_top_50MHz     tb_fpga_top_pipeline "$ROOT/sim/tb_fpga_top_pipeline.v" "${RTL[@]}"
        IV_SAVE="$IV"; IV="$IV -DNEURALRV_USE_ALTPLL"
        run_tb tb_fpga_top_25MHz_pll tb_fpga_top_pipeline "$ROOT/sim/tb_fpga_top_pipeline.v" "$ROOT/sim/altpll_sim_stub.v" "${RTL[@]}"
        IV="$IV_SAVE"
        # Quartus block-RAM path of data_mem.v (4 byte lanes, `define NEURALRV_QUARTUS_BRAM, Dec 2026)
        IV="$IV -DNEURALRV_QUARTUS_BRAM"
        run_tb tb_soc_top_quartus_bram tb_soc_top_pipeline "$ROOT/sim/tb_soc_top_pipeline.v" "${RTL[@]}"
        IV="$IV_SAVE"
        # the same firmware on the chip with the NPU v2: this image is what run 8 shows first on the board
        IV="$IV -DNRV_NPU_V2"
        run_tb tb_soc_top_npu_v2 tb_soc_top_pipeline "$ROOT/sim/tb_soc_top_pipeline.v" "${RTL[@]}" "${V2_RTL[@]}"
        IV="$IV_SAVE"
        grep -E "GEMV|speed-up" tb_soc_top_pipeline.log 2>/dev/null | sed 's/^/     /'
    else
        if grep -q "no RISC-V GCC" fw_build.log; then
            record "SoC firmware tests" "SKIP (no RISC-V GCC on PATH)"
        else
            record "build sim/fw/soc_smoke.c" "FAIL (see fw_build.log)"
        fi
    fi
else
    record "SoC firmware tests" "SKIP (--no-soc)"
fi

echo
echo "== Summary: $pass passed, $fail failed, $skip skipped"
[ $fail -eq 0 ]
