# =============================================================================
# sw/Makefile - compatibility wrapper. The build system now lives in sdk/
# (startup code, linker script, drivers, libc retargeting, image tools).
#
#   make            -> bootloader.{elf,hex} + payload.{elf,bin,hex} in sw/ (as before)
#   make fw         -> also copy payload.hex to ../build/fw/program.hex
#                      (the FIRMWARE_HEX used by synth/NeuralRV_DE2_115.qsf)
#   make sim        -> run payload on the RTL (sdk/sim/run_example.sh)
#   make clean
#
# Output format change: *.hex files are now one 32-bit word per line, which is
# what imem.v / data_mem.v $readmemh expect (objcopy -O verilog produced bytes).
# Variables are forwarded to the SDK (CLK_HZ=..., CROSS=..., LIBC=..., ...).
# =============================================================================
SDK   := $(abspath ../sdk)
HERE  := $(abspath .)
BUILD := $(HERE)/build
SUBMAKE = $(MAKE) --no-print-directory -C $(SDK) BUILD_ROOT=$(BUILD)

.PHONY: all bootloader payload fw sim clean

all: bootloader payload

bootloader:
	@$(SUBMAKE) APP=$(HERE)/bootloader
	@cp $(BUILD)/bootloader/bootloader.elf bootloader.elf
	@cp $(BUILD)/bootloader/bootloader.imem.hex bootloader.hex

payload:
	@$(SUBMAKE) APP=$(HERE) EXTRA_SRCS="$(HERE)/nrv_nn/nrv_nn.c $(HERE)/hal/npu.c" \
	    APP_CFLAGS="-DNRV_USE_NPU -I$(HERE)/hal $(APP_CFLAGS)"
	@cp $(BUILD)/sw/sw.elf payload.elf
	@cp $(BUILD)/sw/sw.bin payload.bin
	@cp $(BUILD)/sw/sw.imem.hex payload.hex

fw: payload
	@mkdir -p ../build/fw && cp payload.hex ../build/fw/program.hex && echo "  -> build/fw/program.hex"

sim: payload
	@bash $(SDK)/sim/run_example.sh payload.hex $(or $(SIM_CYCLES),4000000)

clean:
	rm -rf $(BUILD) *.elf *.bin *.hex
