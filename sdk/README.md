# NeuralRV SDK

Write plain C (or an Arduino sketch), build, load, and the GPIO, UART, timers,
7-segment display, NPU and DMA just work - the same experience as an Arduino Uno
or an ESP32, on your own RISC-V SoC.

```c
#include <stdio.h>
#include <neuralrv.h>

int main(void)
{
    printf("Hello from NeuralRV!\n");                 /* printf -> UART, 115200 8N1 */
    nrv_gpio_mode(NRV_LED0, NRV_GPIO_OUTPUT);
    for (;;) {
        nrv_gpio_toggle(NRV_LED0);                   /* LEDG0 on the DE2-115 */
        nrv_delay_ms(500);
    }
}
```

```
make APP=examples/blink               # build
make APP=examples/blink flash-jtag    # put it on the DE2-115 (Quartus + USB-Blaster)
make APP=examples/blink sim           # or run it on the RTL in a simulator
```

---

## 1. Getting started in 10 minutes (Windows)

| # | What | How |
|---|---|---|
| 1 | RISC-V compiler | Download `xpack-riscv-none-elf-gcc-14.2.0-3-win32-x64.zip` from github.com/xpack-dev-tools/riscv-none-elf-gcc-xpack/releases, unzip to `C:\xpack\`, add `C:\xpack\xpack-riscv-none-elf-gcc-14.2.0-3\bin` to PATH. |
| 2 | `make` + Unix tools | Download the latest `xpack-windows-build-tools-*-win32-x64.zip` (github.com/xpack-dev-tools/windows-build-tools-xpack/releases), unzip, add its `bin` to PATH. It contains `make`, `sh`, `mkdir`, `rm`, `cp` (busybox). Git-for-Windows' Git Bash works too. |
| 3 | Python 3.10+ | python.org installer, tick "Add python.exe to PATH". Then `python -m pip install pyserial`. |
| 4 | Quartus Prime Lite 24.1 | Needed only to load programs into the FPGA (`flash-jtag`). Add `C:\intelFPGA_lite\24.1std\quartus\bin64` to PATH and install the USB-Blaster driver. |
| 5 | Check | Open a new terminal: `riscv-none-elf-gcc --version`, `make --version`, `python --version`. |

Then, in the repository:

```bat
cd neuralrv\sdk
make APP=examples/hello_printf
```

You get `build\hello_printf\hello_printf.imem.hex` (and `.elf`, `.bin`, `.imem.mif`,
`.lst`, `.map`). Load it and open a terminal on the board's USB-UART:

```bat
make APP=examples/hello_printf flash-jtag
python -m serial.tools.miniterm COM3 115200
```

`flash-jtag` copies the image to the FIRMWARE_HEX file named in
`synth/NeuralRV_DE2_115.qsf`, refreshes the IMEM contents inside the existing
.sof (`quartus_cdb --update_mif` + `quartus_asm`, seconds) and programs the FPGA
(`quartus_pgm`). The very first time (no compiled project yet) it runs a full
Quartus compile. Use `python tools/flash_jtag.py --help` for cable/project options.

Linux / WSL: identical, with `riscv-none-elf-gcc` (xPack) or the distro
`riscv64-unknown-elf-gcc` + picolibc (auto-detected).

## 2. Your own program

Copy an example folder anywhere and point `APP` at it - every `*.c`, `*.cpp`, `*.S`
in that folder is compiled:

```
make APP=C:/work/myapp              # or relative to sdk/
make APP=../myapp CLK_HZ=50000000 OPT=-O2 PRINTF_FLOAT=1
```

| Variable | Default | Meaning |
|---|---|---|
| `CLK_HZ` | `25000000` | System clock, must equal `fpga_top_pipeline` `CLK_HZ` (the .qsf `set_parameter -name CLK_HZ`). `flash-jtag` warns on mismatch. The older CLOCK_50/4 top needs `12500000`. |
| `BAUD` | `115200` | UART baud for printf/Serial (divisor computed from `CLK_HZ`). |
| `LIBC` | auto | `newlib` (newlib-nano, xPack) or `picolibc` (distro toolchains). Both verified. |
| `PRINTF_FLOAT` | `0` | `1` enables `%f` (larger). |
| `OPT` | `-Os` | Optimisation. |
| `STACK` | `0x1000` | Stack bytes; the heap (malloc) gets the rest of DMEM. |
| `DINIT` | `1` | See section 5. |
| `APP_CFLAGS` | | Extra flags, e.g. `-DBLINK_MS=2` for fast simulation. |
| `WERROR` | `0` | `1` = warnings are errors (all examples build clean). |
| `CROSS` | auto | Toolchain prefix (`riscv-none-elf-`, `riscv64-unknown-elf-`, ...). |

Other targets: `make examples` (all), `make size`, `make regs`, `make clean`,
`make help`. CMake: `cmake -S sdk -B build-cmake -G Ninja
-DCMAKE_TOOLCHAIN_FILE=<abs path>/sdk/cmake/neuralrv-toolchain.cmake`, then
`nrv_add_executable(app main.c)` in your own CMakeLists.

## 3. API (include `<neuralrv.h>`)

| Module | Header | Functions |
|---|---|---|
| GPIO | `nrv_gpio.h` | `nrv_gpio_mode(pin, NRV_GPIO_OUTPUT/INPUT)`, `nrv_gpio_write/read/toggle(pin)`, `nrv_gpio_port_dir/write/read/set/clear/toggle(mask)` |
| UART / stdio | `nrv_uart.h` | `printf/puts/getchar` (libc), `nrv_uart_init(baud)`, `putc/write/puts`, `available()`, `read()` (non-blocking, -1 if none), `getc()`, `flush()`, `nrv_uart_rx_irq_enable()` (64-byte IRQ ring buffer) |
| Time | `nrv_timer.h` | `nrv_millis()`, `nrv_micros()`, `nrv_delay_ms/us/cycles()`, `nrv_timer_now()` (64-bit mtime), `nrv_timer_periodic(us, callback)` |
| Interrupts | `nrv_irq.h` | `nrv_irq_attach(NRV_IRQ_TIMER/EXTERNAL, fn)`, `nrv_irq_enable/disable`, `nrv_irq_global_enable/disable`, `nrv_irq_save/restore`, `nrv_trap_attach(fn)` (ecall / illegal instruction), external sources `nrv_irq_ext_enable(NRV_IRQ_SRC_UART/NPU/DMA)`, `nrv_irq_ext_pending()`, `nrv_irq_ext_clear()` |
| 7-segment | `nrv_seg7.h` | `nrv_seg7_hex(u32)`, `nrv_seg7_dec(i32)`, `nrv_seg7_raw(segs[8])`, `nrv_seg7_enable(mask)`, `nrv_seg7_clear()` |
| NPU | `nrv_npu.h` | `nrv_npu_tile4(W,x,bias,y)`, `nrv_npu_matvec(W,x,bias,y,M,K)` (any size, tiled 4x4), `nrv_npu_matvec_ref()` (bit-exact CPU reference), perf counters |
| NPU v2 (adaptive VMM) | `nrv_vmm.h` | Only on SoCs built with `NRV_NPU_V2`: `nrv_vmm_present()`, `nrv_vmm_pack_w8/w4/x()`, `nrv_vmm_write_wmem/xmem()`, `nrv_vmm_set_requant/output/policy()`, `nrv_vmm_run(&job,&res)` (cheap W4A8 pass -> confidence -> automatic W8A8 escalation under an energy budget), `nrv_vmm_read_counters()`; **v2.1 bit-plane:** `nrv_vmm_bp_supported(&pd)`, `nrv_vmm_pack_bp(hi, lo, W, C, K)`, `nrv_vmm_pack_bp_plane()`, `nrv_vmm_bp_run(&job, &res)` (ENERGY_LEVEL / SKIP_LEVEL / DECISION), `nrv_vmm_decision_name()` |
| DMA | `nrv_dma.h` | `nrv_dma_copy(dst,src,words)`, `nrv_dma_fill`, `nrv_dma_copy2d`, `NRV_DMA_START/WAIT` (custom-0 `npu.start`/`npu.wait`) |
| Low power / PMU | `nrv_pmu.h` | `nrv_wfi()`, `nrv_sleep_until(&flag)` (race-free WFI loop), `nrv_pmu_clocks(mask)` / `clock_on/off` (NPU, DMA, SEG7, CPU1), `nrv_pmu_read/clear/delta()` (sleep / active / gated cycles, wake-ups, per-block clock-on cycles), `nrv_pmu_duty_permille()`, `nrv_pmu_set_energy_level()`, `nrv_pmu_set_policy(min, skip)`, `nrv_pmu_policy_pre/action()` (CONTRACTS.md 5: EXIT / ESCALATE / ACCEPT_CHEAP / SKIP), `nrv_pmu_mark()` |
| Soft I2C | `nrv_i2c.h` | bit-banged open-drain master on any two GPIOs (default SCL 16 / SDA 17; DIR register = open drain), clock stretching, bus recovery: `nrv_i2c_init(&bus, scl, sda, hz)`, `read/write`, `probe`, `read_reg/write_reg`, 16-bit big-endian helpers |
| Soft SPI | `nrv_spi_soft.h` | bit-banged SPI mode 0/3: `nrv_spi_init`, `nrv_spi_transfer` |
| INA226 / INA219 | `nrv_ina2xx.h` | `nrv_ina_init(&d, &bus, 0x40, NRV_INA226, shunt_mohm, max_ma)`, `nrv_ina226_config(avg, ct, ct, mode)`, `nrv_ina_read_fast()` (shunt + bus -> uA, uW from one conversion), `nrv_ina_read()` (+ CURRENT/POWER registers), `nrv_ina226_ready()` |
| Accelerometer | `nrv_accel.h` | ADXL345 (0x53) and MPU-6050 (0x68): `nrv_accel_init(&a, &bus, type, addr, rate, range_g)`, `nrv_accel_read(xyz)`, `nrv_accel_read_x()`, `nrv_accel_fifo_entries()` |
| DHT11 | `nrv_dht11.h` | `nrv_dht11_init(pin)`, `nrv_dht11_read(&reading)` |
| Registers | `neuralrv_regs.h` | Generated from `soc/neuralrv.json`: `NRV_<PERIPH>_<REG>`, `_Pos/_Msk` fields, `NRV_<PERIPH>_REGS->REG` structs, CSR numbers |
| Board | `nrv_config.h` | `NRV_CLK_HZ`, `NRV_LED0..3` (LEDG0..3), `NRV_SENSOR_PIN` (8) |

All headers carry Doxygen comments (`doxygen` with default settings on `include/`
produces browsable docs). Unhandled traps print `*** NeuralRV trap: mcause=..
mepc=..` on the UART.

Register map single source: edit `soc/neuralrv.json`, run `make regs` ->
`include/neuralrv_regs.h`, `soc/neuralrv.svd` (CMSIS-SVD for debuggers / IDE
peripheral views) and `docs/REGISTERS.md`.

## 4. Examples (all build with zero warnings, `-Wall -Wextra`)

| Example | Shows | IMEM bytes picolibc / newlib-nano |
|---|---|---|
| `hello_printf` | printf, clock/baud, exit code | 6068 / 11252 |
| `blink` | pin + port GPIO, delays | 5916 / 9284 |
| `button_led` | input, debounce, edge counting | 6060 / 10964 |
| `uart_echo` | line input, polled or IRQ ring buffer (`-DUSE_RX_IRQ=1`) | 4504 / 9764 |
| `timer_interrupt` | periodic timer IRQ + self-checking main loop | 6752 / 11620 |
| `seg7_counter` | 7-segment hex/decimal | 6280 / 9640 |
| `npu_matvec_selftest` | NPU 4x4 tiles and matvec vs CPU, DMA memcpy | |
| `dht_anomaly` | DHT11 -> nrvc-compiled INT8 MLP (`sw/compiled_model.c` + `sw/nrv_nn`) -> LEDs/7-seg alert; boots with a bit-exact check against the numpy golden model. `USE_NPU=1` runs the FC layers on the NPU | 11580 (CPU) / 12132 (NPU), picolibc |
| `vibration_ee` | bearing-fault 1-D CNN with early exit (`models/vibration`), bit-exact vs golden, cycles adaptive vs full. Needs `DINIT=0` (+`+dmem=` in simulation): 13 KB of constants | 7104 + 13332 B DMEM image |
| `kws_speech` | **real Google Speech Commands** keyword spotter: DS-CNN-32 W4A8 trained on 81 k clips (`models/kws_dscnn/pretrained`), every logit bit-exact vs golden; 14.6 M cycles per clip on the CPU (0.58 s at 25 MHz); `USE_ARRAY=1` on a chip with the array: **8.1 M** (0.33 s). `DINIT=0` (+`+dmem=`) | 7120 + 9016 B DMEM image |
| `nrv_hello` | **start here for the array**: `nrv_matvec` in 20 lines, nothing about hardware ([`../sw/nrv`](../sw/nrv/README.md)) | about 24500 |
| `nrv_pragma` | the same C file with and without `nrvcc`: `#pragma nrv` loops run on the array, same checksums | 26800 (no printf) |
| `nrv_cookbook` | 13 jobs as loops and as library calls, cycles of both; `sdk/sim/run_cookbook.sh` runs all five parts | up to 31500 (no printf) |
| `hw_selftest` | byte/half MMIO stores, illegal-instruction trap, NPU/DMA interrupts, UART W1C | 7108 |
| `vmm_adaptive_demo` | NPU v2: W4A8 exit layer -> hardware confidence -> W8A8 escalation under a budget, counters; **part 2 (v2.1):** 10-class bit-plane exit layer, hardware DECISION EXIT / ESCALATE (lo-plane partial-sum reuse) / ACCEPT_CHEAP / SKIP from ENERGY_LEVEL / MIN_LEVEL / SKIP_LEVEL, all bit-exact (SoC built with `NRV_NPU_V2`) | |
| `pmu_wfi_selftest` | WFI sleep + precise wake-up (mepc = wfi+4), MIE=0 wake, NPU-done wake, PMU counters, block clock gates + auto-wake, CPU1 halt, energy policy, duty cycle | 13892 |
| `sensors_selftest` | soft I2C + INA226 (calibration, sleep vs busy current) + ADXL345 + soft-SPI loopback (simulation models in `sim/models/`) | 14160 |
| `power_monitor` | INA226 sampling in a timer ISR, idle (WFI) / workload phases, CSV for `tools/energy/ina226_logger.py` | |
| `always_on_vibration` | **flagship**: timer + WFI sampling of an ADXL345 -> CWRU bearing-fault CNN (`models/vibration/build_cwru`), alarm GPIO, per-window active/sleep cycles and duty; `CASCADE=1` bit-plane cascade driven by PMU.ENERGY_LEVEL; `CASCADE=1 VMM=1` bit-plane matvecs on the NPU v2.1. `DINIT=0` (DMEM preloaded) | 14784 (w4) / 16508 (cascade) / 18176 (+VMM) code |

**Array from plain C.** `include $(SDK)/../sw/nrv/nrv.mk` in the `app.mk` of an application adds `libnrv` and passes the
application's C files through `nrvcc`, which looks for `#pragma nrv`. Build the simulated chip with the array by setting
`NRV_NPU_V2=1` in the environment. Changed compiler flags (for example another `APP_CFLAGS=-DPART=2`) now trigger a rebuild.

Applications that need extra sources (a compiled model, `sw/nrv_nn`) put an
`app.mk` next to `main.c` adding `EXTRA_SRCS`, `APP_INCS`, `APP_DEFS`
(see `examples/dht_anomaly/app.mk`). The CMake build does not read `app.mk`.
| `npu_matvec_selftest` | NPU 4x4 tiles and 8x12 matvec vs CPU, DMA memcpy | 7768 / 12784 |
| `dht_anomaly` | DHT11 -> 2-layer INT8 net on NPU (CPU cross-check) -> LEDs/7-seg alert | 9388 / 14512 |

IMEM is 32 KiB. DMEM (32 KiB) holds .rodata/.data/.bss, heap and a 4 KiB stack.

### Always-on vibration (flagship) in 30 seconds
```
python examples/always_on_vibration/gen_testdata.py          # after a model rebuild only
make APP=examples/always_on_vibration CASCADE=1 APP_CFLAGS="-DSIM_TEST -DSHORT=1 -DFRONTEND=0 -DGAP_MS=0 -DSAMPLE_US=600"
B=build/always_on_vibration-vibnet_cwru_s_bp
sim/run_example.sh $B/always_on_vibration.imem.hex 80000000 +dmem=$B/always_on_vibration.dmem.hex \
     +adxl_wave=$PWD/examples/always_on_vibration/adxl_wave.hex +pmu_report
python ../tools/energy/estimate.py --power ../tools/energy/power_fpga_de2115.yaml --from-log <that log>
```
`SHORT=1` ("shortened windows") acquires only the last 64 samples of each window over
I2C (the rest comes from the CWRU test vector) so every decision can be checked against
the golden model; drop `SIM_TEST/SHORT` on the board (1 kHz sampling, AGC front end,
INA226-fed energy level, `GAP_MS` sleep between windows). One soft-I2C x-axis read costs
~12 k cycles (0.5 ms @ 25 MHz), so the soft I2C limits sampling to ~1-2 kHz; the CWRU
model was trained at 12 kHz - for real-rate vibration use SPI or a hardware I2C/FIFO
burst (TODO), and retrain at the board sample rate.

## 5. How a program boots (memory model)

* Both cores reset at PC 0 with the same IMEM image. `crt0.S` parks every hart
  except 0 (`mhartid`; on older RTL without `mhartid` the cores elect hart 0 through
  a DMEM ticket). Hart 1 is free for future use.
* IMEM is **fetch-only**: loads/stores never reach it. Every constant the program
  reads (`.rodata`, `.data` initial values, C++ init arrays) is linked into DMEM.
  `tools/nrv_image.py dinit` converts that DMEM image into straight-line code
  (`li t1,<word>; sw t1,<off>(t0)`), linked as the last thing in IMEM and run once
  by crt0 (two-pass link, layout equality is checked). This works on every RTL
  revision and survives a KEY0 reset (DMEM is not re-initialised by reset). It
  costs ~2.7x the rodata size in IMEM. `DINIT=0` drops it when DMEM is preloaded
  with `<app>.dmem.hex` (simulation `+dmem=`).
* Then `.bss` is zeroed, UART baud programmed, constructors run, `main()` called;
  returning from main calls `exit()` (flushes UART, publishes the code at
  DMEM top - 8 for the simulator) and parks.
* Interrupts: `mtvec` direct mode -> `__nrv_trap_entry` saves caller-saved regs ->
  `nrv_trap_dispatch()` -> handlers registered with `nrv_irq_attach()`.

## 6. Simulation (Linux / WSL)

```
make APP=examples/blink APP_CFLAGS=-DBLINK_MS=2 sim
sim/run_example.sh build/uart_echo/uart_echo.imem.hex 1500000 +uart_in=hello\r
sim/run_all.sh        # builds + runs + checks all examples and the bootloader
```

`tb_sdk.v` runs the full `soc_top_pipeline` (both cores, caches, AXI, all
peripherals) and prints `[UART]` lines decoded from the TX pin, `[GPIO]` and
`[SEG7]` changes, and the `exit()` code. Plus-args: `+uart_in=TEXT`,
`+uart_file=raw.bin` (e.g. `flash_uart.py --emit`), `+gpio_in=HEX`,
`+gpio_toggle_mask=HEX +gpio_toggle_period=N` (buttons), `+stop_after=N`,
`+heartbeat=N`, `+dmem=app.dmem.hex`, `+adxl_wave=file.hex`, `+ina_active_ua=N
+ina_sleep_ua=N +ina_conv=N` (sensor models on GPIO16/17), `+pmu_report`. `NRV_ASIC=1`
builds the SoC with ICG clock gates. Verilator (default when installed,
~1 M cycles/s) or Icarus (`SIM=iverilog`, ~20 k cycles/s). The firmware is read at
run time, so the simulator is compiled once per RTL change.

The simulation uses the repository RTL unmodified (the three former
`sim/rtl_patches/` fixes are all upstream since 19 Dec 2026; the folder is kept
as history). `NRV_NPU_V2=1 sim/run_example.sh ...` builds the SoC with the
adaptive VMM in slot 4 (separate simulator build directory).

## 7. Arduino IDE / arduino-cli / PlatformIO

See `../arduino/README.md`: board package `arduino/hardware/neuralrv/rv32`
(`pinMode`, `digitalWrite`, `delay`, `millis`, `Serial`, `attachInterrupt`, ...),
verified with arduino-cli 1.1.1 + xPack GCC 14.2.

## 8. Loading programs

| Method | Command | Status |
|---|---|---|
| JTAG (Quartus) | `make APP=... flash-jtag` | Works with the current RTL: IMEM is initialised from FIRMWARE_HEX. Needs Quartus on PATH. |
| UART bootloader | `make APP=... flash PORT=COM3` | Protocol v2 (ack per 64-byte chunk + CRC32, v1 fallback) implemented in `tools/flash_uart.py` and `sw/bootloader/boot_main.c`, verified in simulation and against a virtual serial port. **Cannot run the loaded program on the current RTL**: the CPU fetches only from its private, bus-unwritable IMEM and the SDRAM pins are not connected. Needs an RTL change (writable IMEM window or fetch from SDRAM/DMEM). |

## 9. RTL limitations found while building the SDK

Fixed in `rtl/` on 19 Dec 2026 (`docs/RTL_FIXES.md` section E):
interrupt replay (precise interrupts now), I-cache refill target, interconnect
`WREADY`, `WSTRB` ignored by GPIO/UART/TIMER/SEG7, sticky UART error flags (now
W1C), NPU/DMA interrupts not routed (now via the PLIC-lite at TIMER+0x100),
no illegal-instruction trap (now mcause 2).

Still open:
1. IMEM not writable from the bus, no fetch path to DMEM/SDRAM -> no UART
   bootloading, no self-update (section 8).
2. L1 D-caches are write-through/no-write-allocate and not coherent with the DMA
   or the other core (see `nrv_dma.h`).
3. The DE2-115 top exposes 4 LEDs and one input (`sensor_in`); no bidirectional
   GPIO, so a DHT11 cannot be driven (`nrv_dht11_read()` returns
   `NRV_DHT11_ERR_NO_RESPONSE`; the demos fall back to synthetic data). Routing
   SW[17:0], KEY[3:1], LEDR[17:0] and a GPIO header pin with `gpio_oe` would make
   the board far more useful.
4. No misaligned-access or bus-error trap (loads from unmapped space return 0 /
   DECERR is ignored); only the major opcode is checked for illegal instructions.
5. Legacy NPU and DMA registers need 32-bit accesses.

## 10. Layout

```
sdk/
  Makefile, CMakeLists.txt, cmake/neuralrv-toolchain.cmake
  include/      neuralrv.h (umbrella), nrv_*.h drivers, neuralrv_regs.h (generated)
  startup/      crt0.S (boot, hart parking, trap vector), trap.c, startup.c, syscalls.c, dinit_stub.S
  drivers/      gpio, uart, timer, seg7, npu, dma, dht11
  ld/           neuralrv.ld
  soc/          neuralrv.json (register map source), gen_regs.py, neuralrv.svd
  docs/         REGISTERS.md (generated)
  tools/        nrv_image.py (dinit, hex/mif/bin, size), nrv_link.py, flash_jtag.py
  examples/     19 examples (app.mk for extra sources)
  sim/          tb_sdk.v, run_example.sh, run_all.sh, rtl_patches/ (history only)
../tools/flash_uart.py     UART loader (protocol v2 + v1)
../sw/                     legacy tree, now built through the SDK (make -C sw)
../arduino/                Arduino board package
```

`sw/` compatibility: `make -C sw` still produces `bootloader.{elf,hex}` and
`payload.{elf,bin,hex}` (now one 32-bit word per line, the format `$readmemh`
expects); `make -C sw fw` copies the payload to `build/fw/program.hex`, the
FIRMWARE_HEX of the Quartus project. `sw/crt0.s` and `sw/link.ld` are retired in
favour of `sdk/startup/crt0.S` and `sdk/ld/neuralrv.ld`; `sw/hal/*` and
`sw/npu_driver.*` remain as thin legacy APIs.
