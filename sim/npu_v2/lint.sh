#!/usr/bin/env bash
# verilator --lint-only -Wall over every synthesizable NPU v2 module/configuration.
# Waivers are inline (/* verilator lint_off ... */) and justified in the source:
#   nrv_icg.v       LATCH, COMBDLY : intentional clock-gating latch (ASIC only)
#   *  UNUSEDSIGNAL on explicit `unused_ok` sinks for provably-redundant bits
#      (upper product bits, AXI side-band signals, config-dependent nets).
set -u
RTL="$(cd "$(dirname "$0")/../../rtl/npu_v2" && pwd)"
S="$RTL/nrv_vmm_core.v $RTL/nrv_vmm_row.v $RTL/nrv_icg.v $RTL/nrv_requant.v $RTL/nrv_confidence.v $RTL/nrv_sram_bw.v"
FAIL=0
run() { echo "--- $*"; if ! verilator --lint-only -Wall "$@"; then FAIL=1; fi; }
for N in 4 8 16; do
  run -GN=$N --top-module nrv_vmm_core $S
  run -GN=$N -DNRV_ASIC --top-module nrv_vmm_core $S
  run -GN=$N -GPIPE_RECOMB=0 -GDP_RESET=1 --top-module nrv_vmm_core $S
  run -GN=$N -GCOUNTERS=0 -DNRV_ASIC --top-module nrv_vmm_core $S
  run -GN=$N -GADAPTIVE=0 --top-module nrv_vmm_core $S
  run -GN=$N -GADAPTIVE=0 -GCOUNTERS=0 -GPIPE_RECOMB=0 -GDP_RESET=1 --top-module nrv_vmm_core $S
  run -GN=$N --top-module nrv_vmm_axil $S $RTL/nrv_vmm_axil.v
  run -GN=$N -DNRV_ASIC -GCOUNTERS=0 -GPIPE_RECOMB=0 --top-module nrv_vmm_axil $S $RTL/nrv_vmm_axil.v
done
run -GMAXOUT=32 -GDP_RESET=1 --top-module nrv_vmm_axil $S $RTL/nrv_vmm_axil.v
run --top-module nrv_requant $RTL/nrv_requant.v
run -DNRV_ASIC -GDP_RESET=1 --top-module nrv_requant $RTL/nrv_requant.v $RTL/nrv_icg.v
run --top-module nrv_confidence $RTL/nrv_confidence.v
run -DNRV_ASIC --top-module nrv_confidence $RTL/nrv_confidence.v $RTL/nrv_icg.v
run --top-module nrv_vmm_cfu $RTL/nrv_vmm_cfu.v $RTL/nrv_requant.v $RTL/nrv_confidence.v
run --top-module Cfu $RTL/nrv_cfu_top.v $RTL/nrv_vmm_cfu.v $RTL/nrv_requant.v $RTL/nrv_confidence.v
run --top-module nrv_vmm_axi4 $S $RTL/nrv_vmm_axil.v $RTL/nrv_axi4_to_axil.v $RTL/nrv_vmm_axi4.v
run -GWMEM_BYTES=4096 -GXMEM_BYTES=2048 --top-module nrv_vmm_axil $S $RTL/nrv_vmm_axil.v
[ $FAIL -eq 0 ] && echo "LINT CLEAN" || echo "LINT ERRORS"
exit $FAIL
