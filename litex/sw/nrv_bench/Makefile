# NeuralRV coupling benchmark -- LiteX bare-metal app.
# Usage: make BUILD_DIR=<litex build dir of the SoC>   (e.g. ../../sim/build/sim_full_cfu)
BUILD_DIR?=../../sim/build/sim_full_cfu

include $(BUILD_DIR)/software/include/generated/variables.mak
include $(SOC_DIRECTORY)/software/common.mak

OBJECTS = crt0.o main.o kernels.o

all: nrv_bench.bin

%.bin: %.elf
	$(OBJCOPY) -O binary $< $@

vpath %.a $(PACKAGES:%=../%)

nrv_bench.elf: $(OBJECTS)
	$(CC) $(LDFLAGS) -T linker.ld -N -o $@ \
		$(OBJECTS) \
		$(PACKAGES:%=-L$(BUILD_DIR)/software/%) \
		-Wl,--start-group $(LIBS:lib%=-l%) -Wl,--end-group \
		-Wl,--gc-sections -Wl,-Map,$@.map
	$(TARGET_PREFIX)size $@

-include $(OBJECTS:.o=.d)

VPATH = $(BIOS_DIRECTORY):$(BIOS_DIRECTORY)/cmds:$(CPU_DIRECTORY)

# Kernels at -O2 (LiteX default is -Os) so the software baseline is fair.
kernels.o: CFLAGS += -O2

%.o: %.c
	$(compile)

%.o: %.S
	$(assemble)

clean:
	$(RM) $(OBJECTS) $(OBJECTS:.o=.d) nrv_bench.elf nrv_bench.bin nrv_bench.elf.map

.PHONY: all clean
