# NeuralRV DE2-115 GPIO demo -- LiteX bare-metal app.
# Usage: make BUILD_DIR=<litex build dir of the SoC>   (e.g. ../../boards/build/terasic_de2_115)
BUILD_DIR?=../../boards/build/terasic_de2_115

include $(BUILD_DIR)/software/include/generated/variables.mak
include $(SOC_DIRECTORY)/software/common.mak

OBJECTS = crt0.o main.o

all: de2_gpio_demo.bin

%.bin: %.elf
	$(OBJCOPY) -O binary $< $@

vpath %.a $(PACKAGES:%=../%)

de2_gpio_demo.elf: $(OBJECTS)
	$(CC) $(LDFLAGS) -T linker.ld -N -o $@ \
		$(OBJECTS) \
		$(PACKAGES:%=-L$(BUILD_DIR)/software/%) \
		-Wl,--start-group $(LIBS:lib%=-l%) -Wl,--end-group \
		-Wl,--gc-sections -Wl,-Map,$@.map
	$(TARGET_PREFIX)size $@

-include $(OBJECTS:.o=.d)

VPATH = $(BIOS_DIRECTORY):$(BIOS_DIRECTORY)/cmds:$(CPU_DIRECTORY)


%.o: %.c
	$(compile)

%.o: %.S
	$(assemble)

clean:
	$(RM) $(OBJECTS) $(OBJECTS:.o=.d) de2_gpio_demo.elf de2_gpio_demo.bin de2_gpio_demo.elf.map

.PHONY: all clean
