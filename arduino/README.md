# NeuralRV Arduino core

Program the NeuralRV SoC (DE2-115) from the Arduino IDE / arduino-cli with normal
sketches. The core is a thin layer over the NeuralRV SDK (`../sdk`), copied into
the platform by `python arduino/sync_sdk.py` (run it after changing `sdk/`).

```cpp
void setup() { pinMode(LED_BUILTIN, OUTPUT); Serial.begin(115200); }
void loop()  { digitalWrite(LED_BUILTIN, !digitalRead(LED_BUILTIN)); delay(500);
               Serial.println(millis()); }
```

## Install (manual, works today)

1. Install the toolchain and Python as in `sdk/README.md` section 1 (xPack
   `riscv-none-elf-gcc` on PATH, Python 3 with pyserial; Quartus for upload).
2. Copy (or symlink) `arduino/hardware/neuralrv` into your sketchbook:
   `Documents\Arduino\hardware\neuralrv\rv32\...` (create `hardware` if needed).
3. Restart the IDE -> Tools > Board > *NeuralRV RISC-V Boards* > *NeuralRV on Terasic DE2-115*.
   Menus: System clock (25 MHz = current .qsf; 12.5 MHz for the old top),
   Upload method (JTAG / UART), C library (newlib-nano for xPack, picolibc for distro GCC).
4. If the compiler is not on PATH, create `hardware/neuralrv/rv32/platform.local.txt`:
   ```
   compiler.path=C:/xpack/xpack-riscv-none-elf-gcc-14.2.0-3/bin/
   ```
   and set `upload.quartus_project` (boards.local.txt) if the repo is elsewhere:
   `de2_115.upload.quartus_project=C:/work/neuralrv/synth/NeuralRV_DE2_115`.

arduino-cli:
```
arduino-cli compile --fqbn neuralrv:rv32:de2_115 arduino/examples/Blink
arduino-cli upload  --fqbn neuralrv:rv32:de2_115 arduino/examples/Blink       # JTAG
arduino-cli compile --fqbn neuralrv:rv32:de2_115:libc=picolibc --build-property compiler.prefix=riscv64-unknown-elf- ...
```
Verified: arduino-cli 1.1.1 + xPack GCC 14.2.0-3 (newlib-nano) and distro GCC 13.2 +
picolibc 1.8.6 build `Blink` (6.1 KB) and `SerialEcho` (10.5 KB) with
`--warnings all` and no warnings; both run in the RTL simulation
(`sdk/sim/run_example.sh <build>/Blink.ino.imem.hex 40000000 +stop_after=3`).

## What is supported

| Arduino API | NeuralRV |
|---|---|
| `pinMode/digitalWrite/digitalRead` | GPIO 0..31 (`LED_BUILTIN`=`LED0`=0 .. `LED3`=3 -> LEDG0..3, `PIN_SENSOR`=8 input). `INPUT_PULLUP` = `INPUT` (no pull-ups). |
| `delay/delayMicroseconds/millis/micros` | 64-bit `mtime` at `F_CPU` |
| `Serial` | UART 8N1, `begin(baud[, rx_irq])`, print/println/printf/write/read/peek/available/flush |
| `attachInterrupt(digitalPinToInterrupt(p), fn, RISING/FALLING/CHANGE)` | Emulated: pins sampled every 1 ms from the timer interrupt (the RTL has no GPIO interrupt). Reliable only with the CPU interrupt fix (sdk README section 9). |
| `noInterrupts/interrupts`, `random`, `map`, `constrain`, `min/max`, bit macros, `pulseIn`, `shiftIn/Out` | yes |
| `analogRead`, `analogWrite`, `tone`, Wire, SPI, EEPROM | no hardware: `analogRead` returns 0, `analogWrite` thresholds at 128 |
| NeuralRV extras | the whole SDK is available: `nrv_seg7_dec(n)`, `nrv_npu_matvec(...)`, `nrv_dma_copy(...)`, ... |

Upload methods: **JTAG** runs `tools/flash_jtag.py` (Quartus MIF update + program,
see `sdk/README.md` section 8). **UART** runs `tools/flash_uart.py` (bootloader
protocol v2) - transfers and verifies, but the current RTL cannot execute a
UART-loaded image.

## Boards Manager package (for releases)

`package_neuralrv_index.json` is a template: zip `hardware/neuralrv/rv32` as
`neuralrv-rv32-<ver>.zip`, upload it as a GitHub release asset, fill in URL,
SHA-256 and size, and publish the JSON (e.g. GitHub Pages). For a Boards-Manager
install add `compiler.path={runtime.tools.xpack-riscv-none-elf-gcc.path}/bin/` to
the zipped `platform.txt` so the tool dependency is used instead of PATH.

## PlatformIO

PlatformIO needs a custom *platform* (it has no NeuralRV entry). Minimal recipe:

1. `platformio.ini`
   ```ini
   [env:neuralrv]
   platform = native               ; placeholder, replaced by a custom platform package
   board = neuralrv_de2_115
   build_flags = -march=rv32im_zicsr -mabi=ilp32 -DNRV_CLK_HZ=25000000UL -I../sdk/include
   ```
2. Simplest working route today: keep PlatformIO as editor/IntelliSense and call
   the SDK build as a custom target (`extra_scripts` with
   `env.AddCustomTarget("nrv", None, "make -C ../sdk APP=$PROJECT_SRC_DIR")`),
   or use the CMake build (`sdk/CMakeLists.txt`) from VS Code CMake Tools.
3. A full `platform-neuralrv` package would contain `platform.json`
   (toolchain-riscv dependency), `boards/neuralrv_de2_115.json`
   (`"build": {"mcu": "rv32im_zicsr", "f_cpu": "25000000L"}`, upload protocol
   `custom`) and a SCons builder that links with `sdk/ld/neuralrv.ld` and runs
   `sdk/tools/nrv_link.py` - not done yet.
