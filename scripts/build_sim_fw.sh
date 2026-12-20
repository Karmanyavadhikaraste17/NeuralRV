#!/usr/bin/env bash
# Build the self-checking simulation firmware in sim/fw into <outdir>/program.hex
# Usage: scripts/build_sim_fw.sh <outdir>
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${1:-$ROOT/build/sim}"
mkdir -p "$OUT"
CC=""
for c in riscv-none-elf-gcc riscv64-unknown-elf-gcc riscv32-unknown-elf-gcc; do
  if command -v "$c" >/dev/null 2>&1; then CC="$c"; break; fi
done
if [ -z "$CC" ]; then echo "build_sim_fw: no RISC-V GCC found (riscv-none-elf-gcc / riscv64-unknown-elf-gcc)"; exit 2; fi
PFX="${CC%gcc}"
CFLAGS="-march=rv32im_zicsr -mabi=ilp32 -O2 -ffreestanding -nostdlib -nostartfiles -fno-builtin -Wall"
"$CC" $CFLAGS -T "$ROOT/sim/fw/link_sim.ld" -o "$OUT/soc_smoke.elf" \
      "$ROOT/sim/fw/crt0_sim.S" "$ROOT/sim/fw/soc_smoke.c" -lgcc 2>/dev/null || \
"$CC" $CFLAGS -T "$ROOT/sim/fw/link_sim.ld" -o "$OUT/soc_smoke.elf" \
      "$ROOT/sim/fw/crt0_sim.S" "$ROOT/sim/fw/soc_smoke.c"
"${PFX}objcopy" -O binary "$OUT/soc_smoke.elf" "$OUT/soc_smoke.bin"
"${PFX}objdump" -d "$OUT/soc_smoke.elf" > "$OUT/soc_smoke.dis"
python3 "$ROOT/scripts/elf2hex.py" "$OUT/soc_smoke.bin" "$OUT/program.hex" --words 8192 --lanes
# The mailbox at 0x2000_3F00 aliases DMEM word 0xFC0 of the rodata mirror: keep the image below it
SZ=$(stat -c %s "$OUT/soc_smoke.bin")
if [ "$SZ" -gt 16128 ]; then echo "build_sim_fw: image ($SZ B) overlaps mailbox at 0x3F00"; exit 3; fi
