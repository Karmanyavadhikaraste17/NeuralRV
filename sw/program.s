# =====================================================================
# GPIO demo program for the single-cycle RV32I SoC
#
# Memory map (data bus):
#   0x00000000 - 0x00000FFF : data RAM
#   0x80000000               : GPIO_DIR  (1 = pin is output)
#   0x80000004               : GPIO_OUT  (drives pins where DIR=1)
#   0x80000008               : GPIO_IN   (reads pins where DIR=0)
#
# Board wiring assumption (see constraints/basys3.xdc):
#   gpio_pins[3:0]  -> 4 LEDs
#   gpio_pins[8]    -> sensor / switch input
#
# Behavior: pins [3:0] are outputs, pin [8] is an input. Poll the sensor;
# if it reads 1, light LEDs 0-1, else light LEDs 2-3. Loop forever with a
# software delay so the change is visible on real hardware.
# =====================================================================

_start:
    lui   x1, 0x80000        # x1 = GPIO base address (0x80000000)
    li    x2, 0x00F          # DIR = 0x00F -> pins[3:0] outputs, all others (incl. pin8) inputs
    sw    x2, 0(x1)          # GPIO_DIR = 0x00F

loop:
    lw    x3, 8(x1)          # x3 = GPIO_IN
    andi  x3, x3, 0x100      # isolate bit 8 (sensor pin)
    beq   x3, x0, sensor_low

sensor_high:
    li    x4, 0x3            # light LEDs 0-1
    j     drive

sensor_low:
    li    x4, 0xC            # light LEDs 2-3

drive:
    sw    x4, 4(x1)          # GPIO_OUT = x4

delay:
    lui   x5, 0x20           # x5 = 0x00020000, software delay count
delay_loop:
    addi  x5, x5, -1
    bne   x5, x0, delay_loop

    j     loop
