# Source this to get the tool environment used for asic/ (adapt paths).
#   ASIC_TOOLS = directory holding venv/ (librelane, lln-openroad, cocotb)
#                and eda/ (conda-forge yosys, magic, netgen-lvs, klayout)
#   PDK_ROOT   = directory with sky130A/ (and gf180mcuC/)
: "${ASIC_TOOLS:=/tmp/claude-0/s/200031737368/scratchpad/asic}"
: "${PDK_ROOT:=$ASIC_TOOLS/pdk}"
export ASIC_TOOLS PDK_ROOT
. "$ASIC_TOOLS/venv/bin/activate"
export PATH="$ASIC_TOOLS/shim:$ASIC_TOOLS/venv/bin:$ASIC_TOOLS/eda/bin:$PATH"
