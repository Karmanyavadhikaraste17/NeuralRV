# coupling_bench -- loose vs tight vs SW on the npu_v2 datapath (LiteX nrv_soc).
# Usage: make BUILD_DIR=<litex build dir of nrv_soc>   (litex/sim/run_coupling.py does it all)
BUILD_DIR ?= ../../sim/build/nrv_soc
NPU_V2    ?= $(abspath ../../../rtl/npu_v2)
BACKEND   ?= HYBRID

include $(BUILD_DIR)/software/include/generated/variables.mak
include $(SOC_DIRECTORY)/software/common.mak

OBJECTS = crt0.o main.o backend_sw.o backend_cfu.o backend_vmm_bus.o backend_hybrid.o
CFLAGS += -I$(abspath ..) -I$(NPU_V2) -DNRV_BACKEND_$(BACKEND)

all: coupling_bench.bin

%.bin: %.elf
	$(OBJCOPY) -O binary $< $@

vpath %.a $(PACKAGES:%=../%)
vpath %.c ..

coupling_bench.elf: $(OBJECTS)
	$(CC) $(LDFLAGS) -T linker.ld -N -o $@ \
		$(OBJECTS) \
		$(PACKAGES:%=-L$(BUILD_DIR)/software/%) \
		-Wl,--start-group $(LIBS:lib%=-l%) -Wl,--end-group \
		-Wl,--gc-sections -Wl,-Map,$@.map
	$(TARGET_PREFIX)size $@

-include $(OBJECTS:.o=.d)

VPATH = ..:$(BIOS_DIRECTORY):$(BIOS_DIRECTORY)/cmds:$(CPU_DIRECTORY)

# Kernels at -O2 (LiteX default is -Os) so the software baseline is fair.
backend_sw.o backend_cfu.o backend_vmm_bus.o backend_hybrid.o: CFLAGS += -O2

%.o: %.c
	$(compile)

%.o: %.S
	$(assemble)

clean:
	$(RM) $(OBJECTS) $(OBJECTS:.o=.d) coupling_bench.elf coupling_bench.bin coupling_bench.elf.map

.PHONY: all clean
