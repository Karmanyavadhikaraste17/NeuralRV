#!/usr/bin/env bash
# build_hello.sh -- Zephyr hello_world for the NeuralRV nrv_soc (board litex_vexriscv),
# with the stock Linux riscv64-unknown-elf-gcc (no Zephyr SDK download needed).
#   1. SoC with the timer0 uptime counter (Zephyr's litex timer driver needs it):
#        python3 ../sim/nrv_soc_sim.py --timer-uptime --no-compile-gateware --no-run --output-dir build/zsim
#      (for a board: add --timer-uptime to de2_115_nrv.py / arty_nrv.py, LiteX SoCCore option)
#   2. DTS overlay from the SoC's csr.json:
#        litex_json2dts_zephyr --dts nrv_soc.overlay --config nrv_soc.conf build/zsim/csr.json
#      keep only the &{/cpus}, &ctrl0, &uart0, &timer0 blocks (see nrv_soc_sim.overlay); the
#      other nodes of the litex_vexriscv board DTS have no matching hardware in nrv_soc.
#   3. this script:  ZEPHYR_BASE=<zephyr v4.3.0 checkout> ./build_hello.sh [overlay]
#   4. run:  python3 ../sim/nrv_soc_sim.py --timer-uptime --ram-init zbuild/zephyr/zephyr.bin --output-dir build/zsim
#      on hardware: litex_term /dev/ttyUSB0 --kernel zbuild/zephyr/zephyr.bin
set -e
: "${ZEPHYR_BASE:?set ZEPHYR_BASE to a zephyr checkout (git clone --depth 1 -b v4.3.0 https://github.com/zephyrproject-rtos/zephyr)}"
OVL=$(realpath "${1:-$(dirname "$0")/nrv_soc_sim.overlay}")
B=${B:-zbuild}
pip install -q west pyelftools pyyaml pykwalify packaging jsonschema
mkdir -p "$B/Kconfig"
# without a west workspace zephyr_module.py is not run; give Kconfig an empty module list
[ -f "$B/Kconfig/kconfig_module_dirs.cmake" ] || { echo 'set(kconfig_env_dirs)' > "$B/Kconfig/kconfig_module_dirs.cmake"; : > "$B/Kconfig/kconfig_module_dirs.env"; }
cmake -GNinja -B "$B" -S "$ZEPHYR_BASE/samples/hello_world" -DBOARD=litex_vexriscv \
  -DZEPHYR_TOOLCHAIN_VARIANT=cross-compile -DCROSS_COMPILE=$(dirname "$(command -v riscv64-unknown-elf-gcc)")/riscv64-unknown-elf- \
  -DSYSROOT_DIR=/usr/lib/picolibc/riscv64-unknown-elf -DDTC_OVERLAY_FILE="$OVL"
ninja -C "$B"
ls -la "$B/zephyr/zephyr.bin"
