# =============================================================================
# sdk/targets/litex/target.mk -- NeuralRV SDK on VexRiscv + LiteX ("nrv_soc", litex/nrv_soc.py)
#
#   make TARGET=litex APP=examples/blink                     build for litex_sim (default BOARD)
#   make TARGET=litex BOARD=de2_115 APP=examples/blink       build for the DE2-115 SoC
#   make TARGET=litex APP=examples/blink litex-sim           build + run in Verilator (litex_sim)
#   make TARGET=litex BOARD=de2_115 APP=... litex-load PORT=/dev/ttyUSB0   serial boot (litex_term)
#
# Same public API and the same examples as the own-core SDK. The application is linked into
# LiteX main_ram and started by the LiteX BIOS (serial boot or main_ram init in simulation).
#
# Knobs:
#   BOARD=sim|de2_115|arty   pre-generated LiteX headers in sdk/targets/litex/boards/<BOARD>
#                            (no LiteX install needed to compile!)
#   LITEX_BUILD=<dir>        use the headers of your own LiteX build instead
#                            (<dir>/software/include/generated/{csr,soc,mem}.h, regions.ld)
#   PORT=/dev/ttyUSB0|COM3   serial port for litex-load
#
# Included from sdk/Makefile (one line). The variables below use 'override' so that the
# own-core assignments that follow in sdk/Makefile do not replace them.
# =============================================================================
LITEX_T  := $(SDK)/targets/litex
BOARD    ?= sim
ifneq ($(LITEX_BUILD),)
  LITEX_GEN_INC := $(abspath $(LITEX_BUILD))/software/include
else
  LITEX_GEN_INC := $(LITEX_T)/boards/$(BOARD)
endif
LITEX_REGIONS := $(LITEX_GEN_INC)/generated

ifeq ($(wildcard $(LITEX_GEN_INC)/generated/csr.h),)
  $(error TARGET=litex: no generated/csr.h in $(LITEX_GEN_INC) - pick BOARD=sim|de2_115|arty or LITEX_BUILD=<litex build dir>)
endif

override BUILD    := $(BUILD_ROOT)/litex_$(BOARD)/$(APP_NAME)
override OUT      := $(BUILD)/$(APP_NAME)
override DINIT    := 0
override DEFS     := -DNRV_TARGET_LITEX=1 $(APP_DEFS)
override INCS     := -I$(LITEX_T)/include -I$(LITEX_GEN_INC) -I$(SDK)/include -I$(APP_DIR) $(APP_INCS)
override SDK_SRCS := $(LITEX_T)/src/crt0.S $(LITEX_T)/src/runtime.c $(LITEX_T)/src/uart.c \
                     $(LITEX_T)/src/timer.c $(LITEX_T)/src/seg7.c $(LITEX_T)/src/i2c.c \
                     $(SDK)/drivers/gpio.c
override LDFLAGS  = -march=rv32im_zicsr -mabi=ilp32 $(SPECS) $(LIBFLAGS) -nostartfiles \
                     -L$(LITEX_REGIONS) -T $(LITEX_T)/ld/litex.ld -Wl,--gc-sections \
                     -Wl,--defsym=__nrv_stack_size=$(STACK) -Wl,--no-warn-rwx-segments

.DEFAULT_GOAL := litex-all
LITEX_SIM := $(SDK)/../litex/sim/nrv_soc_sim.py

.PHONY: litex-all litex-sim litex-load litex-help
litex-all: check-app $(OUT).bin
	@$(SIZE) $(OUT).elf
	@echo "  OUT   $(OUT).bin  (BOARD=$(BOARD); load with: make TARGET=litex BOARD=$(BOARD) APP=$(APP) litex-load PORT=...)"

$(OUT).bin: $(OUT).elf
	@$(CROSS)objcopy -O binary $< $@
	@$(OBJDUMP) -d -S $< > $(OUT).lst

# Verilator: rebuilds the SoC with the app preloaded in main_ram; BIOS jumps to it; exit()
# ends the simulation (sim_finish CSR). The UART output appears on stdout.
litex-sim: litex-all
	$(PYTHON) $(LITEX_SIM) --ram-init $(OUT).bin --output-dir $(BUILD)/litex_sim

# Real board: LiteX BIOS serial boot. Press the board reset (DE2-115: KEY0 if mapped to
# cpu_reset, or re-load the .sof) after starting litex_term; the BIOS downloads the .bin.
litex-load: litex-all
	@test -n "$(PORT)" || { echo "usage: make TARGET=litex BOARD=$(BOARD) APP=... litex-load PORT=/dev/ttyUSB0"; exit 1; }
	litex_term $(PORT) --speed $(BAUD) --kernel $(OUT).bin

litex-help:
	@sed -n '2,22p' $(LITEX_T)/target.mk
