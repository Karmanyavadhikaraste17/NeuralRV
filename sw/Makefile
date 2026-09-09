PREFIX = "C:/Users/manav/Downloads/xpack-riscv-none-elf-gcc-15.2.0-1-win32-x64/xpack-riscv-none-elf-gcc-15.2.0-1/bin/riscv-none-elf-"
CC = $(PREFIX)gcc
OBJCOPY = $(PREFIX)objcopy
OBJDUMP = $(PREFIX)objdump
PYTHON = C:/Users/manav/.cache/codex-runtimes/codex-primary-runtime/dependencies/python/python.exe

CFLAGS = -march=rv32im -mabi=ilp32 -O2 -ffreestanding -nostdlib -Wl,-T,link.ld

SRCS = crt0.s neural_net.c hal/uart.c hal/npu.c
TARGET = program
FAST_TARGET = program_fast

all: $(TARGET).hex

$(TARGET).elf: $(SRCS)
	$(CC) $(CFLAGS) $(SRCS) -o $(TARGET).elf
	$(OBJDUMP) -d $(TARGET).elf > $(TARGET).asm

$(TARGET).bin: $(TARGET).elf
	$(OBJCOPY) -O binary $(TARGET).elf $(TARGET).bin

$(TARGET).hex: $(TARGET).bin
	$(PYTHON) elf2hex.py $(TARGET).bin $(TARGET).hex
	copy $(TARGET).hex ..\sim\program.hex

$(FAST_TARGET).elf: $(SRCS)
	$(CC) $(CFLAGS) -DDEMO_FAST $(SRCS) -o $(FAST_TARGET).elf
	$(OBJDUMP) -d $(FAST_TARGET).elf > $(FAST_TARGET).asm

$(FAST_TARGET).bin: $(FAST_TARGET).elf
	$(OBJCOPY) -O binary $(FAST_TARGET).elf $(FAST_TARGET).bin

$(FAST_TARGET).hex: $(FAST_TARGET).bin
	$(PYTHON) elf2hex.py $(FAST_TARGET).bin $(FAST_TARGET).hex
	copy $(FAST_TARGET).hex ..\sim\program_fast.hex

fast: $(FAST_TARGET).hex

sim: $(TARGET).hex
	copy $(TARGET).hex ..\sim\program.hex
	cd ..\sim && vlog ../rtl/*.v tb_soc_top_pipeline.v && vsim -c -novopt -do "run -all; quit" work.tb_soc_top_pipeline

clean:
	del /Q $(TARGET).elf $(TARGET).bin $(TARGET).hex $(TARGET).asm
