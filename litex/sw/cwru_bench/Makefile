# cwru_bench -- whole CWRU vibration models on nrv_soc with the hooks routed to SW / CFU / VMM / hybrid.
# Usage: make BUILD_DIR=<litex build dir of nrv_soc>   (litex/sim/run_cwru.py does it all)
BUILD_DIR ?= ../../sim/build/cwru
REPO      := $(abspath ../../..)
NPU_V2    ?= $(REPO)/rtl/npu_v2
CWRU      := $(REPO)/models/vibration/build_cwru
NRV_NN    := $(REPO)/sw/nrv_nn

include $(BUILD_DIR)/software/include/generated/variables.mak
include $(SOC_DIRECTORY)/software/common.mak

MODELS  = vibnet_cwru_s vibnet_cwru_s_w4 vibnet_cwru_s_bp
APP_OBJS = main.o nrv_nn.o $(MODELS:%=%.o) backend_sw.o backend_cfu.o backend_vmm_bus.o backend_hybrid.o
# LINK_ORDER=<list of $(APP_OBJS)> relinks in another order (I$ placement study, run_cwru.py --link-orders)
LINK_ORDER ?= $(APP_OBJS)
OBJECTS = crt0.o $(LINK_ORDER)
CFLAGS += $(EXTRA_CFLAGS) -I$(abspath ..) -I$(NPU_V2) -I$(NRV_NN) $(MODELS:%=-I$(CWRU)/%)

all: cwru_bench.bin

%.bin: %.elf
	$(OBJCOPY) -O binary $< $@

cwru_bench.elf: $(OBJECTS)
	$(CC) $(LDFLAGS) -T linker.ld -N -o $@ \
		$(OBJECTS) \
		$(PACKAGES:%=-L$(BUILD_DIR)/software/%) \
		-Wl,--start-group $(LIBS:lib%=-l%) -Wl,--end-group \
		-Wl,--gc-sections -Wl,-Map,$@.map
	$(TARGET_PREFIX)size $@

-include $(OBJECTS:.o=.d)

VPATH = ..:$(NRV_NN):$(CWRU)/vibnet_cwru_s:$(CWRU)/vibnet_cwru_s_w4:$(CWRU)/vibnet_cwru_s_bp:$(BIOS_DIRECTORY):$(CPU_DIRECTORY)

# Model + kernels at -O2 (LiteX default is -Os) so the software baseline is fair.
nrv_nn.o $(MODELS:%=%.o) backend_sw.o backend_cfu.o backend_vmm_bus.o backend_hybrid.o main.o: CFLAGS += -O2

%.o: %.c
	$(compile)

%.o: %.S
	$(assemble)

clean:
	$(RM) *.o *.d cwru_bench.elf cwru_bench.bin cwru_bench.elf.map

.PHONY: all clean
